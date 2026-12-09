package com.aiohub.psm.vpn.vpn

import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Build
import com.aiohub.psm.vpn.data.PreferencesStore
import com.aiohub.psm.vpn.data.ServerInfo
import com.aiohub.psm.vpn.data.ServerRepository
import com.aiohub.psm.vpn.security.DeviceSecurity
import com.aiohub.psm.vpn.util.AppLog
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import java.util.concurrent.TimeUnit

/**
 * Single owner of VPN state for the UI. The service reports into here;
 * the UI only reads this StateFlow and calls start()/stop().
 *
 * The selected server LINK is held in memory only (in [currentServer])
 * for the lifetime of the connection — it is never written to disk.
 */
object VpnManager {

    sealed class VpnState {
        data object Disconnected : VpnState()
        data class Connecting(val serverName: String) : VpnState()
        data class Connected(val serverName: String, val upBytesPerSec: Long, val downBytesPerSec: Long) : VpnState()
        data object Blocked : VpnState() // kill switch holding traffic
        data class Error(val code: String) : VpnState()
    }

    private val _state = MutableStateFlow<VpnState>(VpnState.Disconnected)
    val state: StateFlow<VpnState> = _state.asStateFlow()

    /** Epoch millis when the current connection started (0 when not connected) — for the Duration timer. */
    private val _connectedSince = MutableStateFlow(0L)
    val connectedSince: StateFlow<Long> = _connectedSince.asStateFlow()

    private val _currentIp = MutableStateFlow("")
    val currentIp: StateFlow<String> = _currentIp.asStateFlow()

    /** Server currently connected (link in memory only). */
    var currentServer: ServerInfo? = null
        private set

    // ---- Data usage (v1.2.0) ----------------------------------------
    /**
     * Bytes the VPN has carried. The session counters are in memory
     * only and reset when a new connection starts; the "today" and
     * "total" counters are persisted (throttled — at most once every
     * 30s, plus a flush on disconnect) so a crash loses at most a few
     * seconds of counting. "Today" is keyed by date and resets at
     * midnight. The service feeds this from its 1-second stats poll.
     */
    private val _sessionDown = MutableStateFlow(0L)
    val sessionDown: StateFlow<Long> = _sessionDown.asStateFlow()
    private val _sessionUp = MutableStateFlow(0L)
    val sessionUp: StateFlow<Long> = _sessionUp.asStateFlow()
    private val _todayDown = MutableStateFlow(0L)
    val todayDown: StateFlow<Long> = _todayDown.asStateFlow()
    private val _todayUp = MutableStateFlow(0L)
    val todayUp: StateFlow<Long> = _todayUp.asStateFlow()

    private var usagePrefs: PreferencesStore? = null
    private var lastUsagePersistAt = 0L
    // Today totals as of the last persist — the total grows by exactly
    // the delta since this baseline, so no byte is ever double-counted.
    private var persistedTodayDown = 0L
    private var persistedTodayUp = 0L

    /** Called once from the Application so usage can be persisted. */
    fun initUsage(context: Context) {
        val prefs = PreferencesStore(context.applicationContext)
        usagePrefs = prefs
        val today = todayString()
        if (prefs.dataTodayDate != today) {
            // New day — reset today's counters.
            prefs.dataTodayDate = today
            prefs.dataTodayDown = 0L
            prefs.dataTodayUp = 0L
        }
        _todayDown.value = prefs.dataTodayDown
        _todayUp.value = prefs.dataTodayUp
        persistedTodayDown = prefs.dataTodayDown
        persistedTodayUp = prefs.dataTodayUp
        // Free-server daily limit (v1.2.3) — same prefs, same start.
        initFreeUsage(context, prefs)
    }

    private fun todayString(): String {
        val cal = java.util.Calendar.getInstance()
        return "%04d-%02d-%02d".format(
            cal.get(java.util.Calendar.YEAR),
            cal.get(java.util.Calendar.MONTH) + 1,
            cal.get(java.util.Calendar.DAY_OF_MONTH)
        )
    }

    /** Add the bytes the stats poll just measured (per second). */
    fun addTraffic(downBytes: Long, upBytes: Long) {
        if (downBytes <= 0L && upBytes <= 0L) return
        _sessionDown.value += downBytes
        _sessionUp.value += upBytes
        // Roll over at midnight.
        val today = todayString()
        val prefs = usagePrefs
        if (prefs != null && prefs.dataTodayDate != today) {
            prefs.dataTodayDate = today
            prefs.dataTodayDown = 0L
            prefs.dataTodayUp = 0L
            _todayDown.value = 0L
            _todayUp.value = 0L
            persistedTodayDown = 0L
            persistedTodayUp = 0L
        }
        _todayDown.value += downBytes
        _todayUp.value += upBytes
        // Persist, throttled to once every 30s (plus a flush on
        // disconnect) — writing prefs every second would be wasteful.
        val now = System.currentTimeMillis()
        if (prefs != null && now - lastUsagePersistAt >= 30_000L) {
            persistUsage(prefs)
            lastUsagePersistAt = now
        }
    }

    private fun persistUsage(prefs: PreferencesStore) {
        // The total grows by exactly the bytes since the last persist.
        prefs.dataTotalDown = prefs.dataTotalDown + (_todayDown.value - persistedTodayDown)
        prefs.dataTotalUp = prefs.dataTotalUp + (_todayUp.value - persistedTodayUp)
        prefs.dataTodayDown = _todayDown.value
        prefs.dataTodayUp = _todayUp.value
        persistedTodayDown = _todayDown.value
        persistedTodayUp = _todayUp.value
    }

    /** Persist the usage counters immediately (called on disconnect). */
    fun flushUsage() {
        usagePrefs?.let { persistUsage(it) }
        lastUsagePersistAt = System.currentTimeMillis()
    }

    // ---- Free-server daily limit (v1.2.3) --------------------------
    /**
     * Seconds connected to a FREE server today (2 hours/day limit,
     * enforced by the Backend). The local counter is the most
     * complete count (it includes seconds not yet reported); the
     * Backend total is merged in on every status fetch, so the
     * limit survives app-data clears and reinstalls. The service
     * feeds this from its 1-second stats poll while connected to a
     * free server; `addFreeSecond()` returns true the moment the
     * daily hour is used up, and the service stops the tunnel.
     */
    private val _freeUsedSeconds = MutableStateFlow(0L)
    val freeUsedSeconds: StateFlow<Long> = _freeUsedSeconds.asStateFlow()

    /** Set when the daily free hour runs out — the UI shows the Redeem prompt for this. */
    private val _freeLimitReached = MutableStateFlow(false)
    val freeLimitReached: StateFlow<Boolean> = _freeLimitReached.asStateFlow()

    fun clearFreeLimitReached() {
        _freeLimitReached.value = false
    }

    /** Seconds of free-server time left today (0 when the hour is used up). */
    fun freeRemainingSeconds(): Long =
        (com.aiohub.psm.vpn.data.ApiConfig.FREE_DAILY_LIMIT_SECONDS - _freeUsedSeconds.value).coerceAtLeast(0L)

    private var freeDeviceId: String = ""
    private var lastFreePersistAt = 0L
    private var lastFreeReportAt = 0L
    private var freeReportInFlight = false

    /** Load the free-time counters (called from initUsage — same prefs, same app start). */
    private fun initFreeUsage(context: Context, prefs: PreferencesStore) {
        freeDeviceId = try {
            com.aiohub.psm.vpn.data.DeviceIdStore(context.applicationContext).getOrCreate()
        } catch (e: Exception) {
            AppLog.e("VpnManager", "free usage: device id unavailable", e)
            ""
        }
        val today = todayString()
        if (prefs.freeDate != today) {
            // New day — reset today's free counters.
            prefs.freeDate = today
            prefs.freeUsedSeconds = 0L
            prefs.freeReportedSeconds = 0L
        }
        _freeUsedSeconds.value = prefs.freeUsedSeconds
    }

    /**
     * One more second connected to a FREE server. Returns true when
     * the daily 2-hour limit is reached (the caller stops the
     * tunnel). Persists throttled (30s) and reports the
     * not-yet-reported seconds to the Backend throttled (60s).
     */
    fun addFreeSecond(): Boolean {
        val prefs = usagePrefs ?: return false
        val today = todayString()
        if (prefs.freeDate != today) {
            prefs.freeDate = today
            prefs.freeUsedSeconds = 0L
            prefs.freeReportedSeconds = 0L
            _freeUsedSeconds.value = 0L
            lastFreePersistAt = 0L
            lastFreeReportAt = 0L
        }
        val used = _freeUsedSeconds.value + 1
        _freeUsedSeconds.value = used
        val now = System.currentTimeMillis()
        if (now - lastFreePersistAt >= 30_000L) {
            prefs.freeUsedSeconds = used
            lastFreePersistAt = now
        }
        if (now - lastFreeReportAt >= 60_000L) {
            lastFreeReportAt = now
            reportFreeUsage()
        }
        if (used >= com.aiohub.psm.vpn.data.ApiConfig.FREE_DAILY_LIMIT_SECONDS) {
            _freeLimitReached.value = true
            return true
        }
        return false
    }

    /** Persist the free-time counter now and report any pending seconds (called on disconnect). */
    fun flushFreeUsage() {
        val prefs = usagePrefs ?: return
        prefs.freeUsedSeconds = _freeUsedSeconds.value
        lastFreePersistAt = System.currentTimeMillis()
        reportFreeUsage()
    }

    /**
     * Merge the Backend's free-used total into the local counter.
     * The Backend is the truth — if it says more was used (e.g. the
     * user cleared app data), adopt it, and mark that much as
     * already reported so it is never sent twice.
     */
    fun syncFreeUsedFromServer(backendUsedSeconds: Long) {
        val prefs = usagePrefs ?: return
        val today = todayString()
        if (prefs.freeDate != today) {
            prefs.freeDate = today
            prefs.freeUsedSeconds = 0L
            prefs.freeReportedSeconds = 0L
            _freeUsedSeconds.value = 0L
        }
        val used = maxOf(prefs.freeUsedSeconds, backendUsedSeconds)
        prefs.freeUsedSeconds = used
        prefs.freeReportedSeconds = maxOf(prefs.freeReportedSeconds, backendUsedSeconds)
        _freeUsedSeconds.value = used
    }

    /** Send the not-yet-reported free seconds to the Backend (source of truth for the limit). */
    fun reportFreeUsage() {
        val prefs = usagePrefs ?: return
        if (freeDeviceId.isBlank() || freeReportInFlight) return
        val pending = prefs.freeUsedSeconds - prefs.freeReportedSeconds
        if (pending <= 0L) return
        freeReportInFlight = true
        CoroutineScope(Dispatchers.IO).launch {
            try {
                val res = com.aiohub.psm.vpn.data.ApiClient.reportFreeUsage(
                    freeDeviceId, todayString(), pending
                )
                res.onSuccess {
                    if (it.ok) {
                        prefs.freeReportedSeconds = prefs.freeReportedSeconds + pending
                        syncFreeUsedFromServer(it.freeUsedSeconds)
                    }
                }
            } catch (_: Exception) {
                // Offline — the seconds stay pending and are retried
                // by the next report (poll / disconnect flush).
            } finally {
                freeReportInFlight = false
            }
        }
    }

    fun setState(state: VpnState) {
        if (state is VpnState.Connected && _state.value !is VpnState.Connected) {
            _connectedSince.value = System.currentTimeMillis()
            // A new connection starts a new session.
            _sessionDown.value = 0L
            _sessionUp.value = 0L
            // A fresh connection clears a stale free-limit flag.
            _freeLimitReached.value = false
        } else if (state is VpnState.Connecting) {
            _freeLimitReached.value = false
        } else if (state is VpnState.Disconnected || state is VpnState.Error || state is VpnState.Blocked) {
            _connectedSince.value = 0L
        }
        _state.value = state
    }

    /** Returns the system VPN permission Intent, or null if permission is already granted. */
    fun prepareIntent(context: Context): Intent? = VpnService.prepare(context)

    // (v1.4.8) Kill-and-connect — Alexander's rule: on Connect, kill
    // whatever VPN is connected (ours or another app's) and connect
    // the user's chosen server. Android allows exactly one VPN: when
    // our establish() runs, the system revokes the old VPN and grants
    // ours; our own previous tunnel is torn down by the service's
    // serialized start path before the new start. The v1.4.5
    // "refuse if another VPN is active" (vpn_in_use) check is REMOVED
    // — Connect never refuses, errors or exits for this reason.

    fun start(
        context: Context,
        server: ServerInfo,
        prefs: PreferencesStore,
        repository: ServerRepository
    ) {
        // (v1.4.5) never crash on start: any unexpected failure in
        // the checks / service launch below surfaces as an Error
        // state, never an exception escaping to the caller.
        try {
            startInner(context, server, prefs, repository)
        } catch (t: Throwable) {
            AppLog.e("VpnManager", "start failed", t)
            currentServer = null
            _state.value = VpnState.Error("core_start")
        }
    }

    private fun startInner(
        context: Context,
        server: ServerInfo,
        prefs: PreferencesStore,
        repository: ServerRepository
    ) {
        // (v1.4.8) No "another VPN active" refusal here — see the
        // kill-and-connect note above. Our own previous tunnel (if
        // any) is stopped by the service before the new start.
        // Rooted / emulator devices are refused a connection: on a
        // compromised device the server config could be dumped from memory.
        if (DeviceSecurity.isRooted(context) || DeviceSecurity.isEmulator()) {
            _state.value = VpnState.Error("device_not_secure")
            AppLog.d("VpnManager", "start refused: device not secure")
            return
        }
        // A locked premium server carries no link (the Backend only
        // sends links the device is entitled to) — refuse it here too,
        // so a stale selection can never start a broken tunnel.
        if (server.link.isBlank()) {
            _state.value = VpnState.Error("server_config")
            AppLog.d("VpnManager", "start refused: server has no link (locked?)")
            return
        }
        // Free-server daily limit (v1.2.3): a non-premium device gets
        // 2 hours/day on the free server (the Backend is the source of
        // truth). Refuse here so NO path — Home, Servers,
        // switch, auto-connect — can start a free connection once
        // the day's hour is used up. The UI shows the Redeem prompt
        // for the free-limit flag. (Premium devices are not limited.)
        if (server.free && !repository.isPremium && freeRemainingSeconds() <= 0L) {
            _freeLimitReached.value = true
            _state.value = VpnState.Error("free_limit")
            AppLog.d("VpnManager", "start refused: free daily limit used up")
            return
        }
        currentServer = server
        val dns = prefs.customDns.split(",").map { it.trim() }.filter { it.isNotEmpty() }
        val excluded = prefs.splitTunnelApps.split(",").map { it.trim() }.filter { it.isNotEmpty() }
        val intent = AioVpnService.startIntent(context, server, dns, excluded, prefs.killSwitch)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        } catch (e: Exception) {
            // E.g. background-start restriction (auto-connect on boot).
            AppLog.e("VpnManager", "startService failed", e)
            _state.value = VpnState.Error("vpn_permission")
            return
        }
        refreshIp()
    }

    fun stop(context: Context) {
        currentServer = null
        try {
            context.startService(AioVpnService.stopIntent(context))
        } catch (e: Exception) {
            AppLog.e("VpnManager", "stopService failed", e)
        }
        // Belt and braces: also ask the system to stop the service
        // outright. The ACTION_STOP intent above does the graceful
        // teardown (hev/core/TUN); stopService() guarantees the
        // service itself is destroyed even if that intent was delayed,
        // so the VPN can never linger after Disconnect.
        try {
            context.stopService(Intent(context, AioVpnService::class.java))
        } catch (e: Exception) {
            AppLog.e("VpnManager", "stopService (direct) failed", e)
        }
    }

    /**
     * Best-effort public IP lookup (only used for display).
     * When the VPN is connected the request goes through the V2Ray SOCKS
     * proxy (127.0.0.1:10808) so it shows the VPN IP, not the real one.
     * (The app excludes its own package from the VPN, so a direct request
     * would bypass the tunnel — see AioVpnService.)
     */
    fun refreshIp() {
        CoroutineScope(Dispatchers.IO).launch {
            val throughVpn = _state.value is VpnState.Connected
            val ip = runCatching {
                val builder = OkHttpClient.Builder()
                    .connectTimeout(5, TimeUnit.SECONDS)
                    .readTimeout(5, TimeUnit.SECONDS)
                if (throughVpn) {
                    builder.proxy(
                        java.net.Proxy(
                            java.net.Proxy.Type.SOCKS,
                            java.net.InetSocketAddress("127.0.0.1", V2RayConfigBuilder.SOCKS_PORT)
                        )
                    )
                }
                builder.build().newCall(Request.Builder().url("https://api.ipify.org").build())
                    .execute().use { it.body?.string()?.trim().orEmpty() }
            }.getOrElse { "" }
            withContext(Dispatchers.Main) { _currentIp.value = ip }
        }
    }
}
