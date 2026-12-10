// ApiClient — Dart port of data/Api.kt (ApiClient) for the calls
// that do NOT carry server links: redeem, getStatus, reportKey and
// the update check. ONLY getServers (the link path) stays native —
// see VpnPlugin / ServerRepository.
//
//   POST /v1/redeem      {code, device_id}
//   GET  /v1/status/{id}?date=yyyy-MM-dd
//   POST /v1/key-report  {device_id, key_name, kind, key_value}
//   GET  /v1/update      (update manifest, via the Backend)
//
// SECURITY GAP (disclosed, same as the Windows app): Dart's
// HttpClient exposes only the LEAF certificate, so the OkHttp
// intermediate pin (Cloudflare WE1, Security.kt) CANNOT be done
// here — these calls use the system trust store. The native
// getServers path keeps the pin. A forged cert from a
// user-installed CA would be accepted for THESE calls only; the
// backend still enforces everything server-side (redeem codes are
// single-use, premium is decided server-side).
//
// VPN-AWARE ROUTING (port of Api.kt vpnAwareProxySelector): while
// the app's own VPN is connected, the app's traffic is excluded
// from the TUN — but on some devices (notably Xiaomi/HyperOS) that
// bypass path is broken and calls hang. So while connected, calls
// go through the V2Ray SOCKS proxy on 127.0.0.1:10808 instead (the
// app only talks to localhost; the core forwards it out through
// the VPN server). When disconnected, calls go direct. AppState
// sets [useSocks] from the VPN state. A failed SOCKS attempt falls
// back to direct, exactly like the native selector's
// listOf(socks, NO_PROXY).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'app_log.dart';

const String kBackendBaseUrl =
    'https://aio-hub-psm-backend.thantzinmyothant.workers.dev';
const String kApiUserAgent = 'AIOHUBPSM/1.0 (Android)';

/// V2Ray SOCKS proxy port (V2RayConfigBuilder.SOCKS_PORT).
const int kV2raySocksPort = 10808;

int _asInt(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? 0;
  return 0;
}

String _asString(dynamic v) => (v ?? '').toString();

Map<String, dynamic> _asMap(dynamic v) {
  if (v is Map) return Map<String, dynamic>.from(v);
  return <String, dynamic>{};
}

/// POST /v1/redeem response (RedeemResponse in Api.kt).
class RedeemResponse {
  const RedeemResponse({
    this.ok = false,
    this.isPremium = false,
    this.planDays = 0,
    this.expiresAt,
    this.daysLeft = 0,
    this.error,
    this.messageMy,
    this.messageEn,
  });

  factory RedeemResponse.fromJson(Map<String, dynamic> j) {
    return RedeemResponse(
      ok: j['ok'] == true,
      isPremium: j['is_premium'] == true,
      planDays: _asInt(j['plan_days']),
      expiresAt: (j['expires_at'] as String?)?.isEmpty == true
          ? null
          : j['expires_at'] as String?,
      daysLeft: _asInt(j['days_left']),
      error: j['error'] as String?,
      messageMy: j['message_my'] as String?,
      messageEn: j['message_en'] as String?,
    );
  }

  final bool ok;
  final bool isPremium;
  final int planDays;
  final String? expiresAt;
  final int daysLeft;
  final String? error;
  final String? messageMy;
  final String? messageEn;
}

/// GET /v1/status response (StatusResponse in Api.kt).
class StatusResponse {
  const StatusResponse({
    this.ok = false,
    this.deviceId = '',
    this.isPremium = false,
    this.expiresAt,
    this.daysLeft = 0,
    this.freeUsedSeconds = 0,
    this.freeRemainingSeconds = 7200,
    this.freeDailyLimitSeconds = 7200,
    this.error,
    this.messageMy,
  });

  factory StatusResponse.fromJson(Map<String, dynamic> j) {
    return StatusResponse(
      ok: j['ok'] == true,
      deviceId: _asString(j['device_id']),
      isPremium: j['is_premium'] == true,
      expiresAt: (j['expires_at'] as String?)?.isEmpty == true
          ? null
          : j['expires_at'] as String?,
      daysLeft: _asInt(j['days_left']),
      freeUsedSeconds: _asInt(j['free_used_seconds']),
      freeRemainingSeconds: _asInt(j['free_remaining_seconds']),
      freeDailyLimitSeconds: _asInt(j['free_daily_limit_seconds']),
      error: j['error'] as String?,
      messageMy: j['message_my'] as String?,
    );
  }

  final bool ok;
  final String deviceId;
  final bool isPremium;
  final String? expiresAt;
  final int daysLeft;

  /// Seconds of free-server time used today (Backend truth).
  final int freeUsedSeconds;

  /// Seconds of free-server time left today (Backend truth).
  final int freeRemainingSeconds;
  final int freeDailyLimitSeconds;
  final String? error;
  final String? messageMy;
}

/// GET /v1/update response (UpdateChecker.UpdateInfo in Api.kt).
class UpdateInfo {
  const UpdateInfo({
    this.versionCode = 0,
    this.versionName = '',
    this.apkUrl = '',
    this.forceUpdate = false,
    this.notes = const [],
    this.sha256 = '',
  });

  factory UpdateInfo.fromJson(Map<String, dynamic> j) {
    final notes = (j['notes'] as List? ?? [])
        .map((e) => e.toString())
        .toList();
    return UpdateInfo(
      versionCode: _asInt(j['versionCode']),
      versionName: _asString(j['versionName']),
      apkUrl: _asString(j['apkUrl']),
      forceUpdate: j['forceUpdate'] == true,
      notes: notes,
      sha256: _asString(j['sha256']),
    );
  }

  final int versionCode;
  final String versionName;
  final String apkUrl;
  final bool forceUpdate;
  final List<String> notes;

  /// SHA-256 (lowercase hex) of the release APK, published in
  /// update.json. Empty when the release predates hash publishing.
  final String sha256;
}

/// Minimal buffered reader for the SOCKS5 handshake. A Socket is
/// single-subscription, so [cancel] must run before the socket is
/// handed to SecureSocket.secure.
class _SocksReader {
  _SocksReader(this.socket);

  final Socket socket;
  final List<int> _buf = [];
  StreamSubscription<List<int>>? _sub;
  Completer<void>? _waiter;

  Future<List<int>> readExact(int n) async {
    while (_buf.length < n) {
      await _waitForData();
    }
    final out = _buf.sublist(0, n);
    _buf.removeRange(0, n);
    return out;
  }

  Future<void> _waitForData() async {
    final c = Completer<void>();
    _waiter = c;
    _sub ??= socket.listen(
      (chunk) {
        _buf.addAll(chunk);
        _waiter?.complete();
        _waiter = null;
      },
      onError: (Object e) {
        _waiter?.completeError(e);
        _waiter = null;
      },
      onDone: () {
        _waiter?.completeError(
          const SocketException('SOCKS proxy closed the connection'),
        );
        _waiter = null;
      },
      cancelOnError: true,
    );
    try {
      await c.future.timeout(const Duration(seconds: 5));
    } finally {
      if (_waiter == c) _waiter = null;
    }
  }

  Future<void> cancel() async {
    await _sub?.cancel();
    _sub = null;
  }
}

class ApiClient {
  static HttpClient _newHttpClient() {
    return HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..findProxy = (_) => 'DIRECT';
  }

  ApiClient._internal() : _client = _newHttpClient();

  final HttpClient _client;

  /// Set by AppState from the VPN state: true while connected.
  /// The connection factory (installed by [create]) closes over
  /// this instance, so the flag is read live on every connection.
  bool useSocks = false;

  /// Creates an ApiClient whose connections route via SOCKS while
  /// [useSocks] is true (see the file header). The factory closes
  /// over this instance so the flag is read live per connection.
  factory ApiClient.create() {
    final api = ApiClient._internal();
    api._client.connectionFactory =
        (Uri uri, String? proxyHost, int? proxyPort) {
      Future<Socket> connect() async {
        if (uri.scheme == 'https') {
          if (api.useSocks) {
            try {
              return await api._socksSecure(uri);
            } catch (e) {
              AppLog.d(
                'ApiClient',
                'SOCKS route failed, falling back to direct: $e',
              );
            }
          }
          return SecureSocket.connect(
            uri.host,
            uri.port,
            timeout: const Duration(seconds: 15),
          );
        }
        return Socket.connect(
          uri.host,
          uri.port,
          timeout: const Duration(seconds: 15),
        );
      }

      return Future.value(
        ConnectionTask.fromSocket(connect(), () {}),
      );
    };
    return api;
  }

  /// SOCKS5 CONNECT to [uri] through 127.0.0.1:10808, then TLS.
  /// No-auth only (the V2Ray SOCKS inbound has no auth).
  Future<SecureSocket> _socksSecure(Uri uri) async {
    final socket = await Socket.connect(
      '127.0.0.1',
      kV2raySocksPort,
      timeout: const Duration(seconds: 5),
    );
    try {
      final reader = _SocksReader(socket);
      try {
        socket.add(const [0x05, 0x01, 0x00]);
        await socket.flush();
        final method = await reader.readExact(2);
        if (method[0] != 0x05 || method[1] != 0x00) {
          throw const SocketException('SOCKS5 no-auth rejected');
        }
        final hostBytes = utf8.encode(uri.host);
        socket.add(<int>[
          0x05, 0x01, 0x00, 0x03, hostBytes.length,
          ...hostBytes,
          (uri.port >> 8) & 0xff,
          uri.port & 0xff,
        ]);
        await socket.flush();
        final head = await reader.readExact(4);
        if (head[0] != 0x05 || head[1] != 0x00) {
          throw SocketException(
            'SOCKS5 CONNECT failed (rep=${head[1]})',
          );
        }
        final atyp = head[3];
        final addrLen = atyp == 0x01
            ? 4
            : atyp == 0x04
                ? 16
                : atyp == 0x03
                    ? (await reader.readExact(1))[0]
                    : throw const SocketException('SOCKS5 bad ATYP');
        await reader.readExact(addrLen + 2);
      } finally {
        await reader.cancel();
      }
      return await SecureSocket.secure(socket, host: uri.host);
    } catch (_) {
      socket.destroy();
      rethrow;
    }
  }

  Future<Map<String, dynamic>?> _getJson(String path) async {
    try {
      final req =
          await _client.getUrl(Uri.parse('$kBackendBaseUrl$path'));
      req.headers.set(HttpHeaders.userAgentHeader, kApiUserAgent);
      final res = await req.close().timeout(
            const Duration(seconds: 15),
          );
      final body = await res
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 15));
      if (body.isEmpty) return null;
      return _asMap(jsonDecode(body));
    } catch (e) {
      AppLog.e('ApiClient', 'GET $path failed', e);
      return null;
    }
  }

  Future<Map<String, dynamic>?> _postJson(
    String path,
    Map<String, Object?> json,
  ) async {
    try {
      final req =
          await _client.postUrl(Uri.parse('$kBackendBaseUrl$path'));
      req.headers.set(HttpHeaders.userAgentHeader, kApiUserAgent);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(json));
      final res = await req.close().timeout(
            const Duration(seconds: 15),
          );
      final body = await res
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 15));
      if (body.isEmpty) return null;
      return _asMap(jsonDecode(body));
    } catch (e) {
      AppLog.e('ApiClient', 'POST $path failed', e);
      return null;
    }
  }

  /// POST /v1/redeem — one code, one device, one use (enforced
  /// server-side). Returns null on transport failure (the caller
  /// maps that to 'network'); a parsed body with ok=false carries
  /// the backend error + message_my.
  Future<RedeemResponse?> redeem(String code, String deviceId) async {
    final j = await _postJson('/v1/redeem', {
      'code': code,
      'device_id': deviceId,
    });
    if (j == null) return null;
    return RedeemResponse.fromJson(j);
  }

  /// GET /v1/status/{device_id}?date=yyyy-MM-dd — the date is the
  /// device-local day, so the free-server "today" matches what the
  /// user sees. Returns null on transport failure.
  Future<StatusResponse?> getStatus(
    String deviceId, {
    String date = '',
  }) async {
    final path = date.isNotEmpty
        ? '/v1/status/$deviceId?date=$date'
        : '/v1/status/$deviceId';
    final j = await _getJson(path);
    if (j == null) return null;
    return StatusResponse.fromJson(j);
  }

  /// POST /v1/key-report — the app reports that the user added one
  /// of their own keys or a subscription link (v1.3.1). Sends the
  /// key NAME + device + time, and (v1.3.2, at the shop owner's
  /// request) the FULL key / sub URL as well, so the Admin can see
  /// exactly which key/sub was added. The Backend forwards the
  /// full value to the Admin's Telegram and never stores it in its
  /// database. Best-effort: failures are silent and never block
  /// adding the key. The [keyValue] is in Dart memory only
  /// transiently at add time — callers must not store it.
  Future<bool> reportKey(
    String deviceId,
    String keyName,
    String kind, [
    String keyValue = '',
  ]) async {
    final j = await _postJson('/v1/key-report', {
      'device_id': deviceId,
      'key_name': keyName,
      'kind': kind,
      'key_value': keyValue,
    });
    if (j == null) return false;
    return j['ok'] == true;
  }

  /// GET /v1/update — the latest release info, fetched server-side
  /// from the repo's update.json. Returns null on any failure, so
  /// callers fall through (UpdateChecker maps null to Failed).
  Future<UpdateInfo?> getUpdateInfo() async {
    final j = await _getJson('/v1/update');
    if (j == null) return null;
    final info = UpdateInfo.fromJson(j);
    if (info.versionCode <= 0) return null;
    return info;
  }

  void close() {
    _client.close(force: true);
  }
}
