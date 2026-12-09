package com.aiohub.psm.vpn.vpn

import android.content.Context
import android.util.Base64
import java.io.File
import com.aiohub.psm.vpn.util.AppLog
import libv2ray.CoreCallbackHandler
import libv2ray.CoreController
import libv2ray.Libv2ray
import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.net.URLDecoder
import java.util.concurrent.atomic.AtomicBoolean

// =====================================================================
// VPN core — V2Ray (v1.4.4 revert from sing-box).
//
// The core is libv2ray.aar v5.56.0, downloaded from
// https://github.com/2dust/AndroidLibV2rayLite/releases/tag/v5.56.0
// (the version v1.4.0 shipped; upstream SHA-256
// e553ff5a71140c96b7205e9d09b244481c8ef7827bb1376a29cdb04216600ec4,
// patched SHA-256 cc70a84f197a4517ff00f232a6319fae2ef9a4ee1d9afeb01b8519adb6ab3448
// — the patch strips the InnerClasses attribute from go/*.class with
// ~/workspace/android/manual-build/tools/PatchGoSeq.java, the step
// that made d8/R8 NPE on libv2ray's classes.jar).
// Verified: its libgojni.so carries
// "dep github.com/v2fly/v2ray-core/v5 v5.56.0", the same module line
// as the v1.4.0 APK's libgojni.so.
//
// Java API (verified with javap against the AAR — the NEW
// CoreController API, NOT the old V2RayPoint API from the Nov 9
// snapshot):
//   Libv2ray.initCoreEnv(String envPath, String xudpKey)
//   Libv2ray.newCoreController(CoreCallbackHandler)
//   Libv2ray.checkVersionX()
//   CoreController.startLoop(String configJson) / stopLoop()
//   CoreController.queryStats(String tag, String name) / getIsRunning()
//   CoreCallbackHandler { long startup(); long shutdown();
//                         long onEmitStatus(long, String); }
// initCoreEnv(envPath, "") sets v2ray.location.asset/cert to
// envPath (the app's files dir); the core's file reader falls back
// to the APK's assets/ for geoip.dat / geosite.dat when they are
// not on disk — BUT that fallback needs a registered JVM, and this
// app never registered one, so on a fresh install (empty filesDir)
// the fallback hit Go log.Fatalf("asset: no current JVM") and the
// process exited(1) on every Connect (bugreport 2026-12-09, proven).
// FIX (v1.4.9): GeoAssets.ensure() copies both .dat files from
// assets/ into filesDir at startup, BEFORE initCoreEnv, so the disk
// read always succeeds and the broken fallback is never reached.
// go.Seq.setContext() is also called once at startup (AioHubApp)
// as belt-and-braces, so the fallback would work even if a file
// were ever missing again.
//
// The core runs a local SOCKS inbound on 127.0.0.1:10808 — the ONE
// unified SOCKS port (hev-socks5-tunnel, refreshIp and the API proxy
// selector all point here). Socket bypass: libv2ray has no
// per-socket protect() in this API — the app's own package is
// excluded from the VPN (addDisallowedApplication in AioVpnService),
// so the core's outbound sockets bypass the tunnel instead of
// looping through it. If a method name differs in another libv2ray
// version, adjust ONLY this file (VpnCore is the single touch-point).
//
// Config format: the v4 JSON format (serial.LoadJSONConfig) — the
// loader startLoop uses. Every outbound below was verified against
// the v2ray-core v5.56.0 source (infra/conf/v4/*).
//
// SUPPORTED outbounds (this build):
//   VMess (tcp/ws/grpc, TLS), VLESS (tcp/ws/grpc, TLS + alpn +
//   xtls-rprx-vision flow), Trojan (TLS), Shadowsocks (any method),
//   SOCKS (v5, user/pass or none), HTTP (user/pass or none),
//   Hysteria2 (password auth, TLS + alpn h3 + pinSHA256 +
//   congestion bbr with up/down Mbps + UDP extension).
//
// NOT supported — the core genuinely cannot do these through its
// v4 JSON loader, so the links are refused at import (parse
// returns null, isUnsupportedProtocol() tells the UI why) and an
// already-saved server of one of these shows "unsupported" instead
// of crashing:
//   * TUIC — no TUIC outbound exists in v2ray-core at all.
//   * WireGuard — the outbound exists in the proto but the v4 JSON
//     loader has no builder for it (only a "wireguard" TCP header
//     authenticator, which is unrelated).
//   * VLESS Reality (security=reality) — no reality in v2ray-core.
//   * VLESS/VMess xhttp / httpupgrade transport — the httpupgrade
//     transport EXISTS in the core, but the v4 StreamConfig has no
//     httpupgradeSettings field and TransportProtocol.Build() has
//     no "httpupgrade" case, so a v4 config naming it fails the
//     whole config build ("unknown transport protocol"). Mapping
//     it to ws would be the wrong wire protocol, so it is refused.
//   * Hysteria2 obfs=salamander — the hy2 transport Config has no
//     obfs field. Hysteria2 port hopping (mport) is likewise not
//     expressible — the main port is used, mport is ignored.
//   * uTLS fingerprint (?fp=) — the v4 TLS config has no
//     fingerprint field; the value is dropped and the connection
//     still works without it.
// =====================================================================


/** Parsed server config — never contains anything but one server's connection data. */
sealed class ParsedServer {
    data class Vmess(
        val address: String, val port: Int, val uuid: String, val alterId: Int,
        val network: String, val host: String, val path: String, val tls: String
    ) : ParsedServer()

    data class Shadowsocks(
        val address: String, val port: Int, val method: String, val password: String
    ) : ParsedServer()

    data class Trojan(
        val address: String, val port: Int, val password: String, val sni: String
    ) : ParsedServer()

    /**
     * VLESS (v1.3.0 — user-added keys / subscriptions). Transports:
     * "tcp" (plain or TLS), "ws" and "grpc". Reality
     * ("security=reality") is NOT supported — those links are
     * refused at add time (parseVless returns null). xhttp /
     * httpupgrade is NOT supported either (the v2ray-core v4 JSON
     * loader cannot express the httpupgrade transport — see the
     * header comment), so those links are refused too.
     * ?fp= (uTLS fingerprint) is dropped by the builder — the v4
     * TLS config has no fingerprint field.
     */
    data class Vless(
        val address: String, val port: Int, val uuid: String,
        val network: String,
        val security: String,
        val sni: String, val fingerprint: String, val alpn: List<String>,
        val host: String, val path: String,
        val serviceName: String, val authority: String, val flow: String
    ) : ParsedServer()

    /**
     * Hysteria2 (v1.4.4 — V2Ray core). Link form:
     * `hysteria2://<password>@<host>:<port>/?sni=..&obfs=salamander
     * &obfs-password=..&insecure=1&pinSHA256=..&mport=20000-30000
     * &upmbps=100&downmbps=100&alpn=h3#name` (`hy2://` is the same).
     * The userinfo is the whole password: Hysteria2's userpass auth
     * (`user:password`) is NOT a separate mode, the docs say to fill
     * the `user:password` combination in as the password, so no
     * split is done here.
     * `obfs=salamander` links are REFUSED (parse returns null) —
     * the v2ray-core hy2 transport has no obfs field.
     * `mport` (port hopping range) is parsed but IGNORED by the
     * builder — the core has no port hopping; the main port is used.
     */
    data class Hysteria2(
        val address: String, val port: Int, val password: String,
        val sni: String, val insecure: Boolean,
        val obfsType: String, val obfsPassword: String,
        val pinSHA256: String, val serverPorts: List<String>,
        val upMbps: Int, val downMbps: Int, val alpn: List<String>
    ) : ParsedServer()

    /**
     * SOCKS (v1.4.4 — V2Ray core). Link form:
     * `socks://<user>:<pass>@<host>:<port>#name` or
     * `socks5://<host>:<port>#name` (no auth). The core's SOCKS
     * outbound defaults to version 5; the builder emits "5"
     * explicitly.
     */
    data class Socks(
        val address: String, val port: Int,
        val username: String, val password: String
    ) : ParsedServer()

    /**
     * HTTP proxy (v1.4.4 — V2Ray core). Link form:
     * `http://<user>:<pass>@<host>:<port>#name` (or no auth).
     */
    data class Http(
        val address: String, val port: Int,
        val username: String, val password: String
    ) : ParsedServer()
}

// ---- Server link parser ---------------------------------------------

object ServerLinkParser {

    private fun decodeBase64Lenient(input: String): ByteArray? {
        var s = input.trim().replace(" ", "").replace("\n", "")
        // URL-safe alphabet -> standard alphabet, then pad.
        s = s.replace('-', '+').replace('_', '/')
        while (s.length % 4 != 0) s += "="
        return try {
            Base64.decode(s, Base64.DEFAULT)
        } catch (e: IllegalArgumentException) {
            AppLog.e("LinkParser", "bad base64")
            null
        }
    }

    private fun decodeBase64Text(input: String): String? =
        decodeBase64Lenient(input)?.let { String(it, Charsets.UTF_8) }

    fun parse(link: String): ParsedServer? {
        val raw = link.trim()
        return when {
            raw.startsWith("vless://") -> parseVless(raw.removePrefix("vless://"))
            raw.startsWith("vmess://") -> parseVmess(raw.removePrefix("vmess://"))
            raw.startsWith("ss://") -> parseSs(raw.removePrefix("ss://"))
            raw.startsWith("trojan://") || raw.startsWith("vtrojan://") ->
                parseTrojan(raw.substringAfter("://"))
            raw.startsWith("hysteria2://") || raw.startsWith("hy2://") ->
                parseHysteria2(raw.substringAfter("://"))
            raw.startsWith("socks://") || raw.startsWith("socks5://") ->
                parseSocks(raw.substringAfter("://"))
            raw.startsWith("http://") -> parseHttp(raw.removePrefix("http://"))
            // tuic://, wireguard://, wg:// — no such outbound in the
            // v2ray-core v4 loader; refused (see isUnsupportedProtocol).
            else -> null
        }
    }

    /**
     * True when the link names a protocol the V2Ray core genuinely
     * cannot do (as opposed to a malformed link): TUIC, WireGuard,
     * VLESS Reality, VLESS/VMess xhttp/httpupgrade, Hysteria2 with
     * obfs. The UI uses this to show "unsupported" instead of
     * "invalid key".
     */
    fun isUnsupportedProtocol(link: String): Boolean {
        val raw = link.trim()
        return when {
            raw.startsWith("tuic://") ||
                raw.startsWith("wireguard://") || raw.startsWith("wg://") -> true
            raw.startsWith("vless://") -> {
                try {
                    val uri = URI(raw)
                    val params = queryParams(uri)
                    params["security"]?.lowercase() == "reality" ||
                        params["type"]?.lowercase() in listOf("xhttp", "httpupgrade")
                } catch (_: Exception) { false }
            }
            raw.startsWith("vmess://") -> {
                try {
                    val json = JSONObject(decodeBase64Text(raw.removePrefix("vmess://")) ?: return false)
                    json.optString("net", "tcp").lowercase() in listOf("xhttp", "httpupgrade")
                } catch (_: Exception) { false }
            }
            raw.startsWith("hysteria2://") || raw.startsWith("hy2://") -> {
                try {
                    val uri = URI("hysteria2://" + raw.substringAfter("://"))
                    queryParams(uri)["obfs"]?.lowercase() == "salamander"
                } catch (_: Exception) { false }
            }
            else -> false
        }
    }

    /** Shared query parser for the URI-shaped links (trojan/vless-style). */
    private fun queryParams(uri: URI): Map<String, String> {
        val query = uri.rawQuery ?: return emptyMap()
        return query.split("&").mapNotNull {
            val kv = it.split("=", limit = 2)
            if (kv.size == 2) URLDecoder.decode(kv[0], "UTF-8") to URLDecoder.decode(kv[1], "UTF-8") else null
        }.toMap()
    }

    private fun paramBool(params: Map<String, String>, vararg names: String): Boolean =
        names.any { params[it]?.lowercase() in listOf("1", "true", "yes") }

    private fun parseHysteria2(rest: String): ParsedServer.Hysteria2? {
        return try {
            val uri = URI("hysteria2://" + rest)
            val password = uri.userInfo?.takeIf { it.isNotBlank() } ?: return null
            val host = uri.host ?: return null
            val port = if (uri.port > 0) uri.port else 443
            val params = queryParams(uri)
            // obfs=salamander cannot be expressed in the v2ray-core
            // hy2 transport — refuse the link (unsupported, not invalid).
            if (params["obfs"]?.lowercase() == "salamander") return null
            // Port hopping: mport=20000-30000 is parsed but IGNORED
            // by the builder (the core has no port hopping).
            val serverPorts = params["mport"]?.takeIf { it.isNotBlank() }?.let { range ->
                val parts = range.split("-").map { it.trim() }
                if (parts.size == 2 && parts[0].toIntOrNull() != null && parts[1].toIntOrNull() != null) {
                    listOf("${parts[0]}:${parts[1]}")
                } else emptyList()
            } ?: emptyList()
            ParsedServer.Hysteria2(
                address = host,
                port = port,
                password = password,
                sni = params["sni"]?.takeIf { it.isNotBlank() } ?: host,
                insecure = paramBool(params, "insecure", "allow_insecure", "allowInsecure"),
                obfsType = params["obfs"]?.lowercase().orEmpty().takeIf { it == "salamander" } ?: "",
                obfsPassword = params["obfs-password"] ?: params["obfsPassword"] ?: "",
                pinSHA256 = params["pinSHA256"] ?: "",
                serverPorts = serverPorts,
                upMbps = params["upmbps"]?.toIntOrNull() ?: 0,
                downMbps = params["downmbps"]?.toIntOrNull() ?: 0,
                alpn = params["alpn"]?.split(",")?.map { it.trim() }?.filter { it.isNotEmpty() } ?: emptyList()
            )
        } catch (e: Exception) {
            AppLog.e("LinkParser", "bad hysteria2 link")
            null
        }
    }

    private fun parseSocks(rest: String): ParsedServer.Socks? {
        return try {
            val uri = URI("socks://" + rest)
            val host = uri.host ?: return null
            val port = if (uri.port > 0) uri.port else 1080
            val userinfo = uri.userInfo ?: ""
            val colon = userinfo.indexOf(":")
            val username = if (colon >= 0) URLDecoder.decode(userinfo.substring(0, colon), "UTF-8") else userinfo
            val password = if (colon >= 0) URLDecoder.decode(userinfo.substring(colon + 1), "UTF-8") else ""
            ParsedServer.Socks(host, port, username, password)
        } catch (e: Exception) {
            AppLog.e("LinkParser", "bad socks link")
            null
        }
    }

    private fun parseHttp(rest: String): ParsedServer.Http? {
        return try {
            val uri = URI("http://" + rest)
            val host = uri.host ?: return null
            val port = if (uri.port > 0) uri.port else 8080
            val userinfo = uri.userInfo ?: ""
            val colon = userinfo.indexOf(":")
            val username = if (colon >= 0) URLDecoder.decode(userinfo.substring(0, colon), "UTF-8") else userinfo
            val password = if (colon >= 0) URLDecoder.decode(userinfo.substring(colon + 1), "UTF-8") else ""
            ParsedServer.Http(host, port, username, password)
        } catch (e: Exception) {
            AppLog.e("LinkParser", "bad http link")
            null
        }
    }

    private fun parseVmess(b64: String): ParsedServer.Vmess? {
        return try {
            val json = JSONObject(decodeBase64Text(b64) ?: return null)
            // xhttp / httpupgrade cannot be expressed in the v4 JSON
            // loader — refuse the link (unsupported, not invalid).
            val net = json.optString("net", "tcp").ifBlank { "tcp" }.lowercase()
            if (net == "xhttp" || net == "httpupgrade") return null
            ParsedServer.Vmess(
                address = json.optString("add"),
                port = json.optInt("port", 443),
                uuid = json.optString("id"),
                alterId = json.optInt("aid", 0),
                network = net,
                host = json.optString("host"),
                path = json.optString("path"),
                tls = json.optString("tls", "none").ifBlank { "none" }
            )
        } catch (e: Exception) {
            AppLog.e("LinkParser", "bad vmess link")
            null
        }
    }

    private fun parseSs(rest: String): ParsedServer.Shadowsocks? {
        return try {
            val noFragment = rest.substringBefore("#")
            val (userinfo, hostport) = if ("@" in noFragment) {
                val idx = noFragment.lastIndexOf("@")
                noFragment.substring(0, idx) to noFragment.substring(idx + 1)
            } else {
                // Whole thing is base64("method:password@host:port").
                val decoded = decodeBase64Text(noFragment) ?: return null
                val at = decoded.lastIndexOf("@")
                if (at < 0) return null
                decoded.substring(0, at) to decoded.substring(at + 1)
            }
            // userinfo may itself be base64("method:password").
            val clearUserinfo = decodeBase64Text(userinfo) ?: userinfo
            val colon = clearUserinfo.indexOf(":")
            if (colon < 0) return null
            val method = clearUserinfo.substring(0, colon)
            val password = clearUserinfo.substring(colon + 1)
            val host = hostport.substringBefore(":")
            // Some links carry a query string after the port
            // (e.g. "?plugin=..." on JP/SG servers). Strip it (and any
            // path) before parsing the port, otherwise toIntOrNull
            // fails and the whole server becomes unconnectable.
            // (FIXED in v1.0.9 — was the JP/SG SS connect bug.)
            val port = hostport.substringAfter(":", "0")
                .substringBefore("/").substringBefore("?").substringBefore("#")
                .toIntOrNull() ?: return null
            if (host.isBlank() || port == 0) return null
            ParsedServer.Shadowsocks(host, port, method, password)
        } catch (e: Exception) {
            AppLog.e("LinkParser", "bad ss link")
            null
        }
    }

    private fun parseTrojan(rest: String): ParsedServer.Trojan? {
        return try {
            val uri = URI("trojan://" + rest)
            val password = uri.userInfo ?: return null
            val host = uri.host ?: return null
            val port = if (uri.port > 0) uri.port else 443
            val query = uri.rawQuery ?: ""
            val params = query.split("&").mapNotNull {
                val kv = it.split("=", limit = 2)
                if (kv.size == 2) URLDecoder.decode(kv[0], "UTF-8") to URLDecoder.decode(kv[1], "UTF-8") else null
            }.toMap()
            val sni = params["sni"]?.takeIf { it.isNotBlank() } ?: host
            ParsedServer.Trojan(host, port, password, sni)
        } catch (e: Exception) {
            AppLog.e("LinkParser", "bad trojan link")
            null
        }
    }

    private fun parseVless(rest: String): ParsedServer.Vless? {
        return try {
            val uri = URI("vless://" + rest)
            val uuid = uri.userInfo ?: return null
            val host = uri.host ?: return null
            val port = if (uri.port > 0) uri.port else 443
            val query = uri.rawQuery ?: ""
            val params = query.split("&").mapNotNull {
                val kv = it.split("=", limit = 2)
                if (kv.size == 2) URLDecoder.decode(kv[0], "UTF-8") to URLDecoder.decode(kv[1], "UTF-8") else null
            }.toMap()
            // Reality needs a public key + short id and a different
            // handshake — not supported; refuse the link so the user
            // gets a clear "not supported" error instead of a broken
            // tunnel.
            val security = params["security"]?.lowercase().orEmpty()
            if (security == "reality") return null
            // "xhttp" (the name panels use) is v2ray-core's
            // "httpupgrade" transport — but the v4 JSON loader cannot
            // express it (no httpupgradeSettings field, no
            // "httpupgrade" case in TransportProtocol.Build()), so
            // refuse the link instead of mapping it to ws (which
            // would be the wrong wire protocol).
            val type = params["type"]?.lowercase().orEmpty()
            if (type == "xhttp" || type == "httpupgrade") return null
            val network = when (type) {
                "ws" -> "ws"
                "grpc" -> "grpc"
                else -> "tcp"
            }
            ParsedServer.Vless(
                address = host,
                port = port,
                uuid = uuid,
                network = network,
                security = if (security == "none") "none" else "tls",
                sni = params["sni"]?.takeIf { it.isNotBlank() } ?: host,
                fingerprint = params["fp"] ?: "",
                alpn = params["alpn"]?.split(",")?.map { it.trim() }?.filter { it.isNotEmpty() } ?: emptyList(),
                host = params["host"] ?: "",
                path = params["path"] ?: "",
                serviceName = params["serviceName"] ?: "",
                authority = params["authority"] ?: "",
                flow = params["flow"] ?: ""
            )
        } catch (e: Exception) {
            AppLog.e("LinkParser", "bad vless link")
            null
        }
    }
}

// ---- Geo data files (v1.4.9 crash fix) ---------------------------
// The V2Ray config's geoip:private / geosite:private routing rules
// make core.New load geoip.dat + geosite.dat on EVERY Connect. The
// files ship in the APK's assets/ but the core reads them from the
// files dir (initCoreEnv envPath). Before v1.4.9 the app never copied
// them there, so a fresh install / clear-data left filesDir empty and
// the core's APK-asset fallback died with "asset: no current JVM"
// (no JVM was ever registered) — the app exited(1) 158 ms after the
// Connect tap, every time (bugreport 2026-12-09, proven).
// This copies both files from assets/ into filesDir (via a temp file
// + rename, so a crash mid-copy can never leave a partial .dat).
// A file already on disk with a non-zero size is trusted and left
// alone — the copy only runs for missing / empty files, so it costs
// nothing on normal launches. Called from AioHubApp.onCreate AND
// from ensureEnv (below), so no core path can run before the files
// exist.
object GeoAssets {
    private val FILES = listOf("geoip.dat", "geosite.dat")

    /** True when both files are present in filesDir afterwards. */
    fun ensure(context: Context): Boolean {
        var ok = true
        for (name in FILES) {
            val dest = File(context.filesDir, name)
            try {
                if (dest.exists() && dest.length() > 0L) continue
                val tmp = File(context.filesDir, "$name.tmp")
                context.assets.open(name).use { input ->
                    tmp.outputStream().use { output -> input.copyTo(output) }
                }
                if (tmp.length() <= 0L || !tmp.renameTo(dest)) {
                    try { tmp.delete() } catch (_: Exception) { }
                    AppLog.e("GeoAssets", "copy $name failed (empty/rename)")
                    ok = false
                } else {
                    AppLog.d("GeoAssets", "copied $name (${dest.length()} bytes)")
                }
            } catch (t: Throwable) {
                AppLog.e("GeoAssets", "copy $name failed", t)
                ok = false
            }
        }
        return ok
    }
}

// ---- V2Ray config builder -------------------------------------------

object V2RayConfigBuilder {
    const val SOCKS_PORT = 10808

    /** Build the V2Ray (v4 JSON) config for one parsed server. */
    fun build(server: ParsedServer, dnsServers: List<String>): String {
        val outbound = when (server) {
            is ParsedServer.Vmess -> vmessOutbound(server)
            is ParsedServer.Shadowsocks -> ssOutbound(server)
            is ParsedServer.Trojan -> trojanOutbound(server)
            is ParsedServer.Vless -> vlessOutbound(server)
            is ParsedServer.Hysteria2 -> hysteria2Outbound(server)
            is ParsedServer.Socks -> socksOutbound(server)
            is ParsedServer.Http -> httpOutbound(server)
        }
        val config = JSONObject().apply {
            put("log", JSONObject().put("loglevel", "warning"))
            put("inbounds", JSONArray().apply {
                put(JSONObject().apply {
                    put("port", SOCKS_PORT)
                    put("protocol", "socks")
                    put("settings", JSONObject().put("auth", "noauth").put("udp", true))
                    put("tag", "socks-in")
                })
            })
            put("outbounds", JSONArray().apply {
                put(outbound)
                put(JSONObject().put("protocol", "freedom").put("tag", "direct"))
                put(JSONObject().put("protocol", "blackhole").put("tag", "block"))
            })
            put("routing", JSONObject().apply {
                put("rules", JSONArray().apply {
                    put(JSONObject().apply {
                        put("type", "field")
                        put("ip", JSONArray().put("geoip:private"))
                        put("outboundTag", "direct")
                    })
                    put(JSONObject().apply {
                        put("type", "field")
                        put("domain", JSONArray().put("geosite:private"))
                        put("outboundTag", "direct")
                    })
                    put(JSONObject().apply {
                        put("type", "field")
                        put("port", "0-65535")
                        put("outboundTag", "proxy")
                    })
                })
            })
            put("dns", JSONObject().apply {
                put("servers", JSONArray().apply {
                    (dnsServers.ifEmpty { listOf("8.8.8.8", "1.1.1.1") }).forEach { put(it) }
                })
            })
        }
        return config.toString()
    }

    /** v4 mux block — multiplexes many streams over one connection
     * (v1.3.6 sing-box lesson: without it, heavy pages with dozens
     * of connections stalled on repeated handshakes). */
    private fun muxBlock(): JSONObject = JSONObject().apply {
        put("enabled", true)
        put("concurrency", 8)
    }

    private fun tlsSettings(serverName: String, alpn: List<String> = emptyList(), allowInsecure: Boolean = false, pinSHA256: String = ""): JSONObject =
        JSONObject().apply {
            put("serverName", serverName)
            put("allowInsecure", allowInsecure)
            if (alpn.isNotEmpty()) {
                put("alpn", JSONArray().apply { alpn.forEach { put(it) } })
            }
            // Pinned peer certificate chain (Hysteria2 pinSHA256):
            // the v4 TLS config DOES carry this field.
            if (pinSHA256.isNotBlank()) {
                put("pinnedPeerCertificateChainSha256", JSONArray().put(pinSHA256))
            }
            // NOTE: no uTLS fingerprint field exists in the v4 TLS
            // config — a VLESS ?fp= value is dropped, not emitted.
        }

    private fun streamSettings(
        network: String,
        security: String,
        tls: JSONObject?,
        wsHost: String = "", wsPath: String = "",
        grpcServiceName: String = "",
        hy2: JSONObject? = null
    ): JSONObject = JSONObject().apply {
        put("network", network)
        put("security", security)
        if (tls != null) put("tlsSettings", tls)
        if (network == "ws") {
            put("wsSettings", JSONObject().apply {
                put("path", wsPath.ifBlank { "/" })
                put("headers", JSONObject().put("Host", wsHost))
            })
        }
        if (network == "grpc") {
            put("grpcSettings", JSONObject().apply {
                put("serviceName", grpcServiceName)
            })
        }
        if (hy2 != null) put("hy2Settings", hy2)
    }

    private fun vmessOutbound(s: ParsedServer.Vmess): JSONObject {
        val network = if (s.network in listOf("tcp", "ws", "grpc")) s.network else "tcp"
        val tls = s.tls.equals("tls", ignoreCase = true)
        return JSONObject().apply {
            put("protocol", "vmess")
            put("settings", JSONObject().put("vnext", JSONArray().put(JSONObject().apply {
                put("address", s.address)
                put("port", s.port)
                put("users", JSONArray().put(JSONObject().apply {
                    put("id", s.uuid)
                    put("alterId", s.alterId)
                    put("security", "auto")
                }))
            })))
            put("streamSettings", streamSettings(
                network = network,
                security = if (tls) "tls" else "none",
                tls = if (tls) tlsSettings(s.host.ifBlank { s.address }) else null,
                wsHost = s.host.ifBlank { s.address },
                wsPath = s.path
            ))
            put("mux", muxBlock())
            put("tag", "proxy")
        }
    }

    private fun ssOutbound(s: ParsedServer.Shadowsocks): JSONObject {
        return JSONObject().apply {
            put("protocol", "shadowsocks")
            put("settings", JSONObject().put("servers", JSONArray().put(JSONObject().apply {
                put("address", s.address)
                put("port", s.port)
                put("method", s.method)
                put("password", s.password)
            })))
            put("streamSettings", JSONObject().put("network", "tcp"))
            put("mux", muxBlock())
            put("tag", "proxy")
        }
    }

    private fun trojanOutbound(s: ParsedServer.Trojan): JSONObject {
        return JSONObject().apply {
            put("protocol", "trojan")
            put("settings", JSONObject().put("servers", JSONArray().put(JSONObject().apply {
                put("address", s.address)
                put("port", s.port)
                put("password", s.password)
            })))
            put("streamSettings", streamSettings(
                network = "tcp",
                security = "tls",
                tls = tlsSettings(s.sni)
            ))
            put("mux", muxBlock())
            put("tag", "proxy")
        }
    }

    private fun vlessOutbound(s: ParsedServer.Vless): JSONObject {
        val tls = s.security.equals("tls", ignoreCase = true)
        val user = JSONObject().apply {
            put("id", s.uuid)
            // The v4 VLESS account REQUIRES encryption "none".
            put("encryption", "none")
            if (s.flow.isNotBlank()) put("flow", s.flow)
        }
        // (v1.4.5) xtls-rprx-vision does NOT support mux — the core
        // rejects a vision outbound carrying a mux block, so the
        // connect fails with "core_start". Omit mux for vision.
        val useMux = !s.flow.equals("xtls-rprx-vision", ignoreCase = true)
        return JSONObject().apply {
            put("protocol", "vless")
            put("settings", JSONObject().put("vnext", JSONArray().put(JSONObject().apply {
                put("address", s.address)
                put("port", s.port)
                put("users", JSONArray().put(user))
            })))
            put("streamSettings", streamSettings(
                network = s.network,
                security = if (tls) "tls" else "none",
                tls = if (tls) tlsSettings(s.sni.ifBlank { s.address }, s.alpn) else null,
                wsHost = s.host.ifBlank { s.address },
                wsPath = s.path,
                grpcServiceName = s.serviceName
            ))
            if (useMux) put("mux", muxBlock())
            put("tag", "proxy")
        }
    }

    private fun hysteria2Outbound(s: ParsedServer.Hysteria2): JSONObject {
        // The v4 Hysteria2 settings carry ONLY the server list — the
        // password lives in the hy2 transport settings (see header).
        // TLS is REQUIRED by the Hysteria2 spec.
        val hy2 = JSONObject().apply {
            put("password", s.password)
            if (s.upMbps > 0 || s.downMbps > 0) {
                put("congestion", JSONObject().apply {
                    put("type", "bbr")
                    put("up_mbps", s.upMbps)
                    put("down_mbps", s.downMbps)
                })
            }
            put("use_udp_extension", true)
        }
        return JSONObject().apply {
            put("protocol", "hysteria2")
            put("settings", JSONObject().put("servers", JSONArray().put(JSONObject().apply {
                put("address", s.address)
                put("port", s.port)
            })))
            put("streamSettings", streamSettings(
                network = "hysteria2",
                security = "tls",
                tls = tlsSettings(
                    serverName = s.sni.ifBlank { s.address },
                    alpn = s.alpn.ifEmpty { listOf("h3") },
                    allowInsecure = s.insecure,
                    pinSHA256 = s.pinSHA256
                ),
                hy2 = hy2
            ))
            put("tag", "proxy")
        }
    }

    private fun socksOutbound(s: ParsedServer.Socks): JSONObject {
        val server = JSONObject().apply {
            put("address", s.address)
            put("port", s.port)
            if (s.username.isNotBlank()) {
                put("users", JSONArray().put(JSONObject().apply {
                    put("user", s.username)
                    put("pass", s.password)
                }))
            }
        }
        return JSONObject().apply {
            put("protocol", "socks")
            put("settings", JSONObject().apply {
                put("servers", JSONArray().put(server))
                put("version", "5")
            })
            put("streamSettings", JSONObject().put("network", "tcp"))
            put("tag", "proxy")
        }
    }

    private fun httpOutbound(s: ParsedServer.Http): JSONObject {
        val server = JSONObject().apply {
            put("address", s.address)
            put("port", s.port)
            if (s.username.isNotBlank()) {
                put("users", JSONArray().put(JSONObject().apply {
                    put("user", s.username)
                    put("pass", s.password)
                }))
            }
        }
        return JSONObject().apply {
            put("protocol", "http")
            put("settings", JSONObject().put("servers", JSONArray().put(server)))
            put("streamSettings", JSONObject().put("network", "tcp"))
            put("tag", "proxy")
        }
    }
}

// ---- Core bridge ----------------------------------------------------

interface VpnCore {
    /** Start the core with a V2Ray JSON config. Returns false on failure. */
    fun start(configJson: String): Boolean
    fun stop()
    val isRunning: Boolean
    fun uplinkBytes(): Long
    fun downlinkBytes(): Long
}

/** Core status callback — the core calls these on start/stop and
 * for status lines. This app logs the status lines and does
 * nothing else; the core needs no protect() here (the app package
 * is excluded from the VPN in AioVpnService). */
private class V2RayCallbackHandler : CoreCallbackHandler {
    override fun startup(): Long {
        AppLog.d("VpnCore", "core startup callback")
        return 0L
    }

    override fun shutdown(): Long {
        AppLog.d("VpnCore", "core shutdown callback")
        return 0L
    }

    override fun onEmitStatus(code: Long, message: String): Long {
        AppLog.d("VpnCore", "core status [$code]: $message")
        return 0L
    }
}

/**
 * libv2ray bridge on the CoreController API (v5.56.0).
 * startLoop throws on a bad config, so a broken config fails here
 * instead of starting a broken tunnel.
 */
class LibV2RayCore(context: Context) : VpnCore {

    private var controller: CoreController? = null

    init {
        ensureEnv(context.applicationContext)
    }

    override fun start(configJson: String): Boolean {
        return try {
            val c = Libv2ray.newCoreController(V2RayCallbackHandler())
            c.startLoop(configJson)
            controller = c
            AppLog.d("VpnCore", "core started")
            true
        } catch (t: Throwable) {
            // (v1.4.5) catch Throwable, not just Exception: a
            // native-bridge failure surfaces as an Error (LinkageError,
            // UnsatisfiedLinkError, ...) and must fail here instead
            // of escaping to the service coroutine.
            AppLog.e("VpnCore", "core start failed", t)
            try { controller?.stopLoop() } catch (_: Throwable) { }
            controller = null
            false
        }
    }

    override fun stop() {
        try {
            controller?.stopLoop()
        } catch (t: Throwable) {
            AppLog.e("VpnCore", "core stop failed", t)
        } finally {
            controller = null
        }
    }

    override val isRunning: Boolean
        get() = try { controller?.isRunning == true } catch (_: Throwable) { false }

    override fun uplinkBytes(): Long =
        try { controller?.queryStats("proxy", "uplink") ?: 0L } catch (_: Throwable) { 0L }

    override fun downlinkBytes(): Long =
        try { controller?.queryStats("proxy", "downlink") ?: 0L } catch (_: Throwable) { 0L }

    companion object {
        private val envDone = AtomicBoolean(false)

        /**
         * initCoreEnv is process-global (asset/cert paths + the
         * Android-asset fallback file reader) — run it once.
         * envPath is the app's files dir; the second arg is the
         * XUDP base key, unused here (empty).
         */
        fun ensureEnv(context: Context) {
            if (envDone.getAndSet(true)) return
            // (v1.4.9) Geo .dat files MUST be on disk before
            // initCoreEnv: the core reads them from filesDir on every
            // Connect, and a missing file used to kill the process
            // (Go "asset: no current JVM"). Copy first (no-op when
            // already present), then init the env.
            GeoAssets.ensure(context)
            try {
                Libv2ray.initCoreEnv(context.filesDir.absolutePath, "")
                AppLog.d("VpnCore", "libv2ray version: ${Libv2ray.checkVersionX()}")
            } catch (t: Throwable) {
                // Let the next start() attempt surface the failure;
                // allow a retry by clearing the flag.
                envDone.set(false)
                AppLog.e("VpnCore", "initCoreEnv failed", t)
            }
        }
    }
}
