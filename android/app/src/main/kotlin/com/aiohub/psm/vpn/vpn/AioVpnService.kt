package com.aiohub.psm.vpn.vpn

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import androidx.core.app.NotificationCompat
import com.aiohub.psm.vpn.MainActivity
import com.aiohub.psm.vpn.R
import com.aiohub.psm.vpn.data.ServerInfo
import com.aiohub.psm.vpn.data.UsageHistory
import com.aiohub.psm.vpn.util.AppLog
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.io.File

// =====================================================================
// AIO HUB PSM VPN tunnel.
//
// Traffic flow:
//   Apps -> Android TUN (26.26.26.1/24) -> hev-socks5-tunnel (in-process,
//   JNI) -> V2Ray SOCKS (127.0.0.1:10808) -> selected server
//   (VMess / VLESS / Trojan / Shadowsocks / Hysteria2 / SOCKS / HTTP)
//
// The V2Ray core runs the SOCKS inbound; hev-socks5-tunnel bridges the
// TUN file descriptor to that SOCKS proxy inside this process (no
// external binary, no fd passing over a socket). The TUN fd is handed
// to hev directly via JNI — but hev does NOT close a caller-supplied
// fd (its tunnel_fini only closes fds it opened itself), so the app
// keeps the raw fd (tunRawFd) and closes it in stopTunnel(); without
// that the TUN stays up after Disconnect and all traffic is blackholed.
//
// IMPORTANT — no protect() in the libv2ray CoreController API: the core runs
// inside the app process, so the app's own package is excluded from
// the VPN (addDisallowedApplication(packageName)) — that is how the
// core's outbound sockets bypass the tunnel instead of looping
// through it. The app's own API calls also bypass the VPN (fine:
// they must stay reachable), and the public-IP lookup goes through
// the SOCKS proxy instead (see VpnManager.refreshIp).
//
// Speed display: the 1-second poll diffs HevTunnel.TProxyGetStats()
// (cumulative [tx_packets, tx_bytes, rx_packets, rx_bytes]) — the
// tunnel-level truth — rather than core.uplinkBytes()/downlinkBytes()
// (queryStats on the "proxy" tag), so a dead core cannot fake speed.
//
// The core never sees a server link except the one selected server,
// kept in memory only for the lifetime of the connection.
// =====================================================================

class AioVpnService : VpnService() {

    private var tunFd: ParcelFileDescriptor? = null
    private var hevOwnsFd: Boolean = false
    /**
     * The raw TUN fd handed to hev (from ParcelFileDescriptor.detachFd).
     * hev-socks5-tunnel does NOT close a caller-supplied fd — its
     * tunnel_fini() only closes fds it opened itself (tun_fd_local);
     * for an external fd it just drops the reference and the CALLER
     * must close it. The old code detached the fd and then lost it
     * (tunFd = null), so after Disconnect the TUN interface stayed up
     * forever: the VPN icon stayed in the status bar and all traffic
     * went into a dead tunnel (no internet) until the process died.
     * This field keeps the fd so stopTunnel() can close it.
     */
    private var tunRawFd: Int? = null
    private var core: VpnCore? = null
    private var statsJob: Job? = null
    private var startJob: Job? = null
    private val scope = CoroutineScope(Dispatchers.IO)
    private var currentServerName: String = ""
    // (v1.4.8) Kill switch defaults to OFF — see PreferencesStore.
    private var killSwitchOn: Boolean = false
    private var lastUp: Long = 0L
    private var lastDown: Long = 0L
    /**
     * Set when a stop was requested. startTunnel() checks it at every
     * checkpoint and aborts — without this, a Disconnect tapped while
     * the connection was still being established was silently undone
     * by the in-flight startTunnel() finishing afterwards (the VPN
     * stayed up after "disconnect").
     */
    @Volatile private var stopping: Boolean = false
    /**
     * Monotonic generation of Connect attempts (v1.4.9, ISSUE-6).
     * Every ACTION_START bumps it. A superseded start's teardown /
     * failure path must not touch shared state (notification, VPN
     * state, stopSelf) that now belongs to a newer start — without
     * this, a failing old start cancelled the just-posted
     * "Connecting…" notification and could stopSelf() the service
     * out from under the new connect. Teardowns and failure reports
     * take the epoch of the start they belong to and no-op on the
     * shared state when it is stale.
     */
    @Volatile private var startEpoch = 0

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopTunnel(graceful = true)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_START -> {
                // (v1.4.9, ISSUE-6) New connect generation: every
                // start gets a fresh epoch before anything else, so
                // a superseded start's teardown cannot cancel this
                // start's notification or stop the service under it.
                startEpoch += 1
                val epoch = startEpoch
                val link = intent.getStringExtra(EXTRA_LINK).orEmpty()
                val serverName = intent.getStringExtra(EXTRA_SERVER_NAME).orEmpty()
                val dns = intent.getStringArrayListExtra(EXTRA_DNS) ?: arrayListOf()
                val excluded = intent.getStringArrayListExtra(EXTRA_EXCLUDED_APPS) ?: arrayListOf()
                killSwitchOn = intent.getBooleanExtra(EXTRA_KILL_SWITCH, false)
                // *** startForeground() MUST be called here, synchronously,
                // on this thread, before any async work. Android 12+
                // kills the app with ForegroundServiceDidNotStartInTime-
                // Exception if startForeground() is not called within ~5s
                // of startForegroundService(). The old code only called it
                // after parsing + TUN establish inside the coroutine, so
                // Premium connects (slower to set up) crashed with exactly
                // that exception. The notification starts as "Connecting"
                // and is updated to "Connected" once the tunnel is up.
                stopping = false
                startForegroundConnecting(serverName)
                val prevStart = startJob
                startJob = scope.launch {
                    // (v1.4.5) SERIALIZE tunnel starts. The old code
                    // only did startJob?.cancel() — but startTunnel
                    // has NO suspension points (parse, establish,
                    // core startLoop and hev start are all blocking),
                    // so a cancelled start kept running to completion
                    // and TWO starts ran two TUNs + two cores fighting
                    // over SOCKS 10808 — that is what killed the app
                    // when Connect / Refresh was tapped while a
                    // background connect (auto-connect on launch)
                    // was still starting.
                    // Cancel the in-flight start AND join() it
                    // (bounded: startTunnel never waits long), then
                    // tear down whatever tunnel it left, then start.
                    prevStart?.cancel()
                    try { prevStart?.join() } catch (_: CancellationException) { }
                    // (Internal teardown: must not touch startJob or
                    // the stopping flag — this IS the new start.)
                    // (v1.4.9) Do NOT remove the foreground
                    // notification here: "Connecting…" was just posted
                    // by startForegroundConnecting() above, and this
                    // teardown runs BEFORE startTunnel — removing it
                    // left the service with no notification through
                    // the whole connect sequence (log: FGS stop +
                    // notification cancel ~20 ms after Connect).
                    stopTunnelInternal(graceful = true, removeNotification = false, epoch = epoch)
                    try {
                        startTunnel(link, serverName, dns, excluded, epoch)
                    } catch (e: CancellationException) {
                        // A stop arrived mid-connect — tear down whatever
                        // was already opened, then let the coroutine end.
                        // (v1.4.9) Epoch-guarded: a superseded start
                        // must not remove the newer start's notification.
                        stopTunnelInternal(graceful = true, epoch = epoch)
                        throw e
                    } catch (t: Throwable) {
                        // (v1.4.5) NOTHING on the start path may kill
                        // the app: any unexpected failure (native
                        // bridge, config, TUN, hev) surfaces as an
                        // Error state and the tunnel is torn down.
                        AppLog.e("VpnService", "startTunnel failed", t)
                        // (v1.4.9) Epoch-guarded: only the latest start
                        // may report the Error state or stop the service.
                        stopTunnelInternal(graceful = true, epoch = epoch)
                        failStart(epoch, "core_start")
                    }
                }
            }
        }
        return START_NOT_STICKY
    }

    /**
     * True when a stop was requested — startTunnel() aborts at the next checkpoint.
     * (v1.4.9, ISSUE-6) Epoch-guarded: a superseded start aborts quietly —
     * it must not tear down or stop the service, because the newer start
     * now owns the tunnel lifecycle (its own pre-teardown cleans up).
     */
    private fun abortIfStopping(epoch: Int): Boolean {
        if (!stopping) return false
        if (epoch != startEpoch) return true
        // (v1.4.5) This IS the start job — call the internal
        // teardown directly. The outer stopTunnel() would defer
        // (the job is not complete) and the tunnel would leak.
        stopTunnelInternal(graceful = true, epoch = epoch)
        stopSelf()
        return true
    }

    /**
     * Reports a start failure (Error state + stop the service), but
     * only if this start is still the latest (v1.4.9, ISSUE-6). A
     * superseded start must not overwrite the newer start's state
     * or stop the service out from under it.
     */
    private fun failStart(epoch: Int, code: String) {
        if (epoch != startEpoch) return
        VpnManager.setState(VpnManager.VpnState.Error(code))
        stopSelf()
    }

    private suspend fun startTunnel(
        link: String,
        serverName: String,
        dnsServers: List<String>,
        excludedApps: List<String>,
        epoch: Int
    ) {
        VpnManager.setState(VpnManager.VpnState.Connecting(serverName))
        if (!HevTunnel.isAvailable) {
            failStart(epoch, "hev_missing")
            return
        }
        val parsed = ServerLinkParser.parse(link)
        if (parsed == null) {
            // A protocol the V2Ray core genuinely cannot do (TUIC,
            // WireGuard, Reality, xhttp, Hysteria2+obfs) gets its own
            // error code so the UI can say "unsupported" instead of
            // "bad server config".
            val code = if (ServerLinkParser.isUnsupportedProtocol(link)) "unsupported_protocol" else "server_config"
            failStart(epoch, code)
            return
        }
        if (abortIfStopping(epoch)) return
        val config = V2RayConfigBuilder.build(parsed, dnsServers)
        currentServerName = serverName

        // 1) Establish the TUN interface. The app's own package is
        // excluded so the V2Ray core's sockets bypass the tunnel
        // (see the header comment — no protect() in the libv2ray API).
        val builder = Builder()
            .setSession("AIO HUB PSM")
            .setMtu(1500)
            .addAddress(TUN_ADDRESS, 24)
            .addRoute("0.0.0.0", 0)
            .addRoute("::", 0)
        dnsServers.ifEmpty { listOf("8.8.8.8", "1.1.1.1") }.forEach { builder.addDnsServer(it) }
        try { builder.addDisallowedApplication(packageName) } catch (_: Exception) { }
        excludedApps.forEach { pkg ->
            try { builder.addDisallowedApplication(pkg) } catch (_: Exception) { }
        }
        if (killSwitchOn) {
            // The kill switch is enforced by holdBlockingTun(), which
            // holds a blackhole TUN when the core dies, so traffic
            // cannot leak. (v1.4.8) Kill switch defaults to OFF —
            // nothing to do here unless the user enabled it.
            // (The old comment claimed Builder has no
            // setAllowBypass — wrong: it exists since API 21. The
            // blackhole TUN is used instead because it also covers
            // the case where the service itself is killed.)
        }
        val tun = try {
            builder.establish()
        } catch (e: Exception) {
            AppLog.e("VpnService", "establish failed", e)
            // (v1.4.8) Kill-and-connect: Android allows exactly one
            // VPN — when OUR establish() runs, the system revokes
            // whatever VPN was up (ours or another app's) and grants
            // ours. A failure here is a permission problem, never a
            // reason to refuse or exit.
            failStart(epoch, "vpn_permission")
            return
        }
        if (tun == null) {
            // (v1.4.8) establish() returns null when the tunnel
            // cannot be created (e.g. VPN permission revoked) — a
            // permission error, not "another VPN is active".
            failStart(epoch, "vpn_permission")
            return
        }
        tunFd = tun
        if (abortIfStopping(epoch)) return
        // (v1.4.8) The foreground notification stays on
        // "Connecting…" (posted in onStartCommand) until the core
        // AND the hev bridge are actually up — the old code flipped
        // it to "Connected" here, right after establish(), before
        // the core had even started, so the shade lied while
        // nothing worked. It flips to "Connected" at the Connected
        // state below; on failure the teardown clears it.

        // 2) Start the V2Ray core (SOCKS inbound on 127.0.0.1:10808).
        val coreInstance = LibV2RayCore(applicationContext)
        if (!coreInstance.start(config)) {
            // (v1.4.5) Direct internal teardown: this IS the start
            // job, the outer stopTunnel() would defer and leak.
            // Graceful when a stop was already requested (no kill
            // switch needed then); otherwise hold the blocking TUN.
            // (v1.4.9) Epoch-guarded: a superseded start's teardown
            // must not touch the newer start's notification/state.
            stopTunnelInternal(graceful = !stopping, epoch = epoch)
            failStart(epoch, "core_start")
            return
        }
        core = coreInstance
        if (abortIfStopping(epoch)) return

        // 3) Bridge TUN -> SOCKS with hev-socks5-tunnel (in-process JNI).
        // Detach the fd from the ParcelFileDescriptor and hand it to
        // hev. NOTE: hev does NOT close a caller-supplied fd (see
        // tunRawFd) — the app keeps the fd number and closes it in
        // stopTunnel(). If hev fails to start, close it here.
        val hevConfig = File(filesDir, "hev.yml").apply { writeText(hevConfigYaml()) }
        val rawFd = tun.detachFd()
        tunFd = null
        tunRawFd = rawFd
        val hevStarted = try {
            HevTunnel.TProxyStartService(hevConfig.absolutePath, rawFd)
        } catch (e: Throwable) {
            AppLog.e("VpnService", "hev start threw", e)
            false
        }
        if (!hevStarted) {
            try { ParcelFileDescriptor.adoptFd(rawFd).close() } catch (_: Exception) { }
            tunRawFd = null
            // (v1.4.5) Direct internal teardown (see the core-start
            // failure above): this IS the start job.
            // (v1.4.9) Epoch-guarded (see the core-start failure).
            stopTunnelInternal(graceful = !stopping, epoch = epoch)
            failStart(epoch, "hev_start_failed")
            return
        }
        hevOwnsFd = true
        if (abortIfStopping(epoch)) return

        lastUp = 0L
        lastDown = 0L
        VpnManager.setState(VpnManager.VpnState.Connected(serverName, 0L, 0L))
        // (v1.4.8) NOW the core is up and the TUN is bridged to it
        // — only here does the notification say "Connected".
        startForegroundNotification(serverName)
        startStatsPolling()
    }

    /**
     * hev-socks5-tunnel YAML config. The tunnel endpoint is 26.26.26.2
     * (the phone side of the TUN is 26.26.26.1, set in the Builder);
     * the SOCKS proxy is the V2Ray core on 127.0.0.1:10808.
     */
    private fun hevConfigYaml(): String = """
        tunnel:
          name: tun0
          mtu: 1500
          ipv4: 26.26.26.2
          ipv6: 'fc00::2'
        socks5:
          address: 127.0.0.1
          port: ${V2RayConfigBuilder.SOCKS_PORT}
          udp: 'udp'
    """.trimIndent()

    /**
     * hev cumulative counters as (tx_bytes, rx_bytes) — the up/down
     * bytes the tunnel has carried since it started. (0, 0) when the
     * native call fails or returns a short array, so a bad read
     * shows 0 B/s instead of crashing the poll.
     */
    private fun hevStats(): Pair<Long, Long> {
        val stats = runCatching { HevTunnel.TProxyGetStats() }.getOrNull()
        if (stats == null || stats.size < 4) return 0L to 0L
        return stats[1] to stats[3]
    }

    private fun startStatsPolling() {
        statsJob?.cancel()
        statsJob = scope.launch {
            // Seed the baseline from the first hev read: the counters
            // are CUMULATIVE since the tunnel started, so the first
            // tick must not report the whole session as one second.
            // (lastUp/lastDown were already reset to 0 on connect;
            // this seed overwrites them with the live totals.)
            val seed = hevStats()
            lastUp = seed.first
            lastDown = seed.second
            var tick = 0
            while (isActive && core?.isRunning == true) {
                val (txBytes, rxBytes) = hevStats()
                val upSpeed = (txBytes - lastUp).coerceAtLeast(0L)
                val downSpeed = (rxBytes - lastDown).coerceAtLeast(0L)
                lastUp = txBytes
                lastDown = rxBytes
                VpnManager.setState(VpnManager.VpnState.Connected(currentServerName, upSpeed, downSpeed))
                // Data usage (v1.2.0): accumulate the per-second bytes
                // into the session / today / total counters.
                VpnManager.addTraffic(downSpeed, upSpeed)
                // Data usage history (v1.4.0): the same per-second
                // bytes into the per-day history for the Data Usage
                // card (month + today + last 7 days). VpnManager's
                // own counters above are untouched.
                UsageHistory.record(applicationContext, downSpeed, upSpeed)
                // Free-server daily limit (v1.2.3): when connected to
                // a FREE server, count the seconds; at 2 hours/day the
                // Backend limit is reached — stop the tunnel. The
                // free-limit flag tells the UI why it stopped.
                if (VpnManager.currentServer?.free == true) {
                    if (VpnManager.addFreeSecond()) {
                        stopTunnel(graceful = true)
                    }
                }
                // Refresh the notification-bar status every 2s with the
                // live speeds, like other VPN apps do.
                tick++
                if (tick % 2 == 0) {
                    updateConnectedNotification(currentServerName, upSpeed, downSpeed)
                }
                delay(1000)
            }
        }
    }

    /** Kill switch: hold a blackhole TUN so traffic cannot leak when the core dies. */
    private fun holdBlockingTun() {
        try {
            Builder()
                .setSession("AIO HUB PSM — Blocked")
                .setMtu(1500)
                .addAddress(TUN_ADDRESS, 24)
                .addRoute("0.0.0.0", 0)
                .addRoute("::", 0)
                .establish()
                ?.let { tunFd = it }
        } catch (e: Exception) {
            AppLog.e("VpnService", "blocking tun failed", e)
        }
    }

    private fun stopTunnel(graceful: Boolean) {
        stopping = true
        val job = startJob
        startJob = null
        job?.cancel()
        if (job != null && !job.isCompleted) {
            // (v1.4.5) A start is still inside a blocking call
            // (cancel cannot stop it — startTunnel has no suspension
            // points). Do NOT touch the TUN fd, hev or the core
            // here: the start job's own abort/catch path runs the
            // full teardown the moment the blocking call returns.
            // Closing the fd underneath a starting tunnel kills the
            // process natively — that is what made the app exit when
            // Disconnect was tapped mid-connect. Only flush usage now; the state flips to
            // Disconnected when the teardown runs.
            statsJob?.cancel()
            statsJob = null
            VpnManager.flushUsage()
            UsageHistory.flush(applicationContext)
            VpnManager.flushFreeUsage()
            return
        }
        stopTunnelInternal(graceful)
    }

    /**
     * The actual teardown — flushes usage, stops hev, closes the
     * TUN fd and the core. Does NOT touch startJob or the stopping
     * flag: the new-start path calls this directly after joining
     * the previous start (cancelling its own job there would abort
     * the new start, and setting stopping would fail its own
     * abortIfStopping checks). (v1.4.5)
     *
     * [removeNotification] is false only for the pre-teardown at the
     * start of a new connect: the "Connecting…" notification was just
     * posted and must survive until the tunnel state is real.
     * Every real teardown (failure, disconnect, destroy) keeps the
     * default true and removes it.
     *
     * [epoch] (v1.4.9, ISSUE-6): the generation of the start this
     * teardown belongs to. Resource cleanup (hev, fds, core) always
     * runs, but the shared-state block at the end (notification,
     * VPN state, Blocked) runs only when the epoch is still the
     * latest — a superseded start must not touch state that now
     * belongs to a newer start. Callers that are not part of a
     * start (user Disconnect, onDestroy, onRevoke) use the default,
     * which is always the current epoch.
     */
    private fun stopTunnelInternal(graceful: Boolean, removeNotification: Boolean = true, epoch: Int = startEpoch) {
        statsJob?.cancel()
        statsJob = null
        // Data usage (v1.2.0): persist the counters now, so the last
        // seconds of this session are not lost if the app is killed.
        VpnManager.flushUsage()
        // Data usage history (v1.4.0): same — flush the per-day
        // history so the card survives an app restart.
        UsageHistory.flush(applicationContext)
        // Free-server daily limit (v1.2.3): persist the free-time
        // counter and report any pending seconds to the Backend.
        VpnManager.flushFreeUsage()
        // Stop hev first so it stops using the TUN fd, then close the
        // fd ourselves — hev NEVER closes a caller-supplied fd (its
        // tunnel_fini only closes fds it opened itself), so if we
        // don't close it here the TUN stays up after Disconnect:
        // the VPN icon stays and all traffic is blackholed (no
        // internet) until the process dies. This was the disconnect bug.
        if (hevOwnsFd) {
            try { HevTunnel.TProxyStopService() } catch (_: Exception) { }
            hevOwnsFd = false
        }
        tunRawFd?.let { fd ->
            try { ParcelFileDescriptor.adoptFd(fd).close() } catch (_: Exception) { }
            tunRawFd = null
        }
        try { core?.stop() } catch (_: Exception) { }
        core = null
        try { tunFd?.close() } catch (_: Exception) { }
        tunFd = null
        // (v1.4.9, ISSUE-6) A superseded start's teardown has done
        // its resource cleanup above; it must NOT touch shared state
        // — the notification, the VPN state and the Blocked state
        // now belong to the newer start. The newer start's own
        // pre-teardown reports the state.
        if (epoch != startEpoch) return
        if (!graceful && killSwitchOn) {
            holdBlockingTun()
            VpnManager.setState(VpnManager.VpnState.Blocked)
            startBlockingNotification()
        } else {
            // (v1.4.5) A deferred teardown can run after the service
            // was already destroyed (ACTION_STOP called stopSelf()
            // while the start was still in flight) — never let it throw.
            // (v1.4.9) The pre-teardown of a new connect passes
            // removeNotification=false: the "Connecting…" notification
            // must stay up until the tunnel state is real.
            if (removeNotification) {
                try { stopForeground(STOP_FOREGROUND_REMOVE) } catch (_: Exception) { }
            }
            VpnManager.setState(VpnManager.VpnState.Disconnected)
            // Refresh the displayed IP now the tunnel is down, so it
            // shows the real IP again instead of the stale VPN one.
            VpnManager.refreshIp()
        }
    }

    override fun onDestroy() {
        stopTunnel(graceful = true)
        super.onDestroy()
    }

    override fun onRevoke() {
        // The system (or another VPN app) took over — treat as a hard stop.
        stopTunnel(graceful = false)
        super.onRevoke()
    }

    // ---- Foreground notification -------------------------------------
    // The notification is the VPN status in the notification bar, like
    // other VPN apps: it shows Connecting / Connected + server + live
    // speeds, and a Disconnect action that stops the tunnel.

    private fun notificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
            if (manager.getNotificationChannel(CHANNEL_ID) == null) {
                manager.createNotificationChannel(
                    NotificationChannel(CHANNEL_ID, "AIO HUB PSM VPN", NotificationManager.IMPORTANCE_LOW)
                )
            }
        }
    }

    private fun openAppIntent(): PendingIntent {
        val intent = Intent(this, MainActivity::class.java)
        return PendingIntent.getActivity(
            this, 0, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun disconnectPendingIntent(): PendingIntent {
        val intent = Intent(this, AioVpnService::class.java).apply { action = ACTION_STOP }
        return PendingIntent.getService(
            this, 1, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun buildNotification(text: String): Notification {
        notificationChannel()
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_vpn_key)
            .setContentTitle("AIO HUB PSM")
            .setContentText(text)
            .setContentIntent(openAppIntent())
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .addAction(R.drawable.ic_vpn_key, getString(R.string.disconnect), disconnectPendingIntent())
            .build()
    }

    /** Bytes per second -> "12.4 KB/s" / "1.2 MB/s" (same format as the Home screen). */
    private fun formatSpeed(bytesPerSec: Long): String {
        return when {
            bytesPerSec < 1024 -> "$bytesPerSec B/s"
            bytesPerSec < 1024 * 1024 -> String.format("%.1f KB/s", bytesPerSec / 1024.0)
            else -> String.format("%.2f MB/s", bytesPerSec / 1024.0 / 1024.0)
        }
    }

    private fun startForegroundWith(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIF_ID, notification, android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(NOTIF_ID, notification)
        }
    }

    /** Called synchronously from onStartCommand — before any async work. */
    private fun startForegroundConnecting(serverName: String) {
        startForegroundWith(buildNotification("${getString(R.string.connecting)} — $serverName"))
    }

    private fun startForegroundNotification(serverName: String) {
        startForegroundWith(buildNotification("${getString(R.string.connected)} — $serverName"))
    }

    /** Live status in the notification bar while connected (called from the stats poll). */
    private fun updateConnectedNotification(serverName: String, upBytesPerSec: Long, downBytesPerSec: Long) {
        if (!stopping) {
            val text = "${getString(R.string.connected)} — $serverName • ↓ ${formatSpeed(downBytesPerSec)} ↑ ${formatSpeed(upBytesPerSec)}"
            (getSystemService(NOTIFICATION_SERVICE) as NotificationManager)
                .notify(NOTIF_ID, buildNotification(text))
        }
    }

    private fun startBlockingNotification() {
        startForegroundWith(buildNotification(getString(R.string.blocked)))
    }

    companion object {
        const val ACTION_START = "com.aiohub.psm.vpn.START"
        const val ACTION_STOP = "com.aiohub.psm.vpn.STOP"
        const val EXTRA_LINK = "link"
        const val EXTRA_SERVER_NAME = "server_name"
        const val EXTRA_DNS = "dns"
        const val EXTRA_EXCLUDED_APPS = "excluded_apps"
        const val EXTRA_KILL_SWITCH = "kill_switch"
        const val TUN_ADDRESS = "26.26.26.1"
        private const val CHANNEL_ID = "aiohub_vpn"
        private const val NOTIF_ID = 1001

        fun startIntent(context: Context, server: ServerInfo, dns: List<String>, excludedApps: List<String>, killSwitch: Boolean): Intent =
            Intent(context, AioVpnService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_LINK, server.link)
                putExtra(EXTRA_SERVER_NAME, server.name)
                putStringArrayListExtra(EXTRA_DNS, ArrayList(dns))
                putStringArrayListExtra(EXTRA_EXCLUDED_APPS, ArrayList(excludedApps))
                putExtra(EXTRA_KILL_SWITCH, killSwitch)
            }

        fun stopIntent(context: Context): Intent =
            Intent(context, AioVpnService::class.java).apply { action = ACTION_STOP }
    }
}
