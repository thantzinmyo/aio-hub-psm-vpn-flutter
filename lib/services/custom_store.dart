// CustomStore — Dart port of the custom-server / subscription
// STORE in data/CustomServers.kt (CustomServerStore).
//
// SPLIT STORE (security boundary from v1.5.0): Dart owns the
// METADATA — server names, protocols, subscription URLs and quota
// — in shared_preferences. The LINKS stay in the native vault
// (CustomServerStore, unchanged, EncryptedSharedPreferences
// "aiohub_custom"): Dart never holds a server link, and the native
// side resolves a name to its link at connect time. The link
// parsing (linkDisplayName, parseSubscriptionBody, ServerLinkParser)
// likewise stays native — only the parsed metadata crosses.
//
//   Dart shared_preferences keys (same key names as Kotlin, but in
//   Flutter's own prefs file):
//     "custom_servers_json" -> [{id, name, protocol, source,
//                                sub_id, added_at}]
//     "subscriptions_json"  -> [{id, name, url, last_refresh,
//                                usage: {upload, download, total,
//                                        expire}}]
//
// MIGRATION (one time): a Flutter test build that already stored
// customs natively has them in the vault but not in Dart's store.
// On first init, when Dart's store is empty, the metadata is
// imported once from the native side (VpnApi.getCustomServers /
// getSubscriptions — kept as migration-only reads) and a flag is
// set so the import never runs again. The vault keeps the links;
// Dart only mirrors the metadata.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'app_log.dart';

int _asInt(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? 0;
  return 0;
}

/// A server the user added (pasted key or subscription import).
/// No link — it never leaves native code.
class CustomServer {
  const CustomServer({
    required this.id,
    required this.name,
    this.protocol = '',
    this.source = 'manual',
    this.subId,
    this.addedAt = 0,
  });

  factory CustomServer.fromMap(Map<dynamic, dynamic> m) {
    return CustomServer(
      id: (m['id'] ?? '').toString(),
      name: (m['name'] ?? '').toString(),
      protocol: (m['protocol'] ?? '').toString(),
      source: (m['source'] ?? 'manual').toString(),
      subId: m['subId']?.toString(),
      addedAt: _asInt(m['addedAt']),
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'protocol': protocol,
        'source': source,
        'subId': subId,
        'addedAt': addedAt,
      };

  final String id;
  final String name;

  /// Display protocol label derived natively from the link scheme
  /// (e.g. "VMess", "VLESS", "SS") — see VpnPlugin.protocolLabel.
  /// Empty only for a server whose link had no known scheme.
  final String protocol;

  /// 'manual' (pasted key) or 'sub' (subscription import).
  final String source;

  /// Subscription id this server came from, or null.
  final String? subId;

  /// Epoch millis when the server was added.
  final int addedAt;
}

/// Panel quota/expiry for one subscription (SubUsage in
/// data/CustomServers.kt).
class SubUsage {
  const SubUsage({
    this.upload = 0,
    this.download = 0,
    this.total = 0,
    this.expire = 0,
  });

  factory SubUsage.fromMap(Map<dynamic, dynamic>? m) {
    if (m == null) return const SubUsage();
    return SubUsage(
      upload: _asInt(m['upload']),
      download: _asInt(m['download']),
      total: _asInt(m['total']),
      expire: _asInt(m['expire']),
    );
  }

  Map<String, dynamic> toMap() => {
        'upload': upload,
        'download': download,
        'total': total,
        'expire': expire,
      };

  final int upload;
  final int download;
  final int total;

  /// Unix seconds (the panel's Subscription-Userinfo `expire`).
  final int expire;

  int get used => upload + download;
  int get remaining => total > 0 ? (total - used < 0 ? 0 : total - used) : 0;

  /// True when the panel sent any quota/expiry at all.
  bool get hasData => total > 0 || expire > 0;

  /// Fraction used, 0..1, for a progress bar (0 when no quota).
  double get usedFraction =>
      total > 0 ? (used / total).clamp(0.0, 1.0) : 0.0;
}

class Subscription {
  const Subscription({
    required this.id,
    required this.name,
    required this.url,
    this.lastRefresh = 0,
    this.usage = const SubUsage(),
  });

  factory Subscription.fromMap(Map<dynamic, dynamic> m) {
    return Subscription(
      id: (m['id'] ?? '').toString(),
      name: (m['name'] ?? '').toString(),
      url: (m['url'] ?? '').toString(),
      lastRefresh: _asInt(m['lastRefresh']),
      usage: SubUsage.fromMap(
        m['usage'] is Map ? m['usage'] as Map<dynamic, dynamic> : null,
      ),
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'url': url,
        'lastRefresh': lastRefresh,
        'usage': usage.toMap(),
      };

  final String id;
  final String name;
  final String url;

  /// Last refresh, epoch millis.
  final int lastRefresh;
  final SubUsage usage;
}

class CustomStore {
  static const String _keyServers = 'custom_servers_json';
  static const String _keySubs = 'subscriptions_json';
  static const String _keyMigrated = 'custom_store_migrated_v1';

  SharedPreferences? _prefs;
  bool _initialised = false;

  List<CustomServer> servers = [];
  List<Subscription> subscriptions = [];

  /// Load the Dart store. [readNativeCustoms] / [readNativeSubs]
  /// are the one-time migration reads (VpnApi.getCustomServers /
  /// getSubscriptions); they run only when Dart's store is empty
  /// and the migration flag is unset.
  Future<void> init({
    Future<List<Map<String, dynamic>>> Function()? readNativeCustoms,
    Future<List<Map<String, dynamic>>> Function()? readNativeSubs,
  }) async {
    if (_initialised) return;
    _prefs = await SharedPreferences.getInstance();
    final prefs = _prefs!;
    servers = _decodeServers(prefs.getString(_keyServers));
    subscriptions = _decodeSubs(prefs.getString(_keySubs));
    if (servers.isEmpty &&
        subscriptions.isEmpty &&
        prefs.getBool(_keyMigrated) != true) {
      // One-time import from the native vault's metadata.
      var imported = false;
      try {
        final nativeCustoms = await readNativeCustoms?.call() ?? [];
        final nativeSubs = await readNativeSubs?.call() ?? [];
        if (nativeCustoms.isNotEmpty || nativeSubs.isNotEmpty) {
          servers =
              nativeCustoms.map(CustomServer.fromMap).toList();
          subscriptions =
              nativeSubs.map(Subscription.fromMap).toList();
          imported = true;
        }
      } catch (e) {
        AppLog.e('CustomStore', 'migration from native vault failed', e);
      }
      await prefs.setBool(_keyMigrated, true);
      if (imported) {
        await saveServers(servers);
        await saveSubscriptions(subscriptions);
      }
    }
    _initialised = true;
  }

  Future<void> saveServers(List<CustomServer> list) async {
    servers = List.of(list);
    final prefs = _prefs;
    if (prefs == null) return;
    try {
      await prefs.setString(
        _keyServers,
        jsonEncode(list.map((s) => s.toMap()).toList()),
      );
    } catch (e) {
      AppLog.e('CustomStore', 'save servers failed', e);
    }
  }

  Future<void> saveSubscriptions(List<Subscription> list) async {
    subscriptions = List.of(list);
    final prefs = _prefs;
    if (prefs == null) return;
    try {
      await prefs.setString(
        _keySubs,
        jsonEncode(list.map((s) => s.toMap()).toList()),
      );
    } catch (e) {
      AppLog.e('CustomStore', 'save subscriptions failed', e);
    }
  }

  List<CustomServer> _decodeServers(String? json) {
    if (json == null || json.isEmpty) return [];
    try {
      final decoded = jsonDecode(json);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map(CustomServer.fromMap)
            .toList();
      }
    } catch (e) {
      AppLog.e('CustomStore', 'saved custom servers unreadable', e);
    }
    return [];
  }

  List<Subscription> _decodeSubs(String? json) {
    if (json == null || json.isEmpty) return [];
    try {
      final decoded = jsonDecode(json);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map(Subscription.fromMap)
            .toList();
      }
    } catch (e) {
      AppLog.e('CustomStore', 'saved subscriptions unreadable', e);
    }
    return [];
  }
}
