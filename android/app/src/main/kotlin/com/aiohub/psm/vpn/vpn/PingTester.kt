package com.aiohub.psm.vpn.vpn

import com.aiohub.psm.vpn.data.ServerInfo
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.withContext
import java.net.InetSocketAddress
import java.net.Socket

/**
 * Server ping (v1.2.0): measures the TCP connect latency (ms) to each
 * server's address:port — a "TCP ping". No root is needed (unlike ICMP,
 * which needs a raw socket). The address/port come from parsing the
 * server LINK the Backend already sent this device, or from a
 * user-added key (v1.3.0); the link itself is never stored or logged,
 * and only the host/port are used here.
 *
 * The app excludes its own package from the VPN TUN
 * (addDisallowedApplication), so pings go direct — even while the VPN
 * is connected — and measure the real latency to each server.
 * A connect that fails or times out returns -1.
 */
object PingTester {

    fun ping(address: String, port: Int, timeoutMs: Int = 3000): Long {
        if (address.isBlank() || port <= 0) return -1L
        val start = System.nanoTime()
        return try {
            Socket().use { socket ->
                socket.connect(InetSocketAddress(address, port), timeoutMs)
            }
            (System.nanoTime() - start) / 1_000_000L
        } catch (_: Exception) {
            -1L
        }
    }

    /**
     * Pings every server that has a link (locked servers carry no link
     * and cannot be pinged — they are skipped). All pings run in
     * parallel so a full list takes ~1-3s, not one timeout per server.
     * Returns name -> ping ms (-1 = failed).
     */
    suspend fun pingAll(servers: List<ServerInfo>): Map<String, Long> =
        withContext(Dispatchers.IO) {
            servers.filter { it.link.isNotBlank() }.map { server ->
                async {
                    val parsed = ServerLinkParser.parse(server.link)
                    val ms = when (parsed) {
                        is ParsedServer.Vless -> ping(parsed.address, parsed.port)
                        is ParsedServer.Vmess -> ping(parsed.address, parsed.port)
                        is ParsedServer.Shadowsocks -> ping(parsed.address, parsed.port)
                        is ParsedServer.Trojan -> ping(parsed.address, parsed.port)
                        is ParsedServer.Socks -> ping(parsed.address, parsed.port)
                        is ParsedServer.Http -> ping(parsed.address, parsed.port)
                        // Hysteria2 (v1.4.0) is UDP/QUIC-only: a TCP
                        // connect cannot measure it, so it reports -1
                        // (shown as "—") until a UDP/QUIC probe exists.
                        is ParsedServer.Hysteria2 -> -1L
                        null -> -1L
                    }
                    server.name to ms
                }
            }.awaitAll().toMap()
        }
}
