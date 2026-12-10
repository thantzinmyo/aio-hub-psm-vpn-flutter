package com.aiohub.psm.vpn.data

import android.content.Context
import android.content.SharedPreferences
import android.util.Base64
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import com.aiohub.psm.vpn.util.AppLog
import com.aiohub.psm.vpn.util.MemorySharedPreferences
import com.google.gson.Gson
import com.google.gson.annotations.SerializedName
import com.google.gson.reflect.TypeToken
import java.net.URLDecoder
import java.util.UUID

/**
 * Custom servers (v1.3.0) — keys and subscriptions the USER adds
 * themselves (keys they bought from the shop, separate from the
 * redeem-code Premium servers the Backend hands out).
 *
 * NATIVE LINK VAULT (Flutter port, "full Flutter code" standard):
 * the METADATA store moved to Dart (CustomStore in
 * lib/services/custom_store.dart — names, protocols, subscription
 * URLs and quota, in shared_preferences). This file stays native
 * as the ONLY place server links live: CustomServerStore keeps the
 * full objects (including the link) in EncryptedSharedPreferences
 * "aiohub_custom", and the link parsing (linkDisplayName,
 * parseSubscriptionBody, CustomServer.toServerInfo) stays here too.
 * Dart never holds a link; the plugin resolves a name to its link
 * at connect time and passes only metadata (name, protocol label)
 * across.
 *
 * The user pasted these links, so the user already has them — but
 * they are still stored ENCRYPTED (same approach as ServerCache)
 * and the raw link is NEVER shown in the UI (only the server name)
 * and NEVER logged. (One backend call exists since v1.3.1: the
 * key-add report — see the note below.)
 *
 * Custom servers are the user's own purchase, so they are NOT
 * premium-locked and the Free US server's 2-hour/day limit does
 * NOT apply to them — that limit is only for the shop's free server.
 * (That limit is unchanged by this feature, exactly as the user
 * asked: each server uses its own rule.)
 *
 * One exception (v1.3.1): when a key or subscription is ADDED, the
 * app quietly reports it to the Backend (POST /v1/key-report),
 * which forwards it to the Admin's Telegram. (v1.3.2, at the shop
 * owner's request) the report includes the FULL key / sub URL as
 * well as the key name + device + time, so the Admin can see exactly
 * which key/sub was added. The full value is forwarded only — the
 * Backend never stores it in its database. The report is sent by
 * DART now (ApiClient.reportKey) — the plugin no longer does it.
 */

/** One server the user added: a pasted key or one imported from a subscription. */
data class CustomServer(
    @SerializedName("id") val id: String = UUID.randomUUID().toString(),
    @SerializedName("name") val name: String = "",
    @SerializedName("link") val link: String = "",
    /** "manual" (pasted key) or "sub" (imported from a subscription). */
    @SerializedName("source") val source: String = "manual",
    /** Subscription id this came from, or null for a pasted key. */
    @SerializedName("sub_id") val subId: String? = null,
    @SerializedName("added_at") val addedAt: Long = System.currentTimeMillis()
) {
    /**
     * The [ServerInfo] the VPN layer and the Servers screen already
     * know how to use. free=false and locked=false: a custom server
     * is the user's own key, so it is never premium-gated and never
     * counts against the free-server daily limit.
     */
    fun toServerInfo(): ServerInfo {
        val protocol = when {
            link.startsWith("vless://") -> "vless"
            link.startsWith("vmess://") -> "vmess"
            link.startsWith("ss://") -> "ss"
            link.startsWith("trojan://") || link.startsWith("vtrojan://") -> "trojan"
            link.startsWith("hysteria2://") || link.startsWith("hy2://") -> "hysteria2"
            link.startsWith("socks://") || link.startsWith("socks5://") -> "socks"
            link.startsWith("http://") -> "http"
            else -> ""
        }
        return ServerInfo(
            name = name,
            country = "",
            protocol = protocol,
            free = false,
            locked = false,
            link = link
        )
    }
}

/** A subscription the user added — its servers are re-fetched from the URL on Refresh. */
data class Subscription(
    @SerializedName("id") val id: String = UUID.randomUUID().toString(),
    @SerializedName("name") val name: String = "",
    @SerializedName("url") val url: String = "",
    @SerializedName("last_refresh") val lastRefresh: Long = 0L,
    /** Data usage + quota from the panel's Subscription-Userinfo header (v1.3.1). */
    @SerializedName("usage") val usage: SubUsage = SubUsage()
)

/**
 * Data usage + quota for a subscription, from the panel's
 * `Subscription-Userinfo` response header (v1.3.1):
 * `upload=<bytes>; download=<bytes>; total=<bytes>; expire=<unix seconds>`.
 * All values are bytes (upload/download/total) or Unix seconds
 * (expire, 0 = unknown).
 */
data class SubUsage(
    @SerializedName("upload") val upload: Long = 0L,
    @SerializedName("download") val download: Long = 0L,
    @SerializedName("total") val total: Long = 0L,
    @SerializedName("expire") val expire: Long = 0L
) {
    val used: Long get() = upload + download
    val remaining: Long get() = if (total > 0) (total - used).coerceAtLeast(0L) else 0L
    /** True when the panel sent any quota/expiry at all. */
    val hasData: Boolean get() = total > 0 || expire > 0
    /** Fraction used, 0..1, for a progress bar (0 when no quota). */
    val usedFraction: Float get() =
        if (total > 0) (used.toFloat() / total).coerceIn(0f, 1f) else 0f
}

/**
 * Parse `upload=..; download=..; total=..; expire=..` from a
 * Subscription-Userinfo header. Null when the header is absent or
 * carries no quota/expiry — the panel simply does not report it.
 */
fun parseSubscriptionUserinfo(header: String?): SubUsage? {
    if (header.isNullOrBlank()) return null
    var upload = 0L
    var download = 0L
    var total = 0L
    var expire = 0L
    for (part in header.split(";")) {
        val kv = part.trim().split("=", limit = 2)
        if (kv.size != 2) continue
        val v = kv[1].trim().toLongOrNull() ?: continue
        when (kv[0].trim().lowercase()) {
            "upload" -> upload = v
            "download" -> download = v
            "total" -> total = v
            "expire" -> expire = v
        }
    }
    return if (total > 0 || expire > 0 || upload > 0 || download > 0) {
        SubUsage(upload, download, total, expire)
    } else {
        null
    }
}

/**
 * Decode a base64 `Profile-Title` header (the panel's subscription
 * name, sent as `base64:<base64>`). Null when absent or unreadable.
 */
fun decodeProfileTitle(header: String?): String? {
    if (header.isNullOrBlank()) return null
    return try {
        val cleaned = header.trim().removePrefix("base64:")
        String(
            Base64.decode(cleaned, Base64.DEFAULT),
            Charsets.UTF_8
        ).trim().ifBlank { null }
    } catch (_: Exception) {
        null
    }
}

/** Encrypted on-device storage for custom servers and subscriptions. */
class CustomServerStore(context: Context) {
    private val prefs: SharedPreferences = try {
        EncryptedSharedPreferences.create(
            context,
            "aiohub_custom",
            MasterKey.Builder(context).setKeyScheme(MasterKey.KeyScheme.AES256_GCM).build(),
            EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
            EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM
        )
    } catch (e: Exception) {
        // Fail CLOSED: a broken Keystore must never downgrade the
        // user's own keys / subscription URLs to plaintext prefs.
        // Memory-only — the user re-adds them after a restart.
        AppLog.e("CustomServers", "encrypted prefs unavailable, using memory-only storage", e)
        MemorySharedPreferences()
    }

    private val gson = Gson()

    fun loadServers(): List<CustomServer> {
        val json = prefs.getString(KEY_SERVERS, null) ?: return emptyList()
        return try {
            val type = object : TypeToken<List<CustomServer>>() {}.type
            gson.fromJson<List<CustomServer>>(json, type) ?: emptyList()
        } catch (e: Exception) {
            AppLog.e("CustomServers", "saved custom servers unreadable", e)
            emptyList()
        }
    }

    fun saveServers(servers: List<CustomServer>) {
        prefs.edit().putString(KEY_SERVERS, gson.toJson(servers)).apply()
    }

    fun loadSubscriptions(): List<Subscription> {
        val json = prefs.getString(KEY_SUBS, null) ?: return emptyList()
        return try {
            val type = object : TypeToken<List<Subscription>>() {}.type
            gson.fromJson<List<Subscription>>(json, type) ?: emptyList()
        } catch (e: Exception) {
            AppLog.e("CustomServers", "saved subscriptions unreadable", e)
            emptyList()
        }
    }

    fun saveSubscriptions(subs: List<Subscription>) {
        prefs.edit().putString(KEY_SUBS, gson.toJson(subs)).apply()
    }

    companion object {
        private const val KEY_SERVERS = "custom_servers_json"
        private const val KEY_SUBS = "subscriptions_json"
    }
}

/**
 * Display name for a link: the #fragment when the link has one
 * (URL-decoded — panels put the server name there), otherwise a
 * generic "Custom <PROTOCOL>" name.
 */
fun linkDisplayName(link: String, protocolLabel: String): String {
    val rawName = link.substringAfter("#", "").trim()
    if (rawName.isNotBlank()) {
        return try {
            URLDecoder.decode(rawName, "UTF-8").trim().ifBlank { "Custom $protocolLabel" }
        } catch (_: Exception) {
            rawName
        }
    }
    return "Custom $protocolLabel"
}

/**
 * Parse a subscription response body into usable links. A typical
 * subscription returns base64 of one link per line; some return
 * plain text lines. Anything that is not a vmess/vless/ss/trojan/
 * hysteria2/hy2/socks/socks5/http link (config headers, Clash YAML,
 * comments) is skipped. TUIC / WireGuard links are skipped too —
 * the V2Ray core cannot run them. Returns only links — callers
 * still parse each one before using it (which also drops Reality /
 * xhttp / Hysteria2+obfs links the core cannot do).
 */
fun parseSubscriptionBody(body: String): List<String> {
    val text = body.trim()
    if (text.isEmpty()) return emptyList()
    // If the whole body has no link in it, try base64-decoding it
    // (the standard subscription format) and use that instead.
    val decoded = if (!text.contains("://")) {
        try {
            var s = text.replace(" ", "").replace("\n", "")
                .replace('-', '+').replace('_', '/')
            while (s.length % 4 != 0) s += "="
            String(Base64.decode(s, Base64.DEFAULT), Charsets.UTF_8)
        } catch (_: Exception) {
            null
        }
    } else null
    val source = if (decoded != null && decoded.contains("://")) decoded else text
    return source.lines()
        .map { it.trim() }
        .filter {
            it.startsWith("vmess://") || it.startsWith("vless://") ||
                it.startsWith("ss://") || it.startsWith("trojan://") ||
                it.startsWith("vtrojan://") || it.startsWith("hysteria2://") ||
                it.startsWith("hy2://") || it.startsWith("socks://") ||
                it.startsWith("socks5://") || it.startsWith("http://")
        }
}
