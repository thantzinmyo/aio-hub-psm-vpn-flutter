package com.aiohub.psm.vpn

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.aiohub.psm.vpn.data.ApiClient
import com.aiohub.psm.vpn.data.CustomServer
import com.aiohub.psm.vpn.data.CustomServerStore
import com.aiohub.psm.vpn.data.DeviceIdStore
import com.aiohub.psm.vpn.data.PreferencesStore
import com.aiohub.psm.vpn.data.ServerInfo
import com.aiohub.psm.vpn.data.ServerRepository
import com.aiohub.psm.vpn.data.Subscription
import com.aiohub.psm.vpn.data.SubscriptionClient
import com.aiohub.psm.vpn.data.UsageHistory
import com.aiohub.psm.vpn.data.linkDisplayName
import com.aiohub.psm.vpn.data.parseSubscriptionBody
import com.aiohub.psm.vpn.security.DeviceSecurity
import com.aiohub.psm.vpn.util.AppLog
import com.aiohub.psm.vpn.vpn.PingTester
import com.aiohub.psm.vpn.vpn.ServerLinkParser
import com.aiohub.psm.vpn.vpn.VpnManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Flutter <-> Kotlin bridge for the AIO HUB PSM VPN port.
 *
 * The Dart side does UI + state; ALL tunnel, API, storage and
 * link-parsing work runs in the proven Kotlin code copied from the
 * v1.5.0 app (VpnManager, AioVpnService, VpnCore, ApiClient,
 * ServerRepository, CustomServerStore, PingTester, ...). Server
 * LINKS never cross to Dart — Dart connects by NAME only and the
 * plugin resolves the link natively. See CONTRACT.md for the full
 * method list and data shapes.
 */
class VpnPlugin : FlutterPlugin, MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler, ActivityAware,
    PluginRegistry.ActivityResultListener {

    private lateinit var appContext: Context
    private var activity: Activity? = null
    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val mainHandler = Handler(Looper.getMainLooper())

    private val prefs: PreferencesStore by lazy { PreferencesStore(appContext) }
    private val repository: ServerRepository by lazy { ServerRepository(appContext) }
    private val customStore: CustomServerStore by lazy { CustomServerStore(appContext) }
    private val deviceId: String by lazy {
        try {
            DeviceIdStore(appContext).getOrCreate()
        } catch (e: Exception) {
            AppLog.e("VpnPlugin", "device id unavailable", e)
            ""
        }
    }

    private var pendingServer: ServerInfo? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var eventSink: EventChannel.EventSink? = null
    private var stateJobs: List<Job> = emptyList()

    companion object {
        private const val CHANNEL = "com.aiohub.psm.vpn/vpn"
        private const val EVENTS = "com.aiohub.psm.vpn/vpn-events"
        private const val REQ_VPN_PERMISSION = 1001
        private const val REQ_VPN_PERMISSION_FIRST_LAUNCH = 1002
        private const val REQ_NOTIFICATION_PERMISSION = 1003
    }

    // ---- FlutterPlugin ---------------------------------------------

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        methodChannel = MethodChannel(binding.binaryMessenger, CHANNEL).also {
            it.setMethodCallHandler(this)
        }
        eventChannel = EventChannel(binding.binaryMessenger, EVENTS).also {
            it.setStreamHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        scope.cancel()
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        eventChannel?.setStreamHandler(null)
        eventChannel = null
    }

    // ---- ActivityAware ----------------------------------------------

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        binding.addActivityResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
        binding.addActivityResultListener(this)
    }

    override fun onDetachedFromActivity() {
        activity = null
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        return when (requestCode) {
            REQ_VPN_PERMISSION -> {
                val server = pendingServer
                pendingServer = null
                if (resultCode == Activity.RESULT_OK && server != null) {
                    runCatching { VpnManager.start(appContext, server, prefs, repository) }
                } else {
                    VpnManager.setState(VpnManager.VpnState.Error("vpn_permission"))
                }
                true
            }
            REQ_VPN_PERMISSION_FIRST_LAUNCH -> {
                val result = pendingPermissionResult
                pendingPermissionResult = null
                result?.success(
                    mapOf("needed" to true, "granted" to (resultCode == Activity.RESULT_OK))
                )
                true
            }
            else -> false
        }
    }

    // ---- EventChannel ------------------------------------------------

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        stateJobs = listOf(
            scope.launch { VpnManager.state.collect { sendState() } },
            scope.launch { VpnManager.freeLimitReached.collect { sendState() } },
            scope.launch { VpnManager.currentIp.collect { sendState() } }
        )
        sendState()
    }

    override fun onCancel(arguments: Any?) {
        stateJobs.forEach { it.cancel() }
        stateJobs = emptyList()
        eventSink = null
    }

    private fun sendState() {
        val snapshot = vpnStateSnapshot()
        mainHandler.post {
            try {
                eventSink?.success(snapshot)
            } catch (_: Exception) {
            }
        }
    }

    private fun vpnStateSnapshot(): Map<String, Any?> {
        val s = VpnManager.state.value
        var state = "disconnected"
        var serverName = ""
        var upBps = 0L
        var downBps = 0L
        var errorCode: String? = null
        when (s) {
            is VpnManager.VpnState.Disconnected -> state = "disconnected"
            is VpnManager.VpnState.Connecting -> {
                state = "connecting"
                serverName = s.serverName
            }
            is VpnManager.VpnState.Connected -> {
                state = "connected"
                serverName = s.serverName
                upBps = s.upBytesPerSec
                downBps = s.downBytesPerSec
            }
            is VpnManager.VpnState.Blocked -> state = "blocked"
            is VpnManager.VpnState.Error -> {
                state = "error"
                errorCode = s.code
            }
        }
        return mapOf(
            "state" to state,
            "serverName" to serverName,
            "upBps" to upBps,
            "downBps" to downBps,
            "errorCode" to errorCode,
            "connectedSince" to VpnManager.connectedSince.value,
            "currentIp" to VpnManager.currentIp.value,
            "sessionDown" to VpnManager.sessionDown.value,
            "sessionUp" to VpnManager.sessionUp.value,
            "todayDown" to VpnManager.todayDown.value,
            "todayUp" to VpnManager.todayUp.value,
            "freeUsedSeconds" to VpnManager.freeUsedSeconds.value,
            "freeRemainingSeconds" to VpnManager.freeRemainingSeconds(),
            "freeLimitReached" to VpnManager.freeLimitReached.value
        )
    }

    // ---- MethodChannel ------------------------------------------------

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getDeviceId" -> result.success(deviceId)
            "getPrefs" -> result.success(prefsMap())
            "setPref" -> {
                val key = call.argument<String>("key") ?: ""
                when (key) {
                    "language" -> call.argument<String>("value")?.let { prefs.language = it }
                    "theme" -> call.argument<String>("value")?.let { prefs.theme = it }
                    "themeColor" -> call.argument<String>("value")?.let { prefs.themeColor = it }
                    "customDns" -> call.argument<String>("value")?.let { prefs.customDns = it }
                    "splitTunnelApps" -> call.argument<String>("value")?.let { prefs.splitTunnelApps = it }
                    "selectedServerName" -> call.argument<String>("value")?.let { prefs.selectedServerName = it }
                    "favoriteServers" -> call.argument<String>("value")?.let { prefs.favoriteServers = it }
                    "lastRedeemedCode" -> call.argument<String>("value")?.let { prefs.lastRedeemedCode = it }
                    "premiumExpiresAt" -> call.argument<String>("value")?.let { prefs.premiumExpiresAt = it }
                    "autoConnect" -> call.argument<Boolean>("value")?.let { prefs.autoConnect = it }
                    "killSwitch" -> call.argument<Boolean>("value")?.let { prefs.killSwitch = it }
                    "premiumDaysLeft" -> (call.argument<Int>("value")
                        ?: (call.argument<Long>("value"))?.toInt())?.let { prefs.premiumDaysLeft = it }
                }
                result.success(null)
            }
            "loadCachedServers" -> {
                if (repository.loadCached()) {
                    result.success(
                        mapOf(
                            "servers" to repository.servers.map { serverToMap(it) },
                            "isPremium" to repository.isPremium
                        )
                    )
                } else {
                    result.success(null)
                }
            }
            "refreshServers" -> scope.launch {
                val r = repository.refresh(deviceId)
                withContext(Dispatchers.Main) {
                    r.fold(
                        onSuccess = { list ->
                            result.success(
                                mapOf(
                                    "ok" to true,
                                    "servers" to list.map { serverToMap(it) },
                                    "isPremium" to repository.isPremium
                                )
                            )
                        },
                        onFailure = {
                            result.success(mapOf("ok" to false, "error" to "network"))
                        }
                    )
                }
            }
            "getStatus" -> scope.launch {
                val r = ApiClient.getStatus(deviceId, todayDateString())
                withContext(Dispatchers.Main) {
                    r.fold(
                        onSuccess = { res ->
                            if (res.ok) {
                                VpnManager.syncFreeUsedFromServer(res.freeUsedSeconds)
                                result.success(
                                    mapOf(
                                        "ok" to true,
                                        "isPremium" to res.isPremium,
                                        "daysLeft" to res.daysLeft,
                                        "expiresAt" to res.expiresAt,
                                        "freeUsedSeconds" to res.freeUsedSeconds,
                                        "freeRemainingSeconds" to res.freeRemainingSeconds
                                    )
                                )
                            } else {
                                result.success(
                                    mapOf(
                                        "ok" to false,
                                        "error" to (res.error ?: "status_failed")
                                    )
                                )
                            }
                        },
                        onFailure = {
                            result.success(mapOf("ok" to false, "error" to "network"))
                        }
                    )
                }
            }
            "redeem" -> {
                val code = call.argument<String>("code") ?: ""
                scope.launch {
                    val r = ApiClient.redeem(code, deviceId)
                    withContext(Dispatchers.Main) {
                        r.fold(
                            onSuccess = { res ->
                                if (res.ok) {
                                    prefs.premiumDaysLeft = res.daysLeft
                                    prefs.premiumExpiresAt = res.expiresAt ?: ""
                                    prefs.lastRedeemedCode = code
                                    result.success(
                                        mapOf(
                                            "ok" to true,
                                            "isPremium" to true,
                                            "daysLeft" to res.daysLeft,
                                            "expiresAt" to res.expiresAt
                                        )
                                    )
                                } else {
                                    result.success(
                                        mapOf(
                                            "ok" to false,
                                            "error" to (res.error ?: "redeem_failed"),
                                            "messageMy" to res.messageMy
                                        )
                                    )
                                }
                            },
                            onFailure = {
                                result.success(mapOf("ok" to false, "error" to "network"))
                            }
                        )
                    }
                }
            }
            "canConnect" -> {
                val name = call.argument<String>("name") ?: ""
                val server = resolveServer(name)
                if (server == null) {
                    result.success(mapOf("allowed" to false, "reason" to "server_config"))
                } else if (server.free && !repository.isPremium &&
                    VpnManager.freeRemainingSeconds() <= 0L
                ) {
                    result.success(mapOf("allowed" to false, "reason" to "free_limit"))
                } else {
                    result.success(mapOf("allowed" to true))
                }
            }
            "connect" -> {
                val name = call.argument<String>("name") ?: ""
                val server = resolveServer(name)
                if (server == null) {
                    result.success(mapOf("ok" to false, "error" to "server_config"))
                    return
                }
                if (server.link.isBlank()) {
                    result.success(mapOf("ok" to false, "error" to "server_config"))
                    return
                }
                if (DeviceSecurity.isRooted(appContext) || DeviceSecurity.isEmulator()) {
                    result.success(mapOf("ok" to false, "error" to "device_not_secure"))
                    return
                }
                if (server.free && !repository.isPremium &&
                    VpnManager.freeRemainingSeconds() <= 0L
                ) {
                    result.success(mapOf("ok" to false, "error" to "free_limit"))
                    return
                }
                val act = activity
                val prep = act?.let { VpnManager.prepareIntent(it) }
                if (prep != null && act != null) {
                    pendingServer = server
                    runCatching { act.startActivityForResult(prep, REQ_VPN_PERMISSION) }
                    result.success(mapOf("ok" to true, "permissionNeeded" to true))
                } else {
                    runCatching { VpnManager.start(appContext, server, prefs, repository) }
                    result.success(mapOf("ok" to true, "permissionNeeded" to false))
                }
            }
            "disconnect" -> {
                val act = activity
                if (act != null) {
                    runCatching { VpnManager.stop(act) }
                } else {
                    runCatching { VpnManager.stop(appContext) }
                }
                result.success(null)
            }
            "getVpnState" -> result.success(vpnStateSnapshot())
            "selectServer" -> {
                val name = call.argument<String>("name") ?: ""
                prefs.selectedServerName = name
                result.success(null)
            }
            "getSelectedServer" -> result.success(prefs.selectedServerName)
            "getCustomServers" -> {
                result.success(customStore.loadServers().map { customToMap(it) })
            }
            "addCustomKey" -> {
                val link = call.argument<String>("link") ?: ""
                val r = addCustomKey(link)
                result.success(r)
            }
            "removeCustomServer" -> {
                val id = call.argument<String>("id") ?: ""
                removeCustomServer(id)
                result.success(null)
            }
            "getSubscriptions" -> {
                result.success(customStore.loadSubscriptions().map { subToMap(it) })
            }
            "addSubscription" -> {
                val name = call.argument<String>("name") ?: ""
                val url = call.argument<String>("url") ?: ""
                scope.launch {
                    val r = addSubscription(name, url)
                    withContext(Dispatchers.Main) { result.success(r) }
                }
            }
            "refreshSubscription" -> {
                val id = call.argument<String>("id") ?: ""
                scope.launch {
                    val r = refreshSubscription(id)
                    withContext(Dispatchers.Main) { result.success(r) }
                }
            }
            "removeSubscription" -> {
                val id = call.argument<String>("id") ?: ""
                removeSubscription(id)
                result.success(null)
            }
            "testPing" -> scope.launch {
                val all = repository.servers +
                    customStore.loadServers().map { it.toServerInfo() }
                val map = PingTester.pingAll(all)
                withContext(Dispatchers.Main) { result.success(map) }
            }
            "getUsageHistory" -> {
                val snap = UsageHistory.observe(appContext).value
                result.success(
                    mapOf(
                        "todayDown" to snap.todayDown,
                        "todayUp" to snap.todayUp,
                        "monthDown" to snap.monthDown,
                        "monthUp" to snap.monthUp,
                        "last7" to snap.recentDays.map {
                            mapOf("date" to it.date, "down" to it.downBytes, "up" to it.upBytes)
                        }
                    )
                )
            }
            "dismissFreeLimit" -> {
                VpnManager.clearFreeLimitReached()
                result.success(null)
            }
            "getUpdateInfo" -> result.success(mapOf("available" to false))
            "getAppVersion" -> result.success(
                mapOf(
                    "versionCode" to BuildConfig.VERSION_CODE,
                    "versionName" to BuildConfig.VERSION_NAME
                )
            )
            "prepareVpnPermission" -> {
                val act = activity
                val prep = act?.let { VpnManager.prepareIntent(it) }
                if (prep != null && act != null) {
                    pendingPermissionResult = result
                    runCatching { act.startActivityForResult(prep, REQ_VPN_PERMISSION_FIRST_LAUNCH) }
                } else {
                    result.success(mapOf("needed" to false, "granted" to true))
                }
            }
            "requestNotificationPermission" -> {
                val act = activity
                if (act != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                    ContextCompat.checkSelfPermission(act, Manifest.permission.POST_NOTIFICATIONS) !=
                    PackageManager.PERMISSION_GRANTED
                ) {
                    runCatching {
                        ActivityCompat.requestPermissions(
                            act,
                            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                            REQ_NOTIFICATION_PERMISSION
                        )
                    }
                }
                result.success(null)
            }
            "canRequestPackageInstalls" -> {
                val can = try {
                    Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                        appContext.packageManager.canRequestPackageInstalls()
                } catch (_: Exception) {
                    true
                }
                result.success(can)
            }
            "openInstallAppsSettings" -> {
                runCatching {
                    val intent = Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:${appContext.packageName}")
                    ).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
                    appContext.startActivity(intent)
                }
                result.success(null)
            }
            "firstLaunchDone" -> {
                val p = appContext.getSharedPreferences("aio_hub_first_launch", Context.MODE_PRIVATE)
                result.success(p.getBoolean("permissions_asked", false))
            }
            "markFirstLaunchDone" -> {
                val p = appContext.getSharedPreferences("aio_hub_first_launch", Context.MODE_PRIVATE)
                p.edit().putBoolean("permissions_asked", true).apply()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    // ---- helpers ------------------------------------------------------

    private fun prefsMap(): Map<String, Any?> = mapOf(
        "language" to prefs.language,
        "theme" to prefs.theme,
        "themeColor" to prefs.themeColor,
        "autoConnect" to prefs.autoConnect,
        "killSwitch" to prefs.killSwitch,
        "customDns" to prefs.customDns,
        "splitTunnelApps" to prefs.splitTunnelApps,
        "selectedServerName" to prefs.selectedServerName,
        "premiumDaysLeft" to prefs.premiumDaysLeft,
        "premiumExpiresAt" to prefs.premiumExpiresAt,
        "lastRedeemedCode" to prefs.lastRedeemedCode,
        "favoriteServers" to prefs.favoriteServers
    )

    /** Server map for Dart — the LINK is deliberately never included. */
    private fun serverToMap(s: ServerInfo): Map<String, Any?> = mapOf(
        "name" to s.name,
        "country" to s.country,
        "protocol" to s.protocol,
        "free" to s.free,
        "locked" to s.locked
    )

    private fun customToMap(s: CustomServer): Map<String, Any?> = mapOf(
        "id" to s.id,
        "name" to s.name,
        "source" to s.source,
        "subId" to s.subId
    )

    private fun subToMap(s: Subscription): Map<String, Any?> = mapOf(
        "id" to s.id,
        "name" to s.name,
        "url" to s.url,
        "lastRefresh" to s.lastRefresh,
        "usage" to mapOf(
            "upload" to s.usage.upload,
            "download" to s.usage.download,
            "total" to s.usage.total,
            "expire" to s.usage.expire
        )
    )

    /** Resolve a server by name: custom first, then the feed list, then the free server (Connect fallback). */
    private fun resolveServer(name: String): ServerInfo? {
        if (name.isNotBlank()) {
            customStore.loadServers().firstOrNull { it.name == name }?.toServerInfo()?.let { return it }
            repository.findByName(name)?.let { return it }
        }
        return repository.freeServer()
    }

    private fun todayDateString(): String =
        SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())

    private fun protocolLabel(link: String): String = when {
        link.startsWith("vless://") -> "VLESS"
        link.startsWith("vmess://") -> "VMess"
        link.startsWith("ss://") -> "SS"
        link.startsWith("trojan://") || link.startsWith("vtrojan://") -> "Trojan"
        link.startsWith("hysteria2://") || link.startsWith("hy2://") -> "Hysteria2"
        link.startsWith("socks://") || link.startsWith("socks5://") -> "SOCKS"
        link.startsWith("http://") -> "HTTP"
        else -> ""
    }

    private fun uniqueCustomName(base: String, existing: List<CustomServer>): String {
        val taken = existing.map { it.name }.toSet()
        if (!taken.contains(base)) return base
        var n = 2
        while (taken.contains("$base $n")) n++
        return "$base $n"
    }

    /** Port of MainViewModel.addCustomKey. Returns {ok, error?, name?}. */
    private fun addCustomKey(link: String): Map<String, Any?> {
        val raw = link.trim()
        if (raw.isBlank()) return mapOf("ok" to false, "error" to "empty_key")
        if (ServerLinkParser.isUnsupportedProtocol(raw)) {
            return mapOf("ok" to false, "error" to "unsupported_key")
        }
        ServerLinkParser.parse(raw) ?: return mapOf("ok" to false, "error" to "invalid_key")
        val current = customStore.loadServers()
        if (current.any { it.link == raw }) {
            return mapOf("ok" to false, "error" to "key_already_added")
        }
        val name = uniqueCustomName(linkDisplayName(raw, protocolLabel(raw)), current)
        val created = CustomServer(name = name, link = raw, source = "manual")
        customStore.saveServers(current + created)
        scope.launch {
            runCatching { ApiClient.reportKey(deviceId, name, "key", raw) }
        }
        return mapOf("ok" to true, "name" to name)
    }

    /** Port of MainViewModel.removeCustomServer. */
    private fun removeCustomServer(id: String) {
        val current = customStore.loadServers()
        val item = current.firstOrNull { it.id == id } ?: return
        customStore.saveServers(current.filter { it.id != id })
        val favs = prefs.favoriteServers.split(",").map { it.trim() }
            .filter { it.isNotEmpty() }.toMutableSet()
        if (favs.remove(item.name)) {
            prefs.favoriteServers = favs.joinToString(",")
        }
        if (prefs.selectedServerName == item.name) {
            prefs.selectedServerName = ""
        }
    }

    /** Port of MainViewModel.importSubscriptionServers. */
    private fun importSubscriptionServers(sub: Subscription, links: List<String>) {
        val current = customStore.loadServers()
        val kept = current.filter { it.subId != sub.id }
        val old = current.filter { it.subId == sub.id }
        val fresh = mutableListOf<CustomServer>()
        for (link in links) {
            if (ServerLinkParser.parse(link) == null) continue
            if (kept.any { it.link == link }) continue
            if (fresh.any { it.link == link }) continue
            val existing = old.firstOrNull { it.link == link }
            if (existing != null) {
                fresh += existing
            } else {
                val taken = (kept + fresh + old).map { it.name }.toSet()
                var name = linkDisplayName(link, protocolLabel(link))
                if (taken.contains(name)) {
                    var n = 2
                    while (taken.contains("$name $n")) n++
                    name = "$name $n"
                }
                fresh += CustomServer(name = name, link = link, source = "sub", subId = sub.id)
            }
        }
        customStore.saveServers(kept + fresh)
    }

    /** Port of MainViewModel.addSubscription. */
    private suspend fun addSubscription(name: String, url: String): Map<String, Any?> {
        val cleanUrl = url.trim()
        if (!cleanUrl.startsWith("https://")) {
            return mapOf("ok" to false, "error" to "invalid_sub_url")
        }
        val result = SubscriptionClient.fetch(cleanUrl)
        return result.fold(
            onSuccess = { fetched ->
                val links = parseSubscriptionBody(fetched.body)
                if (links.isEmpty()) {
                    mapOf("ok" to false, "error" to "sub_empty")
                } else {
                    val subs = customStore.loadSubscriptions()
                    val existing = subs.firstOrNull { it.url == cleanUrl }
                    val displayName = name.trim().ifBlank {
                        fetched.profileTitle
                            ?: try {
                                java.net.URI(cleanUrl).host ?: cleanUrl
                            } catch (_: Exception) {
                                cleanUrl
                            }
                    }
                    val sub = (existing ?: Subscription(name = displayName, url = cleanUrl))
                        .copy(
                            name = if (name.trim().isNotBlank()) name.trim()
                            else (existing?.name ?: displayName),
                            lastRefresh = System.currentTimeMillis(),
                            usage = fetched.usage ?: (existing?.usage
                                ?: com.aiohub.psm.vpn.data.SubUsage())
                        )
                    customStore.saveSubscriptions(subs.filter { it.id != sub.id } + sub)
                    importSubscriptionServers(sub, links)
                    if (existing == null) {
                        scope.launch {
                            runCatching { ApiClient.reportKey(deviceId, sub.name, "sub", cleanUrl) }
                        }
                    }
                    mapOf("ok" to true, "sub" to subToMap(sub))
                }
            },
            onFailure = { mapOf("ok" to false, "error" to "sub_failed") }
        )
    }

    /** Port of MainViewModel.refreshSubscription. */
    private suspend fun refreshSubscription(id: String): Map<String, Any?> {
        val sub = customStore.loadSubscriptions().firstOrNull { it.id == id }
            ?: return mapOf("ok" to false, "error" to "sub_failed")
        val result = SubscriptionClient.fetch(sub.url)
        return result.fold(
            onSuccess = { fetched ->
                val links = parseSubscriptionBody(fetched.body)
                if (links.isEmpty()) {
                    mapOf("ok" to false, "error" to "sub_empty")
                } else {
                    val subs = customStore.loadSubscriptions()
                    customStore.saveSubscriptions(
                        subs.map {
                            if (it.id == sub.id) it.copy(
                                lastRefresh = System.currentTimeMillis(),
                                usage = fetched.usage ?: it.usage
                            ) else it
                        }
                    )
                    importSubscriptionServers(sub, links)
                    mapOf("ok" to true)
                }
            },
            onFailure = { mapOf("ok" to false, "error" to "sub_failed") }
        )
    }

    /** Port of MainViewModel.removeSubscription. */
    private fun removeSubscription(id: String) {
        val current = customStore.loadServers()
        val names = current.filter { it.subId == id }.map { it.name }
        customStore.saveServers(current.filter { it.subId != id })
        customStore.saveSubscriptions(
            customStore.loadSubscriptions().filter { it.id != id }
        )
        val favs = prefs.favoriteServers.split(",").map { it.trim() }
            .filter { it.isNotEmpty() }.toMutableSet()
        if (favs.removeAll(names.toSet())) {
            prefs.favoriteServers = favs.joinToString(",")
        }
        if (names.contains(prefs.selectedServerName)) {
            prefs.selectedServerName = ""
        }
    }
}
