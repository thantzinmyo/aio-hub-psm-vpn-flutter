// PingService — Dart port of vpn/PingTester.kt.
//
// Measures the TCP connect latency (ms) to each server's
// address:port — a "TCP ping". No root is needed (unlike ICMP,
// which needs a raw socket). The address/port come from the native
// side (VpnPlugin.getServerEndpoints) — the LINKS never cross, only
// host/port metadata, and only the host/port are used here.
//
// The app excludes its own package from the VPN TUN
// (addDisallowedApplication), so pings go direct — even while the
// VPN is connected — and measure the real latency to each server.
// A connect that fails or times out returns -1.
//
// Hysteria2 is UDP/QUIC-only: a TCP connect cannot measure it, so
// it reports -1 (shown as "—") until a UDP/QUIC probe exists.

import 'dart:async';
import 'dart:io';

/// One ping target from VpnPlugin.getServerEndpoints().
class ServerEndpoint {
  const ServerEndpoint({
    required this.name,
    required this.host,
    required this.port,
    required this.protocol,
  });

  factory ServerEndpoint.fromMap(Map<dynamic, dynamic> m) {
    return ServerEndpoint(
      name: (m['name'] ?? '').toString(),
      host: (m['host'] ?? '').toString(),
      port: m['port'] is int
          ? m['port'] as int
          : int.tryParse((m['port'] ?? '0').toString()) ?? 0,
      protocol: (m['protocol'] ?? '').toString(),
    );
  }

  final String name;
  final String host;
  final int port;

  /// Display protocol label ("VMess", "Hysteria2", ...).
  final String protocol;
}

class PingService {
  static const int _timeoutMs = 3000;

  Future<int> ping(String address, int port) async {
    if (address.isEmpty || port <= 0) return -1;
    final start = DateTime.now();
    try {
      final socket = await Socket.connect(
        address,
        port,
        timeout: const Duration(milliseconds: _timeoutMs),
      );
      socket.destroy();
      return DateTime.now().difference(start).inMilliseconds;
    } catch (_) {
      return -1;
    }
  }

  /// Pings every endpoint in parallel so a full list takes ~1-3s,
  /// not one timeout per server. Returns name -> ping ms
  /// (-1 = failed). Hysteria2 endpoints are reported -1 without
  /// connecting.
  Future<Map<String, int>> pingAll(
    List<ServerEndpoint> endpoints,
  ) async {
    final results = await Future.wait(
      endpoints.map((e) async {
        if (e.protocol.toLowerCase() == 'hysteria2') {
          return MapEntry(e.name, -1);
        }
        final ms = await ping(e.host, e.port);
        return MapEntry(e.name, ms);
      }),
    );
    return Map.fromEntries(results);
  }
}
