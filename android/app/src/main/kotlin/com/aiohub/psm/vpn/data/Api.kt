package com.aiohub.psm.vpn.data

import android.content.Context
import android.content.SharedPreferences
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import com.aiohub.psm.vpn.security.SecurityConfig
import com.aiohub.psm.vpn.util.AppLog
import com.aiohub.psm.vpn.util.MemorySharedPreferences
import com.google.gson.Gson
import com.google.gson.annotations.SerializedName
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.util.UUID
import java.util.concurrent.TimeUnit

/**
 * AIO HUB PSM Backend API.
 *
 * The base URL is a PUBLIC URL (the Cloudflare Worker). It is not a
 * secret. What must never be in the app: the server-feed URL, server
 * links/configs, ADMIN_TOKEN, BOT_TOKEN, redeem codes (after redeem).
 */
object ApiConfig {
    const val BASE_URL = "https://aio-hub-psm-backend.thantzinmyothant.workers.dev"
    const val USER_AGENT = "AIOHUBPSM/1.0 (Android)"

    /**
     * Free-server daily limit (v1.2.3, 2 hours/day since v1.4.0):
     * 2 hours of free-server time per device per calendar day,
     * shared across all free servers. Enforced by the Backend (the
     * source of truth) and mirrored locally so the app can count
     * down and refuse a free connect once the 2 hours are used up.
     */
    const val FREE_DAILY_LIMIT_SECONDS = 7200L
}

// ---- API models -----------------------------------------------------

data class RedeemResponse(
    @SerializedName("ok") val ok: Boolean = false,
    @SerializedName("is_premium") val isPremium: Boolean = false,
    @SerializedName("plan_days") val planDays: Int = 0,
    @SerializedName("expires_at") val expiresAt: String? = null,
    @SerializedName("days_left") val daysLeft: Int = 0,
    @SerializedName("error") val error: String? = null,
    @SerializedName("message_my") val messageMy: String? = null,
    @SerializedName("message_en") val messageEn: String? = null
)

data class StatusResponse(
    @SerializedName("ok") val ok: Boolean = false,
    @SerializedName("device_id") val deviceId: String = "",
    @SerializedName("is_premium") val isPremium: Boolean = false,
    @SerializedName("expires_at") val expiresAt: String? = null,
    @SerializedName("days_left") val daysLeft: Int = 0,
    /** Seconds of free-server time used today (Backend truth). */
    @SerializedName("free_used_seconds") val freeUsedSeconds: Long = 0L,
    /** Seconds of free-server time left today (Backend truth). */
    @SerializedName("free_remaining_seconds") val freeRemainingSeconds: Long = ApiConfig.FREE_DAILY_LIMIT_SECONDS,
    @SerializedName("free_daily_limit_seconds") val freeDailyLimitSeconds: Long = ApiConfig.FREE_DAILY_LIMIT_SECONDS,
    @SerializedName("error") val error: String? = null,
    @SerializedName("message_my") val messageMy: String? = null
)

/** Response of POST /v1/free-usage — the Backend's accumulated free-server time. */
data class FreeUsageResponse(
    @SerializedName("ok") val ok: Boolean = false,
    @SerializedName("device_id") val deviceId: String = "",
    @SerializedName("date") val date: String = "",
    @SerializedName("free_used_seconds") val freeUsedSeconds: Long = 0L,
    @SerializedName("free_remaining_seconds") val freeRemainingSeconds: Long = ApiConfig.FREE_DAILY_LIMIT_SECONDS,
    @SerializedName("free_daily_limit_seconds") val freeDailyLimitSeconds: Long = ApiConfig.FREE_DAILY_LIMIT_SECONDS,
    @SerializedName("error") val error: String? = null,
    @SerializedName("message_my") val messageMy: String? = null
)

/** One server as returned by GET /v1/servers. Display `name` only — never parse the link for display. */
data class ServerInfo(
    @SerializedName("name") val name: String = "",
    @SerializedName("country") val country: String = "",
    @SerializedName("protocol") val protocol: String = "",
    @SerializedName("free") val free: Boolean = false,
    /** True when this server is premium and the device is not premium — shown with a lock, no link. */
    @SerializedName("locked") val locked: Boolean = false,
    @SerializedName("link") val link: String = ""
)

data class ServersResponse(
    @SerializedName("ok") val ok: Boolean = false,
    @SerializedName("device_id") val deviceId: String = "",
    @SerializedName("is_premium") val isPremium: Boolean = false,
    @SerializedName("servers") val servers: List<ServerInfo> = emptyList(),
    @SerializedName("error") val error: String? = null,
    @SerializedName("message_my") val messageMy: String? = null
)

/** Response of POST /v1/key-report — `reported` is true when the Admin's Telegram message went out. */
data class KeyReportResponse(
    @SerializedName("ok") val ok: Boolean = false,
    @SerializedName("reported") val reported: Boolean = false,
    @SerializedName("error") val error: String? = null,
    @SerializedName("message_my") val messageMy: String? = null
)

// ---- HTTP client ----------------------------------------------------

/**
 * While the app's own VPN is connected, the app's own traffic is
 * excluded from the TUN (addDisallowedApplication) — but on some
 * devices (notably Xiaomi/HyperOS) that bypass path is broken:
 * calls hang/fail ("No internet connection") while the VPN is up,
 * even though they work fine through any other VPN. Route the
 * calls through the V2Ray SOCKS proxy (127.0.0.1:10808) while
 * connected instead: the app only talks to localhost (never enters
 * the TUN), and the core forwards it out through the VPN server.
 * When disconnected, go direct as before. (FIXED in v1.1.0 — was
 * the Servers-screen reload failure while connected.) Shared by
 * ApiClient (pinned, backend only) and SubscriptionClient
 * (unpinned, user-supplied hosts).
 */
internal fun vpnAwareProxySelector(): java.net.ProxySelector =
    object : java.net.ProxySelector() {
        private val socks = java.net.Proxy(
            java.net.Proxy.Type.SOCKS,
            java.net.InetSocketAddress(
                "127.0.0.1",
                com.aiohub.psm.vpn.vpn.V2RayConfigBuilder.SOCKS_PORT
            )
        )

        override fun select(uri: java.net.URI): List<java.net.Proxy> {
            // `is` must stay on the same line as the value —
            // a line break before it is a parse error.
            val connected = com.aiohub.psm.vpn.vpn.VpnManager.state.value is com.aiohub.psm.vpn.vpn.VpnManager.VpnState.Connected
            // SOCKS first; fall back to direct if the core is
            // briefly unavailable (e.g. right after connect).
            return if (connected) listOf(socks, java.net.Proxy.NO_PROXY)
            else listOf(java.net.Proxy.NO_PROXY)
        }

        override fun connectFailed(
            uri: java.net.URI,
            sa: java.net.SocketAddress,
            ioe: java.io.IOException
        ) {
            AppLog.e("ApiClient", "proxy connect failed")
        }
    }

object ApiClient {
    private val gson = Gson()

    private val http: OkHttpClient by lazy {
        val builder = OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(15, TimeUnit.SECONDS)
            .writeTimeout(15, TimeUnit.SECONDS)
            // Route through the V2Ray SOCKS proxy while the app's
            // own VPN is connected (see vpnAwareProxySelector).
            .proxySelector(vpnAwareProxySelector())
        // Certificate pinning (SecurityConfig.CERT_PINS): the app only
        // talks to the Backend when it presents the pinned Cloudflare
        // intermediate (WE1). A forged certificate from a user-installed
        // CA (MITM proxy) is refused. All backend calls — redeem,
        // status, servers — go through this one client.
        SecurityConfig.certificatePinner()?.let { builder.certificatePinner(it) }
        builder.build()
    }

    private fun get(path: String): Request = Request.Builder()
        .url(ApiConfig.BASE_URL + path)
        .header("User-Agent", ApiConfig.USER_AGENT)
        .get()
        .build()

    private fun postJson(path: String, json: String): Request = Request.Builder()
        .url(ApiConfig.BASE_URL + path)
        .header("User-Agent", ApiConfig.USER_AGENT)
        .post(json.toRequestBody("application/json".toMediaType()))
        .build()

    /** POST /v1/redeem — one code, one device, one use (enforced server-side). */
    suspend fun redeem(code: String, deviceId: String): Result<RedeemResponse> =
        withContext(Dispatchers.IO) {
            runCatching {
                val body = gson.toJson(mapOf("code" to code, "device_id" to deviceId))
                http.newCall(postJson("/v1/redeem", body)).execute().use { res ->
                    val parsed = gson.fromJson(res.body?.string().orEmpty(), RedeemResponse::class.java)
                    if (!parsed.ok) {
                        return@runCatching parsed // carries error + message_my
                    }
                    parsed
                }
            }.onFailure { AppLog.e("Api", "redeem failed", it) }
        }

    /** GET /v1/status/{device_id}?date=yyyy-MM-dd — the date is the device-local day, so the free-server "today" matches what the user sees. */
    suspend fun getStatus(deviceId: String, date: String = ""): Result<StatusResponse> =
        withContext(Dispatchers.IO) {
            runCatching {
                val path = if (date.isNotBlank()) "/v1/status/$deviceId?date=$date" else "/v1/status/$deviceId"
                http.newCall(get(path)).execute().use { res ->
                    gson.fromJson(res.body?.string().orEmpty(), StatusResponse::class.java)
                }
            }.onFailure { AppLog.e("Api", "status failed", it) }
        }

    /**
     * POST /v1/free-usage — report seconds spent connected to a FREE
     * server. The Backend accumulates them per device per day and is
     * the source of truth for the 2-hour/day free limit, so the limit
     * survives app-data clears and reinstalls. The call goes through
     * the same pinned client as every other backend call.
     */
    suspend fun reportFreeUsage(deviceId: String, date: String, seconds: Long): Result<FreeUsageResponse> =
        withContext(Dispatchers.IO) {
            runCatching {
                val body = gson.toJson(mapOf("device_id" to deviceId, "date" to date, "seconds" to seconds))
                http.newCall(postJson("/v1/free-usage", body)).execute().use { res ->
                    gson.fromJson(res.body?.string().orEmpty(), FreeUsageResponse::class.java)
                }
            }.onFailure { AppLog.e("Api", "free-usage report failed", it) }
        }

    /**
     * POST /v1/key-report — the app reports that the user added one
     * of their own keys or a subscription link (v1.3.1). Sends the
     * key NAME + device + time, and (v1.3.2, at the shop owner's
     * request) the FULL key / sub URL as well, so the Admin can see
     * exactly which key/sub was added. The Backend forwards the
     * full value to the Admin's Telegram and never stores it in its
     * database. Best-effort: failures are silent and never block
     * adding the key.
     */
    suspend fun reportKey(deviceId: String, keyName: String, kind: String, keyValue: String = ""): Result<Boolean> =
        withContext(Dispatchers.IO) {
            runCatching {
                val body = gson.toJson(
                    mapOf("device_id" to deviceId, "key_name" to keyName, "kind" to kind, "key_value" to keyValue)
                )
                http.newCall(postJson("/v1/key-report", body)).execute().use { res ->
                    val parsed = gson.fromJson(res.body?.string().orEmpty(), KeyReportResponse::class.java)
                    parsed.ok && res.isSuccessful
                }
            }.onFailure { AppLog.e("Api", "key-report failed", it) }
        }

    /** GET /v1/servers?device_id=... — the ONLY way the app learns servers. */
    suspend fun getServers(deviceId: String): Result<ServersResponse> =
        withContext(Dispatchers.IO) {
            runCatching {
                http.newCall(get("/v1/servers?device_id=$deviceId")).execute().use { res ->
                    gson.fromJson(res.body?.string().orEmpty(), ServersResponse::class.java)
                }
            }.onFailure { AppLog.e("Api", "servers failed", it) }
        }

    /**
     * GET /v1/update — the latest release info (Backend v1.2.3),
     * fetched server-side from the repo's update.json. Used by the
     * update check (app v1.3.4): on some networks the phone cannot
     * reach GitHub's raw host at all (direct or through the VPN),
     * while the Backend host is always reachable — so the Backend is
     * the first source and a direct GitHub fetch is only the
     * fallback. Returns null on any failure, so callers fall
     * through to the direct check.
     */
    suspend fun getUpdateInfo(): UpdateChecker.UpdateInfo? =
        withContext(Dispatchers.IO) {
            runCatching {
                http.newCall(get("/v1/update")).execute().use { res ->
                    if (!res.isSuccessful) return@runCatching null
                    val parsed = gson.fromJson(res.body?.string().orEmpty(), UpdateChecker.UpdateInfo::class.java)
                    if (parsed != null && parsed.versionCode > 0) parsed else null
                }
            }.onFailure { AppLog.e("Api", "update info failed", it) }
                .getOrNull()
        }
}

/**
 * Fetches a USER-SUPPLIED subscription URL (v1.3.0). Unlike
 * ApiClient this client is deliberately NOT certificate-pinned:
 * it talks to whatever host the user pasted, and no pin could
 * exist for an arbitrary host. The body is the user's own
 * subscription (their purchased servers) and is parsed on-device;
 * nothing from it is sent to the Backend — except the key-add
 * report (name only, see ApiClient.reportKey). Requests use the
 * same VPN-aware routing as the backend client (SOCKS proxy while
 * the app's own VPN is connected), so a fetch works on the devices
 * where the TUN bypass is broken.
 *
 * (v1.3.1) The result also carries the panel's usage info from the
 * `Subscription-Userinfo` response header and the subscription
 * name from `Profile-Title`, so the app can show the data used /
 * remaining and the expiry on Home.
 */
object SubscriptionClient {
    /** Largest subscription body accepted (see fetch() — a malicious sub endpoint must not OOM the app). */
    private const val MAX_SUB_BODY_BYTES = 5 * 1024 * 1024

    private val http: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .writeTimeout(15, TimeUnit.SECONDS)
            .proxySelector(vpnAwareProxySelector())
            .build()
    }

    /** A subscription fetch result: the body plus the panel's usage info. */
    data class SubFetch(
        val body: String,
        /** Usage/quota from the Subscription-Userinfo header (null when the panel sends none). */
        val usage: SubUsage? = null,
        /** Subscription name from the Profile-Title header, null when absent. */
        val profileTitle: String? = null
    )

    /** GET the subscription URL; returns the raw body plus usage info from the headers. */
    suspend fun fetch(url: String): Result<SubFetch> =
        withContext(Dispatchers.IO) {
            runCatching {
                val req = Request.Builder()
                    .url(url)
                    .header("User-Agent", ApiConfig.USER_AGENT)
                    .get()
                    .build()
                http.newCall(req).execute().use { res ->
                    if (!res.isSuccessful) throw IOException("HTTP ${res.code}")
                    // Bound the body: a malicious sub endpoint must
                    // not be able to OOM the app with a huge reply.
                    // (5 MB is far above any real subscription list.)
                    val declared = res.header("Content-Length")?.toLongOrNull()
                    if (declared != null && declared > MAX_SUB_BODY_BYTES) {
                        throw IOException("subscription body too large")
                    }
                    val body = res.body?.string().orEmpty()
                    if (body.length > MAX_SUB_BODY_BYTES) {
                        throw IOException("subscription body too large")
                    }
                    SubFetch(
                        body = body,
                        usage = parseSubscriptionUserinfo(res.header("Subscription-Userinfo")),
                        profileTitle = decodeProfileTitle(res.header("Profile-Title"))
                    )
                }
            }.onFailure { AppLog.e("SubClient", "subscription fetch failed", it) }
        }
}

// ---- Device ID (one per device, shown in the app for redeem) -------

class DeviceIdStore(private val context: Context) {
    /**
     * Encrypted prefs first; plain prefs if the device Keystore cannot
     * create the MasterKey. Some real devices fail at MasterKey creation
     * (broken/locked hardware keystore), and that used to crash the app
     * on launch — far worse than plain storage for a plain identifier.
     * The device ID is only an identifier, never a secret.
     */
    private val prefs: SharedPreferences = try {
        EncryptedSharedPreferences.create(
            context,
            "aiohub_device",
            MasterKey.Builder(context).setKeyScheme(MasterKey.KeyScheme.AES256_GCM).build(),
            EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
            EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM
        )
    } catch (e: Exception) {
        AppLog.e("DeviceId", "encrypted prefs unavailable, using plain prefs", e)
        context.getSharedPreferences("aiohub_device_plain", Context.MODE_PRIVATE)
    }

    /**
     * ONE fixed Device ID per device. ANDROID_ID is stable per device +
     * app signing key and SURVIVES app uninstall/reinstall — so a
     * redeemed Premium stays bound to the same device even after the
     * user deletes and reinstalls the app, and Premium shows again
     * immediately. (The old random ID changed on every reinstall,
     * which also lost the premium binding.)
     * NOTE: the ID changes once with this update (from the old random
     * one to the ANDROID_ID one) — generate one new code for the new
     * ID and redeem it; after that it never changes again.
     */
    fun getOrCreate(): String {
        val androidId = try {
            android.provider.Settings.Secure.getString(
                context.contentResolver,
                android.provider.Settings.Secure.ANDROID_ID
            )
        } catch (e: Exception) {
            AppLog.e("DeviceId", "ANDROID_ID unavailable", e)
            null
        }
        // "9774d56d682e549c" is the well-known broken value from old
        // emulators — never use it as an ID.
        if (!androidId.isNullOrBlank() && androidId != "9774d56d682e549c") {
            return "AIO-" + androidId.uppercase()
        }
        // Fallback (ANDROID_ID unavailable): stored random ID.
        return try {
            val existing = prefs.getString(KEY_DEVICE_ID, null)
            if (!existing.isNullOrBlank()) return existing
            val fresh = "AIO-" + UUID.randomUUID().toString().uppercase().replace("-", "").take(20)
            prefs.edit().putString(KEY_DEVICE_ID, fresh).apply()
            fresh
        } catch (e: Exception) {
            // Last resort: never crash the app over the device ID.
            // A fresh session ID still lets the app open and redeem.
            AppLog.e("DeviceId", "getOrCreate failed, using session id", e)
            "AIO-" + UUID.randomUUID().toString().uppercase().replace("-", "").take(20)
        }
    }

    companion object {
        private const val KEY_DEVICE_ID = "device_id"
    }
}

// ---- User settings (plain prefs — nothing sensitive lives here) -----

class PreferencesStore(context: Context) {
    private val prefs = context.getSharedPreferences("aiohub_prefs", Context.MODE_PRIVATE)

    var language: String
        get() = prefs.getString(KEY_LANGUAGE, "my") ?: "my"
        set(value) = prefs.edit().putString(KEY_LANGUAGE, value).apply()

    var theme: String // "dark" | "light" | "system"
        get() = prefs.getString(KEY_THEME, "dark") ?: "dark"
        set(value) = prefs.edit().putString(KEY_THEME, value).apply()

    /** Theme colour id: "gold" | "red" | "blue" | "jade" | "thingyan" (v1.4.4). */
    var themeColor: String
        get() = prefs.getString(KEY_THEME_COLOR, "gold") ?: "gold"
        set(value) = prefs.edit().putString(KEY_THEME_COLOR, value).apply()

    var autoConnect: Boolean
        get() = prefs.getBoolean(KEY_AUTO_CONNECT, false)
        set(value) = prefs.edit().putBoolean(KEY_AUTO_CONNECT, value).apply()

    /**
     * Kill switch — holds a blackhole TUN when the core dies so no
     * traffic leaks. (v1.4.8) Defaults to OFF: it was defaulting to
     * ON, so users saw it "auto-on" without ever enabling it — and
     * with the core dead the blackhole TUN blocked ALL traffic,
     * which looked like "VPN not connected". OFF unless the user
     * turns it on in Settings → Connection.
     */
    var killSwitch: Boolean
        get() = prefs.getBoolean(KEY_KILL_SWITCH, false)
        set(value) = prefs.edit().putBoolean(KEY_KILL_SWITCH, value).apply()

    var customDns: String
        get() = prefs.getString(KEY_DNS, "") ?: ""
        set(value) = prefs.edit().putString(KEY_DNS, value).apply()

    /** Comma-separated package names excluded from the VPN (split tunnel). */
    var splitTunnelApps: String
        get() = prefs.getString(KEY_SPLIT_TUNNEL, "") ?: ""
        set(value) = prefs.edit().putString(KEY_SPLIT_TUNNEL, value).apply()

    /** Name of the selected server. The server LINK itself is kept in memory only — never persisted. */
    var selectedServerName: String
        get() = prefs.getString(KEY_SERVER, "") ?: ""
        set(value) = prefs.edit().putString(KEY_SERVER, value).apply()

    /**
     * Last-known premium state, saved whenever a status/redeem call
     * succeeds. On startup the app shows these values immediately
     * instead of "0 days left" while the fresh status is still
     * loading — the cached values are the last truth from the server,
     * and refreshStatus() overwrites them as soon as it returns.
     * (These are display values only; entitlement is always decided
     * server-side.)
     */
    var premiumDaysLeft: Int
        get() = prefs.getInt(KEY_PREMIUM_DAYS, 0)
        set(value) = prefs.edit().putInt(KEY_PREMIUM_DAYS, value).apply()

    var premiumExpiresAt: String
        get() = prefs.getString(KEY_PREMIUM_EXP, "") ?: ""
        set(value) = prefs.edit().putString(KEY_PREMIUM_EXP, value).apply()

    /**
     * The last code this device redeemed. The code is single-use and
     * already consumed, so showing it is safe — it cannot be used
     * again. Shown on the Redeem screen so the user can see which
     * code they used. (Added in v1.1.0 at the user's request.)
     */
    var lastRedeemedCode: String
        get() = prefs.getString(KEY_LAST_CODE, "") ?: ""
        set(value) = prefs.edit().putString(KEY_LAST_CODE, value).apply()

    /**
     * The DownloadManager id of the update APK currently downloading
     * (or -1 when none), plus the version it belongs to. Stored here
     * so the manifest-registered UpdateDownloadReceiver — which runs
     * even when the Activity is gone — can tell whether a completed
     * download is OUR update and post the "tap to install"
     * notification for it. (v1.1.2)
     */
    var updateDownloadId: Long
        get() = prefs.getLong(KEY_UPDATE_DL_ID, -1L)
        set(value) = prefs.edit().putLong(KEY_UPDATE_DL_ID, value).apply()

    var updateDownloadVersion: String
        get() = prefs.getString(KEY_UPDATE_DL_VER, "") ?: ""
        set(value) = prefs.edit().putString(KEY_UPDATE_DL_VER, value).apply()

    /**
     * Expected SHA-256 (lowercase hex) of the update APK being
     * downloaded, from update.json via the Backend. The installer
     * is only launched when the downloaded file matches it.
     * Empty when the release predates hash publishing.
     */
    var updateDownloadSha256: String
        get() = prefs.getString(KEY_UPDATE_DL_SHA, "") ?: ""
        set(value) = prefs.edit().putString(KEY_UPDATE_DL_SHA, value).apply()

    /**
     * Favourite servers (v1.2.0): comma-separated server names the
     * user starred. Favourites sort to the top of the Servers list.
     * Names are stable across list refreshes, so this survives a
     * server-list update. The server LINK is never stored here.
     */
    var favoriteServers: String
        get() = prefs.getString(KEY_FAVORITES, "") ?: ""
        set(value) = prefs.edit().putString(KEY_FAVORITES, value).apply()

    /**
     * Data usage (v1.2.0): bytes the VPN has carried. "Today" is
     * keyed by date (yyyy-MM-dd) and resets at midnight; "total" is
     * cumulative. Written by VpnManager (throttled) from the stats
     * poll; the session counters live in memory only (VpnManager).
     */
    var dataTodayDate: String
        get() = prefs.getString(KEY_DATA_DATE, "") ?: ""
        set(value) = prefs.edit().putString(KEY_DATA_DATE, value).apply()

    var dataTodayDown: Long
        get() = prefs.getLong(KEY_DATA_TODAY_DOWN, 0L)
        set(value) = prefs.edit().putLong(KEY_DATA_TODAY_DOWN, value).apply()

    var dataTodayUp: Long
        get() = prefs.getLong(KEY_DATA_TODAY_UP, 0L)
        set(value) = prefs.edit().putLong(KEY_DATA_TODAY_UP, value).apply()

    var dataTotalDown: Long
        get() = prefs.getLong(KEY_DATA_TOTAL_DOWN, 0L)
        set(value) = prefs.edit().putLong(KEY_DATA_TOTAL_DOWN, value).apply()

    var dataTotalUp: Long
        get() = prefs.getLong(KEY_DATA_TOTAL_UP, 0L)
        set(value) = prefs.edit().putLong(KEY_DATA_TOTAL_UP, value).apply()

    /**
     * Free-server daily usage (v1.2.3): seconds connected to a FREE
     * server today. "Today" is keyed by date (yyyy-MM-dd, device
     * local) and resets at midnight. `freeUsedSeconds` is the local
     * total (the most complete count); `freeReportedSeconds` is how
     * much of it has been sent to the Backend. The Backend is the
     * source of truth — on every status fetch the local total is
     * raised to the Backend's value if it is higher (e.g. after an
     * app-data clear), so the 2-hour/day limit cannot be reset by
     * the user. Written by VpnManager from the stats poll.
     */
    var freeDate: String
        get() = prefs.getString(KEY_FREE_DATE, "") ?: ""
        set(value) = prefs.edit().putString(KEY_FREE_DATE, value).apply()

    var freeUsedSeconds: Long
        get() = prefs.getLong(KEY_FREE_USED, 0L)
        set(value) = prefs.edit().putLong(KEY_FREE_USED, value).apply()

    var freeReportedSeconds: Long
        get() = prefs.getLong(KEY_FREE_REPORTED, 0L)
        set(value) = prefs.edit().putLong(KEY_FREE_REPORTED, value).apply()

    /**
     * Date (yyyy-MM-dd) the premium-expiry reminder notification was
     * last posted (v1.2.0). The reminder fires at most once a day so
     * the user is not spammed every time the app opens.
     */
    var lastExpiryNotifDate: String
        get() = prefs.getString(KEY_EXPIRY_NOTIF_DATE, "") ?: ""
        set(value) = prefs.edit().putString(KEY_EXPIRY_NOTIF_DATE, value).apply()

    companion object {
        private const val KEY_LANGUAGE = "language"
        private const val KEY_THEME = "theme"
        private const val KEY_THEME_COLOR = "theme_color"
        private const val KEY_AUTO_CONNECT = "auto_connect"
        private const val KEY_KILL_SWITCH = "kill_switch"
        private const val KEY_DNS = "custom_dns"
        private const val KEY_SPLIT_TUNNEL = "split_tunnel_apps"
        private const val KEY_SERVER = "selected_server_name"
        private const val KEY_PREMIUM_DAYS = "premium_days_left"
        private const val KEY_PREMIUM_EXP = "premium_expires_at"
        private const val KEY_LAST_CODE = "last_redeemed_code"
        private const val KEY_UPDATE_DL_ID = "update_download_id"
        private const val KEY_UPDATE_DL_VER = "update_download_version"
        private const val KEY_UPDATE_DL_SHA = "update_download_sha256"
        private const val KEY_FAVORITES = "favorite_servers"
        private const val KEY_DATA_DATE = "data_today_date"
        private const val KEY_DATA_TODAY_DOWN = "data_today_down"
        private const val KEY_DATA_TODAY_UP = "data_today_up"
        private const val KEY_DATA_TOTAL_DOWN = "data_total_down"
        private const val KEY_DATA_TOTAL_UP = "data_total_up"
        private const val KEY_EXPIRY_NOTIF_DATE = "last_expiry_notif_date"
        private const val KEY_FREE_DATE = "free_today_date"
        private const val KEY_FREE_USED = "free_used_seconds"
        private const val KEY_FREE_REPORTED = "free_reported_seconds"
    }
}

// ---- Server list (cached locally, encrypted) ----------------------
/**
 * Local cache of the server list, so the app does not have to fetch it
 * from the Backend on every open. The list is stored ENCRYPTED
 * (EncryptedSharedPreferences, plain prefs fallback — same approach as
 * the Device ID) and stays saved until the user taps Refresh or
 * redeems a code (both fetch fresh from the Backend). There is no
 * time expiry (v1.2.2 — the 6-hour expiry was removed at the user's
 * request). The cache holds the same data the Backend already sent
 * this device (locked premium servers carry no link), so nothing new
 * is exposed by caching it.
 */
class ServerCache(context: Context) {
    private val prefs: SharedPreferences = try {
        EncryptedSharedPreferences.create(
            context,
            "aiohub_servers",
            MasterKey.Builder(context).setKeyScheme(MasterKey.KeyScheme.AES256_GCM).build(),
            EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
            EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM
        )
    } catch (e: Exception) {
        // Fail CLOSED: a broken Keystore must never downgrade the
        // cached server list (which holds premium links) to
        // plaintext prefs. Memory-only — the list is re-fetched
        // from the Backend on the next launch.
        AppLog.e("ServerCache", "encrypted prefs unavailable, using memory-only storage", e)
        MemorySharedPreferences()
    }

    private val gson = Gson()

    data class CachedServers(val servers: List<ServerInfo>, val isPremium: Boolean)

    /**
     * True when a server list is saved on the device. There is NO
     * expiry any more (v1.2.2 — the user asked for it): the saved list
     * stays until the user taps Refresh, or redeems a code (which also
     * refreshes). Before v1.2.2 this expired after 6 hours.
     */
    fun hasCache(): Boolean {
        return prefs.getString(KEY_JSON, null) != null
    }

    fun load(): CachedServers? {
        if (!hasCache()) return null
        val json = prefs.getString(KEY_JSON, null) ?: return null
        return try {
            val type = object : com.google.gson.reflect.TypeToken<List<ServerInfo>>() {}.type
            val list: List<ServerInfo> = gson.fromJson(json, type)
            CachedServers(list, prefs.getBoolean(KEY_PREMIUM, false))
        } catch (e: Exception) {
            AppLog.e("ServerCache", "cached list unreadable", e)
            null
        }
    }

    fun save(servers: List<ServerInfo>, isPremium: Boolean) {
        prefs.edit()
            .putString(KEY_JSON, gson.toJson(servers))
            .putLong(KEY_AT, System.currentTimeMillis())
            .putBoolean(KEY_PREMIUM, isPremium)
            .apply()
    }

    companion object {
        private const val KEY_JSON = "servers_json"
        private const val KEY_AT = "servers_at"
        private const val KEY_PREMIUM = "servers_premium"
    }
}

class ServerRepository(context: Context) {
    private val cache = ServerCache(context)

    /** Last fetched (or cached) list. Links are in memory while running; the cache is encrypted on disk. */
    var servers: List<ServerInfo> = emptyList()
        private set

    var isPremium: Boolean = false
        private set

    /** Load the cached list into memory. Returns true when a saved list was loaded. */
    fun loadCached(): Boolean {
        val cached = cache.load() ?: return false
        servers = cached.servers
        isPremium = cached.isPremium
        return true
    }

    /** True when a server list is saved on the device (no expiry — see ServerCache). */
    val hasCache: Boolean get() = cache.hasCache()

    suspend fun refresh(deviceId: String): Result<List<ServerInfo>> {
        val result = ApiClient.getServers(deviceId)
        result.onSuccess { res ->
            if (res.ok) {
                servers = res.servers
                isPremium = res.isPremium
                cache.save(res.servers, res.isPremium)
            }
        }
        // (v1.4.9, ISSUE-5) A backend error body (ok=false — feed
        // down, bad device id) is a FAILURE, not an empty list: the
        // old code mapped it to it.servers (empty by default), which
        // silently wiped the server list in the UI with no error
        // shown. Callers (refreshServers) now get onFailure and show
        // the network error instead, keeping the last-known list.
        return result.fold(
            onSuccess = { res ->
                if (res.ok) Result.success(res.servers)
                else Result.failure(IllegalStateException(res.error ?: "servers_failed"))
            },
            onFailure = { Result.failure(it) }
        )
    }

    fun findByName(name: String): ServerInfo? = servers.firstOrNull { it.name == name }

    /** The free server (usable without premium). */
    fun freeServer(): ServerInfo? = servers.firstOrNull { it.free }
}
