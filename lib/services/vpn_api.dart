// VpnApi — MethodChannel / EventChannel wrapper around the native
// Kotlin plugin (VpnPlugin.kt). See CONTRACT.md.
//
// Server LINKS never cross this bridge: the native side strips them
// and Dart connects by server NAME only.
//
// THIN BRIDGE ("full Flutter code" standard): the Backend API
// (redeem / status / key-report / update check), usage history,
// custom-server and subscription metadata, ping, the premium
// reminder and crash handling all live in Dart services now
// (lib/services/). This wrapper keeps ONLY the calls that must
// touch the VPN engine or the native link vault. The backend calls
// live in ApiClient (lib/services/api_client.dart), NOT here.
//
// One bridging detail: AppState stores the first-launch flag via
// setPref(key: 'permissions_asked'), but the native plugin keeps
// that flag in its own first-launch prefs file, exposed as
// firstLaunchDone / markFirstLaunchDone. This wrapper translates
// both directions so AppState's assumption holds:
//   getPrefs() injects 'permissions_asked' from firstLaunchDone()
//   setPref('permissions_asked', true) calls markFirstLaunchDone()

import 'dart:async';

import 'package:flutter/services.dart';

Map<String, dynamic> _asMap(dynamic v) {
  if (v is Map) return Map<String, dynamic>.from(v);
  return <String, dynamic>{};
}

List<Map<String, dynamic>> _asMapList(dynamic v) {
  if (v is List) {
    return v.whereType<Map>().map(_asMap).toList();
  }
  return <Map<String, dynamic>>[];
}

/// One installed app (split-tunnel picker). The icon is a 96px PNG
/// (empty bytes when the icon could not be read).
class InstalledApp {
  const InstalledApp({
    required this.label,
    required this.packageName,
    required this.iconBytes,
  });

  factory InstalledApp.fromMap(Map<dynamic, dynamic> m) {
    final icon = m['icon'];
    return InstalledApp(
      label: (m['label'] ?? '').toString(),
      packageName: (m['packageName'] ?? '').toString(),
      iconBytes: icon is Uint8List
          ? icon
          : icon is List
              ? Uint8List.fromList(icon.whereType<int>().toList())
              : Uint8List(0),
    );
  }

  final String label;
  final String packageName;
  final Uint8List iconBytes;
}

class VpnApi {
  VpnApi({MethodChannel? channel, EventChannel? events})
      : _channel = channel ??
            const MethodChannel('com.aiohub.psm.vpn/vpn'),
        _events = events ??
            const EventChannel('com.aiohub.psm.vpn/vpn-events');

  final MethodChannel _channel;
  final EventChannel _events;

  /// Full getVpnState snapshots pushed by the native side on every
  /// VpnManager.state change, free-limit flag change and IP change.
  Stream<Map<String, dynamic>> get events =>
      _events.receiveBroadcastStream().map(_asMap);

  Future<String> getDeviceId() async {
    final v = await _channel.invokeMethod<String>('getDeviceId');
    return v ?? '';
  }

  Future<Map<String, dynamic>> getPrefs() async {
    final raw = await _channel.invokeMethod('getPrefs');
    final prefs = _asMap(raw);
    // Bridge the first-launch flag (see file header).
    try {
      final done =
          await _channel.invokeMethod<bool>('firstLaunchDone');
      prefs['permissions_asked'] = done == true;
    } catch (_) {
      prefs['permissions_asked'] = false;
    }
    return prefs;
  }

  Future<void> setPref({required String key, required dynamic value}) async {
    // Bridge the first-launch flag (see file header).
    if (key == 'permissions_asked') {
      if (value == true) {
        await _channel.invokeMethod('markFirstLaunchDone');
      }
      return;
    }
    await _channel.invokeMethod('setPref', {'key': key, 'value': value});
  }

  Future<Map<String, dynamic>?> loadCachedServers() async {
    final raw = await _channel.invokeMethod('loadCachedServers');
    if (raw == null) return null;
    return _asMap(raw);
  }

  Future<Map<String, dynamic>> refreshServers() async {
    final raw = await _channel.invokeMethod('refreshServers');
    final m = _asMap(raw);
    if (m.isEmpty) return {'ok': false, 'error': 'native_error'};
    return m;
  }

  Future<Map<String, dynamic>> connect({required String name}) async {
    final raw =
        await _channel.invokeMethod('connect', {'name': name});
    final m = _asMap(raw);
    if (m.isEmpty) return {'ok': false, 'error': 'native_error'};
    return m;
  }

  Future<void> disconnect() async {
    await _channel.invokeMethod('disconnect');
  }

  Future<Map<String, dynamic>> getVpnState() async {
    final raw = await _channel.invokeMethod('getVpnState');
    return _asMap(raw);
  }

  Future<void> selectServer({required String name}) async {
    await _channel.invokeMethod('selectServer', {'name': name});
  }

  Future<String> getSelectedServer() async {
    final v = await _channel.invokeMethod<String>('getSelectedServer');
    return v ?? '';
  }

  /// MIGRATION-ONLY read: the native vault's custom-server metadata
  /// ({id, name, protocol, source, subId, addedAt}, NO link). Used
  /// once by CustomStore.init() when Dart's store is empty; Dart
  /// owns the list afterwards. The vault keeps the links.
  Future<List<Map<String, dynamic>>> getCustomServers() async {
    final raw = await _channel.invokeMethod('getCustomServers');
    return _asMapList(raw);
  }

  Future<Map<String, dynamic>> addCustomKey({required String link}) async {
    final raw =
        await _channel.invokeMethod('addCustomKey', {'link': link});
    final m = _asMap(raw);
    if (m.isEmpty) return {'ok': false, 'error': 'native_error'};
    return m;
  }

  Future<void> removeCustomServer({required String id}) async {
    await _channel.invokeMethod('removeCustomServer', {'id': id});
  }

  /// MIGRATION-ONLY read: the native vault's subscriptions. Used
  /// once by CustomStore.init() when Dart's store is empty.
  Future<List<Map<String, dynamic>>> getSubscriptions() async {
    final raw = await _channel.invokeMethod('getSubscriptions');
    return _asMapList(raw);
  }

  Future<Map<String, dynamic>> addSubscription({
    required String name,
    required String url,
  }) async {
    final raw = await _channel.invokeMethod(
        'addSubscription', {'name': name, 'url': url});
    final m = _asMap(raw);
    if (m.isEmpty) return {'ok': false, 'error': 'native_error'};
    return m;
  }

  Future<Map<String, dynamic>> refreshSubscription(
      {required String id}) async {
    final raw = await _channel.invokeMethod(
        'refreshSubscription', {'id': id});
    final m = _asMap(raw);
    if (m.isEmpty) return {'ok': false, 'error': 'native_error'};
    return m;
  }

  Future<void> removeSubscription({required String id}) async {
    await _channel.invokeMethod('removeSubscription', {'id': id});
  }

  /// Split-tunnel app picker: installed launcher apps with label,
  /// package name and 96px PNG icon (empty bytes when unreadable).
  Future<List<InstalledApp>> getInstalledApps() async {
    final raw = await _channel.invokeMethod('getInstalledApps');
    return _asMapList(raw).map(InstalledApp.fromMap).toList();
  }

  /// Thin forwarding for the Dart status call: adopt the Backend's
  /// free-used total into the service's local counter.
  Future<void> syncFreeUsed({required int seconds}) async {
    await _channel.invokeMethod('syncFreeUsed', {'seconds': seconds});
  }

  /// Ping metadata ONLY ({name, host, port, protocol}, no link,
  /// no credentials) for every server with a link. Used by the
  /// Dart PingService.
  Future<List<Map<String, dynamic>>> getServerEndpoints() async {
    final raw = await _channel.invokeMethod('getServerEndpoints');
    return _asMapList(raw);
  }

  Future<void> dismissFreeLimit() async {
    await _channel.invokeMethod('dismissFreeLimit');
  }

  Future<Map<String, dynamic>> getAppVersion() async {
    final raw = await _channel.invokeMethod('getAppVersion');
    return _asMap(raw);
  }

  /// First-launch chain step 1. The native side launches the system
  /// VPN-prepare intent when needed and this future completes only
  /// when the user answers: {needed, granted}.
  Future<Map<String, dynamic>> prepareVpnPermission() async {
    final raw = await _channel.invokeMethod('prepareVpnPermission');
    return _asMap(raw);
  }

  Future<void> requestNotificationPermission() async {
    await _channel.invokeMethod('requestNotificationPermission');
  }

  Future<bool> canRequestPackageInstalls() async {
    final v =
        await _channel.invokeMethod<bool>('canRequestPackageInstalls');
    return v ?? true;
  }

  Future<void> openInstallAppsSettings() async {
    await _channel.invokeMethod('openInstallAppsSettings');
  }
}
