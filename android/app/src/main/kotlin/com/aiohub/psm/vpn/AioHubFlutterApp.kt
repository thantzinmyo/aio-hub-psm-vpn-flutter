package com.aiohub.psm.vpn

import android.app.Application
import android.util.Log
import com.aiohub.psm.vpn.util.AppLog
import java.io.File

/**
 * AIO HUB PSM (Flutter port) — Application entry point.
 *
 * Same startup as the Kotlin app (AioHubApp): crash handler first,
 * then the v1.4.9 Connect-crash fix — GeoAssets.ensure() copies
 * geoip.dat + geosite.dat from APK assets into filesDir BEFORE any
 * core use, and go.Seq.setContext() registers the JVM with gomobile
 * as belt-and-braces — then the notification channels and the
 * VpnManager usage counters.
 *
 * The crash handler only WRITES the trace to aiohub-crash.txt now:
 * the native crash-screen Activity (CrashActivity) is deleted —
 * Dart errors show the Dart crash screen instead
 * (CrashReporter / CrashScreen), and a native crash cannot show
 * any UI. The premium-reminder channel is created by the Dart
 * PremiumReminder (flutter_local_notifications) instead.
 */
class AioHubFlutterApp : Application() {

    override fun onCreate() {
        super.onCreate()
        installCrashHandler()
        AppLog.init(this)
        com.aiohub.psm.vpn.vpn.GeoAssets.ensure(this)
        try {
            go.Seq.setContext(this)
        } catch (t: Throwable) {
            AppLog.e("AioHubFlutterApp", "go.Seq.setContext failed", t)
        }
        com.aiohub.psm.vpn.data.UpdateDownloadReceiver.createChannel(this)
        com.aiohub.psm.vpn.vpn.VpnManager.initUsage(this)
        AppLog.d("AioHubFlutterApp", "AIO HUB PSM (Flutter) started")
    }

    private fun installCrashHandler() {
        val defaultHandler = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
            val trace = try {
                Log.getStackTraceString(throwable)
            } catch (_: Exception) {
                throwable.toString()
            }
            // Write the trace for diagnosis, then let the default
            // handler kill the process. There is no crash-screen
            // Activity any more (CrashActivity deleted — Dart
            // errors show the Dart crash screen instead, and a
            // native crash cannot show any UI).
            try {
                val dir = getExternalFilesDir(null) ?: filesDir
                File(dir, "aiohub-crash.txt").writeText(trace)
            } catch (_: Exception) {
            }
            defaultHandler?.uncaughtException(thread, throwable)
        }
    }
}
