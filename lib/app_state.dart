// AppState — port of ui/MainViewModel.kt (state + logic only).
//
// Dart owns ALL app logic now ("full Flutter code" standard). The
// native plugin (lib/services/vpn_api.dart) is a thin bridge to the
// VPN engine only — see CONTRACT.md. The Dart services are:
//
//   services/api_client.dart     — Backend API: redeem, getStatus,
//                                  reportKey, update check (HTTP).
//                                  The free-usage report stays
//                                  native (VpnManager calls it from
//                                  the service while the UI is dead).
//   services/custom_store.dart   — custom-server / subscription
//                                  METADATA store (shared_prefs).
//                                  Links stay in the native vault.
//   services/usage_history.dart  — per-day usage history.
//   services/ping_service.dart   — TCP ping via Socket.connect.
//   services/update_checker.dart — update check (DISABLED in this
//                                  test build — see the file header).
//   services/premium_reminder.dart — premium-expiry notification.
//   services/crash_reporter.dart — Dart crash handling + screen.
//
// The native plugin is called ONLY for the methods listed in
// CONTRACT.md, with these assumed Dart signatures:
//
//   Future<String> getDeviceId()
//   Future<Map<String, dynamic>> getPrefs()
//     keys: language, theme, themeColor, autoConnect, killSwitch,
//     customDns, splitTunnelApps, selectedServerName, premiumDaysLeft,
//     premiumExpiresAt, lastRedeemedCode, favoriteServers (comma string)
//   Future<void> setPref({required String key, required dynamic value})
//   Future<Map<String, dynamic>?> loadCachedServers()
//     -> {servers: [...], isPremium: bool} | null
//   Future<Map<String, dynamic>> refreshServers()
//     -> {ok, servers, isPremium, error?}
//   Future<Map<String, dynamic>> connect({required String name})
//     -> {ok, error?, permissionNeeded?}
//   Future<void> disconnect()
//   Future<Map<String, dynamic>> getVpnState()
//     -> {state, serverName, upBps, downBps, errorCode?, connectedSince,
//         currentIp, sessionDown, sessionUp, todayDown, todayUp,
//         freeUsedSeconds, freeRemainingSeconds, freeLimitReached}
//   Future<void> selectServer({required String name})
//   Future<String> getSelectedServer()
//   Future<List<Map<String, dynamic>>> getCustomServers()
//     -> [{id, name, protocol, source, subId, addedAt}] (NO link —
//        MIGRATION-ONLY read, used once by CustomStore.init())
//   Future<Map<String, dynamic>> addCustomKey({required String link})
//     -> {ok, error?, name?, id?, protocol?}  error keys: empty_key /
//        invalid_key / unsupported_key / key_already_added
//   Future<void> removeCustomServer({required String id})
//   Future<List<Map<String, dynamic>>> getSubscriptions()
//     -> [{id, name, url, lastRefresh, usage: {upload, download,
//         total, expire}}] (MIGRATION-ONLY read)
//   Future<Map<String, dynamic>> addSubscription({required String name,
//     required String url}) -> {ok, error?, sub?, servers?}
//   Future<Map<String, dynamic>> refreshSubscription({required String id})
//     -> {ok, error?, sub?, servers?}
//   Future<void> removeSubscription({required String id})
//   Future<List<Map<String, dynamic>>> getServerEndpoints()
//     -> [{name, host, port, protocol}] (ping metadata, NO link)
//   Future<List<InstalledApp>> getInstalledApps()
//     -> [{label, packageName, icon}] (split-tunnel picker)
//   Future<void> syncFreeUsed({required int seconds})
//   Future<void> dismissFreeLimit()
//   Future<Map<String, dynamic>> getAppVersion()
//     -> {versionCode, versionName}
//   Future<Map<String, dynamic>> prepareVpnPermission()
//     -> {needed, granted}
//   Future<void> requestNotificationPermission()
//   Future<bool> canRequestPackageInstalls()
//   Future<void> openInstallAppsSettings()
//
// EventChannel: main.dart must forward every vpn-events snapshot to
// [onVpnStateEvent]. AppState ALSO polls getVpnState every 1s while
// connected/connecting (CONTRACT.md).
//
// Notes vs the Kotlin ViewModel:
// - The in-app update flow is DISABLED in this test build
//   (UpdateChecker is implemented but gated off — the Backend
//   serves the Kotlin v1.5.0 manifest). Contact "Check for Updates"
//   shows a test-build message instead.
// - needsRecreate does not exist: a language change just rebuilds
//   through notifyListeners (Flutter has no Activity to recreate).
// - The free-server daily limit is 2 hours/day (7200 s,
//   ApiConfig.FREE_DAILY_LIMIT_SECONDS).
// - reportKey (the quiet admin report on key/sub add) is done by
//   Dart now, with the key/sub URL transient in memory at add time.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'l10n/strings.dart';
import 'services/api_client.dart';
import 'services/custom_store.dart';
import 'services/ping_service.dart';
import 'services/premium_reminder.dart';
import 'services/update_checker.dart';
import 'services/usage_history.dart';
import 'services/vpn_api.dart';

export 'services/custom_store.dart' show CustomServer, SubUsage, Subscription;
export 'services/usage_history.dart' show UsageDay, UsageHistory;

/// Free-server daily limit, seconds (ApiConfig.FREE_DAILY_LIMIT_SECONDS).
const int freeDailyLimitSeconds = 7200;

/// One server from the shop's feed. The LINK never reaches Dart — the
/// native side resolves a name to its link at connect time.
class ServerInfo {
  const ServerInfo({
    required this.name,
    this.country = '',
    this.protocol = '',
    this.free = false,
    this.locked = false,
  });

  factory ServerInfo.fromMap(Map<dynamic, dynamic> m) {
    return ServerInfo(
      name: (m['name'] ?? '').toString(),
      country: (m['country'] ?? '').toString(),
      protocol: (m['protocol'] ?? '').toString(),
      free: m['free'] == true,
      locked: m['locked'] == true,
    );
  }

  final String name;
  final String country;
  final String protocol;
  final bool free;
  final bool locked;
}

/// Feed-shaped view of a custom server (free=false / locked=false,
/// like the Kotlin toServerInfo(): custom servers are never
/// premium-locked and never count against the free-server limit).
/// The protocol is the native display label now (it used to be
/// unknown in Dart — the link never reaches us).
extension CustomServerInfo on CustomServer {
  ServerInfo toServerInfo() =>
      ServerInfo(name: name, protocol: protocol);
}

enum VpnConnection { disconnected, connecting, connected, blocked, error }

enum RedeemStatus { idle, loading, success, error }

class RedeemState {
  const RedeemState({this.status = RedeemStatus.idle, this.daysLeft, this.message});

  final RedeemStatus status;
  final int? daysLeft;

  /// Error message: an error key ('network' / 'empty_code') or the
  /// backend message (already in Myanmar).
  final String? message;
}

int _asInt(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? 0;
  return 0;
}

String _todayString() {
  final now = DateTime.now();
  final m = now.month.toString().padLeft(2, '0');
  final d = now.day.toString().padLeft(2, '0');
  return '${now.year}-$m-$d';
}

class AppState extends ChangeNotifier {
  AppState(this._api);

  final VpnApi _api;

  /// Dart services (the "full Flutter code" standard): the Backend
  /// API, the custom metadata store, usage history, ping, the
  /// update check and the premium reminder. The native plugin is
  /// only the thin bridge to the VPN engine.
  final ApiClient _apiClient = ApiClient.create();
  final CustomStore _customStore = CustomStore();
  final UsageHistoryService _usageHistoryService =
      UsageHistoryService();
  final PingService _pingService = PingService();
  final PremiumReminder _premiumReminder = PremiumReminder();
  late final UpdateChecker _updateChecker =
      UpdateChecker(_apiClient);

  /// The in-app update flow is DISABLED in this test build — the
  /// Flutter port has no published update.json yet, and the Backend
  /// serves the Kotlin v1.5.0 manifest (versionCode 36). Flip this
  /// when the Flutter release + update.json exist.
  static const bool updatesEnabled = false;

  /// Last sessionDown/sessionUp seen, for per-second usage deltas.
  int _lastSessionDown = 0;
  int _lastSessionUp = 0;

  /// Last todayDown/todayUp seen in a snapshot (VpnManager's
  /// authoritative counters), for the usage top-up.
  int _lastTodayDown = 0;
  int _lastTodayUp = 0;

  /// Installed apps for the split-tunnel picker (cached; null =
  /// not loaded yet).
  List<InstalledApp>? _installedApps;
  List<InstalledApp>? get installedApps => _installedApps;

  /// Dart crash trace (CrashReporter) — AppShell shows the crash
  /// screen while this is set.
  String? _crashTrace;
  String? get crashTrace => _crashTrace;

  void setCrashTrace(String trace) {
    _crashTrace = trace;
    notifyListeners();
  }

  void clearCrashTrace() {
    if (_crashTrace != null) {
      _crashTrace = null;
      notifyListeners();
    }
  }

  /// Route requested by a notification tap ('redeem'). AppShell
  /// navigates to it once, then it is cleared.
  String? _notificationRoute;
  String? get notificationRoute => _notificationRoute;

  void setNotificationRoute(String route) {
    _notificationRoute = route;
    notifyListeners();
  }

  String? consumeNotificationRoute() {
    final route = _notificationRoute;
    _notificationRoute = null;
    return route;
  }

  bool _initialized = false;
  bool get initialized => _initialized;

  Timer? _pollTimer;

  // ---- Device / app -------------------------------------------------
  String _deviceId = '';
  String get deviceId => _deviceId;

  String _appVersionName = '';
  String get appVersionName => _appVersionName;
  int _appVersionCode = 0;
  int get appVersionCode => _appVersionCode;

  /// "com.aiohub.psm.vpn" (BuildConfig.APPLICATION_ID).
  static const String packageId = 'com.aiohub.psm.vpn';

  // ---- Premium ------------------------------------------------------
  bool _isPremium = false;
  bool get isPremium => _isPremium;
  int _premiumDaysLeft = 0;
  int get premiumDaysLeft => _premiumDaysLeft;
  String? _premiumExpiresAt;
  String? get premiumExpiresAt => _premiumExpiresAt;

  // ---- Servers ------------------------------------------------------
  List<ServerInfo> _servers = [];
  List<ServerInfo> get servers => _servers;

  List<CustomServer> _customServers = [];
  List<CustomServer> get customServers => _customServers;

  List<Subscription> _subscriptions = [];
  List<Subscription> get subscriptions => _subscriptions;

  bool _serversLoading = false;
  bool get serversLoading => _serversLoading;
  String _serversError = '';
  String get serversError => _serversError;

  bool _subLoading = false;
  bool get subLoading => _subLoading;

  /// One-shot error key for custom-key/subscription problems
  /// (shown once, like a Toast). Values: invalid_sub_url /
  /// sub_failed / sub_empty / empty_key / invalid_key /
  /// unsupported_key / key_already_added.
  String? _customError;
  String? get customError => _customError;
  void clearCustomError() {
    if (_customError != null) {
      _customError = null;
      notifyListeners();
    }
  }

  String _selectedServerName = '';
  String get selectedServerName => _selectedServerName;

  // ---- VPN state ----------------------------------------------------
  VpnConnection _vpnState = VpnConnection.disconnected;
  VpnConnection get vpnState => _vpnState;
  bool get isConnected => _vpnState == VpnConnection.connected;
  bool get isConnecting => _vpnState == VpnConnection.connecting;

  String? _vpnErrorCode;
  String? get vpnErrorCode => _vpnErrorCode;

  /// Name of the server the tunnel is (or was) on.
  String _vpnServerName = '';
  String get vpnServerName => _vpnServerName;

  int _upBps = 0;
  int get upBps => _upBps;
  int _downBps = 0;
  int get downBps => _downBps;

  String _currentIp = '';
  String get currentIp => _currentIp;

  /// Epoch millis when the current connection started (0 = none).
  int _connectedSinceMs = 0;
  int get connectedSinceMs => _connectedSinceMs;

  int _sessionDown = 0;
  int get sessionDown => _sessionDown;
  int _sessionUp = 0;
  int get sessionUp => _sessionUp;

  // ---- Free-server daily limit (v1.2.3) ----------------------------
  int _freeUsedSeconds = 0;
  int get freeUsedSeconds => _freeUsedSeconds;
  int get freeRemainingSeconds =>
      (freeDailyLimitSeconds - _freeUsedSeconds).clamp(0, freeDailyLimitSeconds);

  bool _freeLimitReached = false;
  bool get freeLimitReached => _freeLimitReached;

  /// True while the "free time used up" dialog should be shown
  /// (with a Redeem button).
  bool _freeLimitDialog = false;
  bool get freeLimitDialog => _freeLimitDialog;

  void dismissFreeLimit() {
    if (!_freeLimitDialog && !_freeLimitReached) return;
    _freeLimitDialog = false;
    _freeLimitReached = false;
    notifyListeners();
    unawaited(_api.dismissFreeLimit());
  }

  // ---- Ping / favourites --------------------------------------------
  Map<String, int> _pingMs = {};
  Map<String, int> get pingMs => _pingMs;
  bool _pingTesting = false;
  bool get pingTesting => _pingTesting;

  Set<String> _favorites = {};
  Set<String> get favorites => _favorites;
  bool isFavorite(String name) => _favorites.contains(name);

  // ---- Prefs ---------------------------------------------------------
  String _language = 'my';
  String get language => _language;
  String _theme = 'dark'; // 'dark' | 'light' | 'system'
  String get theme => _theme;
  String _themeColor = 'gold';
  String get themeColor => _themeColor;
  bool _autoConnect = false;
  bool get autoConnect => _autoConnect;
  bool _killSwitch = false;
  bool get killSwitch => _killSwitch;
  String _customDns = '';
  String get customDns => _customDns;
  String _splitTunnelApps = '';
  String get splitTunnelApps => _splitTunnelApps;

  String _lastRedeemedCode = '';
  String get lastRedeemedCode => _lastRedeemedCode;

  /// The Data Usage card reads this (Dart UsageHistoryService).
  UsageHistory get usageHistory => _usageHistoryService.snapshot;

  RedeemState _redeemState = const RedeemState();
  RedeemState get redeemState => _redeemState;

  void resetRedeemState() {
    if (_redeemState.status != RedeemStatus.idle) {
      _redeemState = const RedeemState();
      notifyListeners();
    }
  }

  // ---- First-launch permissions (v1.4.0) ----------------------------
  // Asked ONCE ever. The flag is stored via setPref
  // ('permissions_asked') — CONTRACT.md has no separate first-launch
  // prefs file, so the native plugin must persist this key with the
  // other prefs. main.dart shows the intro dialog on Home while
  // [showFirstLaunchDialog] is true.
  bool _firstLaunchDone = false;
  bool get firstLaunchDone => _firstLaunchDone;
  bool get showFirstLaunchDialog => !_firstLaunchDone;

  /// True while the first-launch chain is between its prompts, so
  /// auto-connect waits instead of prompting for the same VPN
  /// permission a second time.
  bool _firstLaunchChainActive = false;
  bool get firstLaunchChainActive => _firstLaunchChainActive;

  /// True if the user denied VPN in the first-launch chain —
  /// auto-connect skips this session rather than re-prompting.
  bool _firstLaunchVpnDenied = false;
  bool get firstLaunchVpnDenied => _firstLaunchVpnDenied;

  /// "Install unknown apps" step dialog (first-launch chain step 3).
  bool _showInstallAppsDialog = false;
  bool get showInstallAppsDialog => _showInstallAppsDialog;

  bool _autoConnectDone = false;

  // ---- Init ----------------------------------------------------------

  /// Load device id, prefs, cached servers, custom servers,
  /// subscriptions, usage history and app version; then refresh the
  /// premium status and start the 1s VPN-state poll. Call once from
  /// main.dart.
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    try {
      _deviceId = await _api.getDeviceId();
    } catch (_) {}
    try {
      final version = await _api.getAppVersion();
      _appVersionName = (version['versionName'] ?? '').toString();
      _appVersionCode = _asInt(version['versionCode']);
    } catch (_) {}
    try {
      final prefs = await _api.getPrefs();
      _language = (prefs['language'] ?? 'my').toString();
      _theme = (prefs['theme'] ?? 'dark').toString();
      _themeColor = (prefs['themeColor'] ?? 'gold').toString();
      _autoConnect = prefs['autoConnect'] == true;
      _killSwitch = prefs['killSwitch'] == true;
      _customDns = (prefs['customDns'] ?? '').toString();
      _splitTunnelApps = (prefs['splitTunnelApps'] ?? '').toString();
      _selectedServerName = (prefs['selectedServerName'] ?? '').toString();
      _lastRedeemedCode = (prefs['lastRedeemedCode'] ?? '').toString();
      _firstLaunchDone = prefs['permissions_asked'] == true;
      final favs = (prefs['favoriteServers'] ?? '').toString();
      _favorites = favs
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toSet();
      // Show the last-known premium state immediately (saved by the
      // last successful status/redeem call) instead of "0 days left"
      // while the fresh status is still loading.
      final savedDays = _asInt(prefs['premiumDaysLeft']);
      final savedExp = (prefs['premiumExpiresAt'] ?? '').toString();
      if (savedDays > 0 || savedExp.isNotEmpty) {
        _isPremium = true;
        _premiumDaysLeft = savedDays;
        _premiumExpiresAt = savedExp.isEmpty ? null : savedExp;
      }
    } catch (_) {}
    notifyListeners();

    // Premium reminder channel (notification delivery is a Dart
    // plugin now). The tap opens the Redeem screen.
    try {
      await _premiumReminder.init(
        channelName: AppStrings.t(this, 'premium_reminder_title'),
        channelDescription: AppStrings.t(this, 'premium_renew_msg'),
        onTapRedeem: () => setNotificationRoute('redeem'),
      );
    } catch (_) {}

    // One VPN-state snapshot first: the usage-history seed needs
    // the VpnManager today counters from it.
    await refreshVpnState();
    // Custom servers / subscriptions first: they are there from the
    // first frame even if the Backend feed is unreachable.
    await refreshCustomServers();
    await _usageHistoryService.init(
      seedTodayDown: _lastTodayDown,
      seedTodayUp: _lastTodayUp,
    );
    // Show the cached server list instantly; only hit the network
    // when there is no saved list at all.
    var hasCache = false;
    try {
      final cached = await _api.loadCachedServers();
      if (cached != null) {
        final list = (cached['servers'] as List? ?? [])
            .whereType<Map>()
            .map(ServerInfo.fromMap)
            .toList();
        if (list.isNotEmpty) {
          _servers = list;
          _isPremium = cached['isPremium'] == true ? true : _isPremium;
          hasCache = true;
        }
      }
    } catch (_) {}
    notifyListeners();
    if (!hasCache) await refreshServers();
    await refreshStatus();

    // Poll getVpnState every 1s while connected/connecting (speeds,
    // free-time countdown, IP). The EventChannel (wired by main.dart
    // to onVpnStateEvent) covers state changes the rest of the time.
    _pollTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_vpnState == VpnConnection.connecting ||
          _vpnState == VpnConnection.connected) {
        unawaited(refreshVpnState());
      }
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _apiClient.close();
    super.dispose();
  }

  // ---- VPN state snapshots -------------------------------------------

  /// Apply one getVpnState / events-channel snapshot.
  void _applyVpnState(Map<dynamic, dynamic> m) {
    final raw = (m['state'] ?? 'disconnected').toString();
    final next = switch (raw) {
      'connecting' => VpnConnection.connecting,
      'connected' => VpnConnection.connected,
      'blocked' => VpnConnection.blocked,
      'error' => VpnConnection.error,
      _ => VpnConnection.disconnected,
    };
    final wasConnected = _vpnState == VpnConnection.connected;
    _vpnState = next;
    _vpnErrorCode = m['errorCode']?.toString();
    _vpnServerName = (m['serverName'] ?? '').toString();
    _upBps = _asInt(m['upBps']);
    _downBps = _asInt(m['downBps']);
    _currentIp = (m['currentIp'] ?? '').toString();
    _connectedSinceMs = _asInt(m['connectedSince']);
    _sessionDown = _asInt(m['sessionDown']);
    _sessionUp = _asInt(m['sessionUp']);
    // VpnManager today counters (authoritative cumulative totals,
    // kept for the usage-history seed / top-up).
    if (m['todayDown'] != null) _lastTodayDown = _asInt(m['todayDown']);
    if (m['todayUp'] != null) _lastTodayUp = _asInt(m['todayUp']);
    if (m['freeUsedSeconds'] != null) {
      _freeUsedSeconds = _asInt(m['freeUsedSeconds']);
    }
    // Route backend calls via the V2Ray SOCKS proxy while connected
    // (ApiClient, port of vpnAwareProxySelector).
    _apiClient.useSocks = next == VpnConnection.connected;
    // Usage history: record the session counters' advance while
    // connected. Deltas are idempotent — the same advance is never
    // counted twice, whether the snapshot came from the 1s poll or
    // the events channel — and a session reset (counters back to 0)
    // just re-seeds the baseline.
    if (next == VpnConnection.connected) {
      final downDelta = _sessionDown - _lastSessionDown;
      final upDelta = _sessionUp - _lastSessionUp;
      _lastSessionDown = _sessionDown;
      _lastSessionUp = _sessionUp;
      if (downDelta > 0 || upDelta > 0) {
        unawaited(_usageHistoryService.record(
          downDelta > 0 ? downDelta : 0,
          upDelta > 0 ? upDelta : 0,
          managerTodayDown: _lastTodayDown,
          managerTodayUp: _lastTodayUp,
        ));
      }
    } else {
      _lastSessionDown = 0;
      _lastSessionUp = 0;
      if (wasConnected) {
        // Leaving connected: flush the history now.
        unawaited(_usageHistoryService.flush());
      }
    }
    final reached = m['freeLimitReached'] == true;
    if (reached && !_freeLimitReached) {
      // The hour ran out mid-connection — show the Redeem dialog.
      _freeLimitReached = true;
      _freeLimitDialog = true;
    } else {
      _freeLimitReached = reached;
    }
    notifyListeners();
  }

  /// One getVpnState poll.
  Future<void> refreshVpnState() async {
    try {
      _applyVpnState(await _api.getVpnState());
    } catch (_) {}
  }

  /// Called by main.dart for every EventChannel snapshot.
  void onVpnStateEvent(Map<dynamic, dynamic> snapshot) {
    _applyVpnState(snapshot);
  }

  // ---- Servers ---------------------------------------------------------

  Future<void> refreshServers() async {
    if (_serversLoading) return;
    _serversLoading = true;
    _serversError = '';
    notifyListeners();
    try {
      final res = await _api.refreshServers();
      if (res['ok'] == true) {
        _servers = (res['servers'] as List? ?? [])
            .whereType<Map>()
            .map(ServerInfo.fromMap)
            .toList();
        if (res['isPremium'] == true) _isPremium = true;
      } else {
        // Failure keeps the last-known list.
        _serversError = 'network';
      }
    } catch (_) {
      _serversError = 'network';
    } finally {
      _serversLoading = false;
      notifyListeners();
    }
  }

  Future<void> refreshStatus() async {
    try {
      final res = await _apiClient.getStatus(
        _deviceId,
        date: _todayString(),
      );
      if (res != null && res.ok) {
        _isPremium = res.isPremium;
        _premiumDaysLeft = res.daysLeft;
        _premiumExpiresAt = res.expiresAt;
        _freeUsedSeconds = res.freeUsedSeconds;
        // Adopt the Backend's free-used total into the service's
        // local counter (same as the old native getStatus).
        try {
          await _api.syncFreeUsed(seconds: res.freeUsedSeconds);
        } catch (_) {}
        await _savePremiumPrefs();
        notifyListeners();
        // Premium-expiry reminder: at most once a day, 3 days or
        // less left (PremiumReminder gates on the date itself).
        if (_isPremium) {
          unawaited(_premiumReminder.maybeNotify(
            daysLeft: _premiumDaysLeft,
            title: AppStrings.t(this, 'premium_reminder_title'),
            bodyToday:
                AppStrings.t(this, 'premium_reminder_body_today'),
            bodyDays: AppStrings.t(this, 'premium_reminder_body'),
          ));
        }
      }
    } catch (_) {}
  }

  Future<void> _savePremiumPrefs() async {
    try {
      await _api.setPref(key: 'premiumDaysLeft', value: _premiumDaysLeft);
      await _api.setPref(
          key: 'premiumExpiresAt', value: _premiumExpiresAt ?? '');
    } catch (_) {}
  }

  /// Read customs + subscriptions from the Dart store (the native
  /// vault is only read once, at CustomStore.init migration time).
  Future<void> refreshCustomServers() async {
    await _customStore.init(
      readNativeCustoms: () => _api.getCustomServers(),
      readNativeSubs: () => _api.getSubscriptions(),
    );
    _customServers = List.of(_customStore.servers);
    _subscriptions = List.of(_customStore.subscriptions);
    notifyListeners();
  }

  // ---- Selection --------------------------------------------------------

  /// The selected server — a custom one first, then the feed's list,
  /// then the first free server (Connect path only).
  ServerInfo? selectedServer() {
    for (final c in _customServers) {
      if (c.name == _selectedServerName) return c.toServerInfo();
    }
    for (final s in _servers) {
      if (s.name == _selectedServerName) return s;
    }
    return freeServer();
  }

  /// The first free server in the feed, or null.
  ServerInfo? freeServer() {
    for (final s in _servers) {
      if (s.free) return s;
    }
    return null;
  }

  /// The server Home DISPLAYS — only one the user actually picked.
  /// Null when nothing was picked, so Home shows no server while
  /// disconnected (v1.4.9).
  ServerInfo? selectedServerForDisplay() {
    for (final c in _customServers) {
      if (c.name == _selectedServerName) return c.toServerInfo();
    }
    for (final s in _servers) {
      if (s.name == _selectedServerName) return s;
    }
    return null;
  }

  /// The subscription the selected server came from, or null (feed
  /// server or a pasted key).
  Subscription? selectedSubscription() {
    CustomServer? custom;
    for (final c in _customServers) {
      if (c.name == _selectedServerName) custom = c;
    }
    if (custom == null || custom.subId == null) return null;
    for (final s in _subscriptions) {
      if (s.id == custom.subId) return s;
    }
    return null;
  }

  Future<void> selectServer(String name) async {
    _selectedServerName = name;
    notifyListeners();
    try {
      await _api.selectServer(name: name);
    } catch (_) {}
  }

  // ---- Connect / disconnect --------------------------------------------

  /// Gate for connecting: a non-premium device may not start a FREE
  /// server once the day's 2 hours is used up. Returns false (and
  /// shows the Redeem dialog) when blocked. Premium devices and
  /// premium servers are never limited.
  bool canConnect(ServerInfo server) {
    if (server.free && !_isPremium && freeRemainingSeconds <= 0) {
      _freeLimitDialog = true;
      notifyListeners();
      return false;
    }
    return true;
  }

  /// Connect to [server] (or the selected server with the first-free
  /// fallback). Returns false when blocked by the free limit or when
  /// there is no server at all — the caller then navigates to the
  /// Servers screen. Dart must NOT show its own permission UI: if
  /// VPN permission is not yet granted, the native side launches the
  /// system prepare intent and starts the tunnel on RESULT_OK.
  Future<bool> connect({ServerInfo? server}) async {
    final target = server ?? selectedServer();
    if (target == null) return false;
    if (!canConnect(target)) return false;
    try {
      final res = await _api.connect(name: target.name);
      if (res['permissionNeeded'] == true) return true;
      if (res['ok'] != true) {
        _vpnState = VpnConnection.error;
        _vpnErrorCode = (res['error'] ?? 'core_start').toString();
        notifyListeners();
        return false;
      }
      return true;
    } catch (_) {
      _vpnState = VpnConnection.error;
      _vpnErrorCode = 'core_start';
      notifyListeners();
      return false;
    }
  }

  Future<void> disconnect() async {
    try {
      await _api.disconnect();
    } catch (_) {}
    await refreshVpnState();
  }

  /// If the VPN is connected (or connecting) to a DIFFERENT server,
  /// switch to [server]: stop the old connection, wait for it to
  /// die, then start the new one. Returns true when a switch was
  /// started (the caller should just go back to Home and watch it
  /// happen), false when not connected (the caller does the normal
  /// select). The VPN permission is already granted (we are
  /// connected), so starting the new server directly is safe.
  Future<bool> trySwitchServer(ServerInfo server) async {
    // Free-server daily limit: refuse the switch (and show the
    // Redeem dialog) instead of stopping the current connection for
    // a server that cannot start. Return true so the caller does not
    // fall through to select-and-connect.
    if (!canConnect(server)) return true;
    final isConnected = _vpnState == VpnConnection.connected ||
        _vpnState == VpnConnection.connecting;
    if (!isConnected || _vpnServerName == server.name) return false;
    unawaited(_doSwitch(server));
    return true;
  }

  Future<void> _doSwitch(ServerInfo server) async {
    await selectServer(server.name);
    try {
      await _api.disconnect();
    } catch (_) {}
    // Wait for the old service to report Disconnected (up to 5s).
    var waited = 0;
    while (_vpnState != VpnConnection.disconnected && waited < 5000) {
      await Future.delayed(const Duration(milliseconds: 200));
      waited += 200;
      await refreshVpnState();
    }
    await Future.delayed(const Duration(milliseconds: 300));
    try {
      await _api.connect(name: server.name);
    } catch (_) {}
    await refreshVpnState();
  }

  /// Auto-connect once, when the app opens and the device is premium.
  /// Waits out the first-launch permission flow (intro dialog,
  /// in-flight prompts, a VPN denial in that chain). main.dart calls
  /// this after init and again after the first-launch flow settles.
  Future<void> maybeAutoConnect() async {
    if (_autoConnectDone) return;
    if (!_isPremium ||
        !_autoConnect ||
        !_firstLaunchDone ||
        _firstLaunchChainActive ||
        _firstLaunchVpnDenied) {
      return;
    }
    if (_vpnState != VpnConnection.disconnected) return;
    final server = selectedServer();
    if (server == null) return;
    _autoConnectDone = true;
    await connect(server: server);
  }

  // ---- Ping / favourites -------------------------------------------------

  /// Measure every server's latency in parallel; results land in pingMs.
  /// Measure every server's latency in parallel (Dart
  /// PingService over the native endpoints); results land in pingMs.
  Future<void> testPing() async {
    if (_pingTesting) return;
    _pingTesting = true;
    notifyListeners();
    try {
      final endpoints = (await _api.getServerEndpoints())
          .map(ServerEndpoint.fromMap)
          .toList();
      _pingMs = await _pingService.pingAll(endpoints);
    } catch (_) {
    } finally {
      _pingTesting = false;
      notifyListeners();
    }
  }

  /// Installed apps for the split-tunnel picker (cached after the
  /// first load — the native query + icon work is slow).
  Future<List<InstalledApp>> loadInstalledApps() async {
    final cached = _installedApps;
    if (cached != null) return cached;
    try {
      final apps = await _api.getInstalledApps();
      _installedApps = apps;
      return apps;
    } catch (_) {
      return const [];
    }
  }

  /// In-app update check. DISABLED in this test build
  /// (updatesEnabled == false) — the Flutter port has no published
  /// update.json yet, and the Backend serves the Kotlin v1.5.0
  /// manifest. Returns Failed while disabled so a caller can show
  /// the test-build message.
  Future<UpdateCheckResult> checkForUpdates() async {
    if (!updatesEnabled) return const UpdateFailed();
    return _updateChecker.checkDetailed(_appVersionCode);
  }

  Future<void> toggleFavorite(String name) async {
    final next = Set<String>.from(_favorites);
    if (next.contains(name)) {
      next.remove(name);
    } else {
      next.add(name);
    }
    _favorites = next;
    notifyListeners();
    try {
      await _api.setPref(
          key: 'favoriteServers', value: next.join(','));
    } catch (_) {}
  }

  // ---- Custom servers / subscriptions (v1.3.0) ---------------------------

  /// Add one pasted key. Returns null on success, or an error key
  /// ("empty_key" / "invalid_key" / "unsupported_key" /
  /// "key_already_added") for the UI to show. The native side
  /// validates the link and stores it in the vault; Dart persists
  /// only the returned metadata. The key-add report (full key, for
  /// the Admin) is sent by Dart here — the link is in Dart memory
  /// only transiently at paste time and is never stored.
  Future<String?> addCustomKey(String link) async {
    try {
      final res = await _api.addCustomKey(link: link);
      if (res['ok'] == true) {
        final created = CustomServer(
          id: (res['id'] ?? '').toString(),
          name: (res['name'] ?? '').toString(),
          protocol: (res['protocol'] ?? '').toString(),
          source: 'manual',
          addedAt: DateTime.now().millisecondsSinceEpoch,
        );
        if (created.id.isNotEmpty && created.name.isNotEmpty) {
          final next = List.of(_customServers)..add(created);
          await _customStore.saveServers(next);
          _customServers = next;
          notifyListeners();
        } else {
          await refreshCustomServers();
        }
        unawaited(_apiClient.reportKey(
          _deviceId,
          created.name,
          'key',
          link.trim(),
        ));
        return null;
      }
      return (res['error'] ?? 'invalid_key').toString();
    } catch (_) {
      return 'invalid_key';
    }
  }

  /// Delete one custom server (by id). Also clears its favourite and
  /// selection. (v1.4.9) No auto-pick: when the selected server is
  /// gone the selection clears — Home shows no server until the user
  /// picks one.
  Future<void> removeCustomServer(String id) async {
    final item = _customServers.where((c) => c.id == id).firstOrNull;
    try {
      await _api.removeCustomServer(id: id);
    } catch (_) {}
    _customServers = _customServers.where((c) => c.id != id).toList();
    await _customStore.saveServers(_customServers);
    if (item != null) {
      if (_favorites.remove(item.name)) {
        try {
          await _api.setPref(
              key: 'favoriteServers', value: _favorites.join(','));
        } catch (_) {}
      }
      if (_selectedServerName == item.name) {
        await selectServer('');
      }
    }
    notifyListeners();
  }

  /// Add a subscription (fetch its servers now). Errors are posted
  /// to [customError] for the UI to show once. https:// only — an
  /// http:// sub URL would send the panel token and the whole server
  /// list in cleartext.
  Future<void> addSubscription(String name, String url) async {
    final cleanUrl = url.trim();
    if (!cleanUrl.startsWith('https://')) {
      _customError = 'invalid_sub_url';
      notifyListeners();
      return;
    }
    if (_subLoading) return;
    _subLoading = true;
    notifyListeners();
    final isNew = !_subscriptions.any((s) => s.url == cleanUrl);
    try {
      final res =
          await _api.addSubscription(name: name, url: cleanUrl);
      if (res['ok'] == true) {
        await _applySubResult(res);
        if (isNew) {
          final sub = _subscriptions
              .where((s) => s.url == cleanUrl)
              .firstOrNull;
          unawaited(_apiClient.reportKey(
            _deviceId,
            sub?.name ?? name,
            'sub',
            cleanUrl,
          ));
        }
      } else {
        _customError = (res['error'] ?? 'sub_failed').toString();
      }
    } catch (_) {
      _customError = 'sub_failed';
    } finally {
      _subLoading = false;
      notifyListeners();
    }
  }

  /// Apply a native add/refresh-subscription result to the Dart
  /// store: replace the subscription and the servers it imported
  /// (subId == sub.id) with the returned metadata.
  Future<void> _applySubResult(Map<String, dynamic> res) async {
    final subMap = res['sub'];
    if (subMap is! Map) {
      await refreshCustomServers();
      return;
    }
    final sub = Subscription.fromMap(subMap);
    final imported = (res['servers'] as List? ?? [])
        .whereType<Map>()
        .map(CustomServer.fromMap)
        .toList();
    final kept =
        _customServers.where((c) => c.subId != sub.id).toList();
    final nextServers = [...kept, ...imported];
    final nextSubs = [
      ..._subscriptions.where((s) => s.id != sub.id),
      sub,
    ];
    await _customStore.saveServers(nextServers);
    await _customStore.saveSubscriptions(nextSubs);
    _customServers = nextServers;
    _subscriptions = nextSubs;
    notifyListeners();
  }

  /// Re-fetch one subscription's servers (its list is replaced).
  Future<void> refreshSubscription(String id) async {
    if (_subLoading) return;
    if (!_subscriptions.any((s) => s.id == id)) return;
    _subLoading = true;
    notifyListeners();
    try {
      final res = await _api.refreshSubscription(id: id);
      if (res['ok'] == true) {
        await _applySubResult(res);
      } else {
        _customError = (res['error'] ?? 'sub_failed').toString();
      }
    } catch (_) {
      _customError = 'sub_failed';
    } finally {
      _subLoading = false;
      notifyListeners();
    }
  }

  /// Re-fetch every subscription's servers, one at a time.
  /// (Kotlin calls refreshSubscription per id; the shared subLoading
  /// guard there lets only the first run — sequential awaits here
  /// refresh all of them, which is the intent.)
  Future<void> refreshSubscriptions() async {
    if (_subscriptions.isEmpty) return;
    for (final id in _subscriptions.map((s) => s.id).toList()) {
      await refreshSubscription(id);
    }
  }

  /// Delete a subscription and all the servers it imported.
  /// (v1.4.9) No auto-pick when the selected server is gone.
  Future<void> removeSubscription(String id) async {
    final names =
        _customServers.where((c) => c.subId == id).map((c) => c.name).toSet();
    try {
      await _api.removeSubscription(id: id);
    } catch (_) {}
    _customServers =
        _customServers.where((c) => c.subId != id).toList();
    _subscriptions = _subscriptions.where((s) => s.id != id).toList();
    await _customStore.saveServers(_customServers);
    await _customStore.saveSubscriptions(_subscriptions);
    if (_favorites.intersection(names).isNotEmpty) {
      _favorites = _favorites.difference(names);
      try {
        await _api.setPref(
            key: 'favoriteServers', value: _favorites.join(','));
      } catch (_) {}
    }
    if (names.contains(_selectedServerName)) {
      await selectServer('');
    }
    notifyListeners();
  }

  // ---- Redeem -------------------------------------------------------------

  /// Redeem a code. The code is sent once and never stored — on
  /// success the field is cleared by the UI and only the premium
  /// state remains.
  Future<void> redeem(String code) async {
    final clean = code.trim().toUpperCase().replaceAll(' ', '');
    if (clean.isEmpty) {
      _redeemState = const RedeemState(
          status: RedeemStatus.error, message: 'empty_code');
      notifyListeners();
      return;
    }
    _redeemState = const RedeemState(status: RedeemStatus.loading);
    notifyListeners();
    try {
      final res = await _apiClient.redeem(clean, _deviceId);
      if (res != null && res.ok) {
        _isPremium = true;
        _premiumDaysLeft = res.daysLeft;
        _premiumExpiresAt = res.expiresAt;
        _lastRedeemedCode = clean;
        await _savePremiumPrefs();
        try {
          await _api.setPref(key: 'lastRedeemedCode', value: clean);
        } catch (_) {}
        _redeemState = RedeemState(
            status: RedeemStatus.success, daysLeft: _premiumDaysLeft);
        notifyListeners();
        await refreshServers();
      } else if (res != null) {
        final msg = res.messageMy ?? res.error ?? 'redeem_failed';
        _redeemState =
            RedeemState(status: RedeemStatus.error, message: msg);
        notifyListeners();
      } else {
        _redeemState = const RedeemState(
            status: RedeemStatus.error, message: 'network');
        notifyListeners();
      }
    } catch (_) {
      _redeemState = const RedeemState(
          status: RedeemStatus.error, message: 'network');
      notifyListeners();
    }
  }

  // ---- Settings -----------------------------------------------------------

  Future<void> setTheme(String value) async {
    _theme = value;
    notifyListeners();
    try {
      await _api.setPref(key: 'theme', value: value);
    } catch (_) {}
  }

  /// Theme colour: "gold" | "red" | "blue" | "jade" | "thingyan".
  Future<void> setThemeColor(String value) async {
    _themeColor = value;
    notifyListeners();
    try {
      await _api.setPref(key: 'themeColor', value: value);
    } catch (_) {}
  }

  Future<void> setLanguage(String value) async {
    if (value == _language) return;
    _language = value;
    notifyListeners();
    try {
      await _api.setPref(key: 'language', value: value);
    } catch (_) {}
  }

  Future<void> setAutoConnect(bool enabled) async {
    _autoConnect = enabled;
    notifyListeners();
    try {
      await _api.setPref(key: 'autoConnect', value: enabled);
    } catch (_) {}
  }

  Future<void> setKillSwitch(bool enabled) async {
    _killSwitch = enabled;
    notifyListeners();
    try {
      await _api.setPref(key: 'killSwitch', value: enabled);
    } catch (_) {}
  }

  Future<void> setCustomDns(String dns) async {
    _customDns = dns;
    notifyListeners();
    try {
      await _api.setPref(key: 'customDns', value: dns);
    } catch (_) {}
  }

  Future<void> setSplitTunnelApps(String apps) async {
    _splitTunnelApps = apps;
    notifyListeners();
    try {
      await _api.setPref(key: 'splitTunnelApps', value: apps);
    } catch (_) {}
  }

  // ---- First-launch permissions chain (v1.4.0) ---------------------------

  /// Entry point: user tapped Continue on the intro dialog. Ask once:
  /// the flag is set now, before any prompt, so the flow never
  /// re-appears even if the app is killed mid-chain.
  Future<void> startFirstLaunchPermissions() async {
    await _markFirstLaunchDone();
    _firstLaunchChainActive = true;
    notifyListeners();
    Map<dynamic, dynamic>? prep;
    try {
      prep = await _api.prepareVpnPermission();
    } catch (_) {}
    if (prep == null || prep['needed'] != true) {
      // VPN permission already granted — skip straight to step 2.
      await completeFirstLaunchVpnStep(granted: true);
    } else {
      // The native side launched the system prepare intent and this
      // future completed only when the user answered it, so the
      // grant flag arrives here — finish step 1 from it.
      await completeFirstLaunchVpnStep(
          granted: prep['granted'] == true);
    }
  }

  /// Entry point: user tapped Skip (or dismissed) the intro dialog.
  Future<void> skipFirstLaunchPermissions() async {
    await _markFirstLaunchDone();
  }

  Future<void> _markFirstLaunchDone() async {
    _firstLaunchDone = true;
    notifyListeners();
    try {
      await _api.setPref(key: 'permissions_asked', value: true);
    } catch (_) {}
  }

  /// Step 1 result: the VPN permission prompt settled.
  Future<void> completeFirstLaunchVpnStep({required bool granted}) async {
    if (!granted) _firstLaunchVpnDenied = true;
    try {
      await _api.requestNotificationPermission();
    } catch (_) {}
    // Step 2 (notification) is informational only — proceed
    // regardless of its result.
    await completeFirstLaunchNotificationStep();
  }

  /// Step 2 settled: step 3 is the "Install unknown apps" allowance
  /// for the in-app updater. (In this test build the updater is
  /// disabled, so the dialog only offers the setting; it never
  /// blocks Home.)
  Future<void> completeFirstLaunchNotificationStep() async {
    _firstLaunchChainActive = false;
    notifyListeners();
    var canInstall = true;
    try {
      canInstall = await _api.canRequestPackageInstalls();
    } catch (_) {}
    if (!canInstall) {
      _showInstallAppsDialog = true;
      notifyListeners();
    }
    unawaited(maybeAutoConnect());
  }

  Future<void> openInstallAppsSettings() async {
    _showInstallAppsDialog = false;
    notifyListeners();
    try {
      await _api.openInstallAppsSettings();
    } catch (_) {}
  }

  void dismissInstallAppsDialog() {
    _showInstallAppsDialog = false;
    notifyListeners();
  }
}
