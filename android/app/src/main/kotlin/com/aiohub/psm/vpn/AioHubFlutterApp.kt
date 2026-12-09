package com.aiohub.psm.vpn

import android.app.Activity
import android.app.Application
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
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
        com.aiohub.psm.vpn.data.PremiumReminder.createChannel(this)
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
            try {
                val dir = getExternalFilesDir(null) ?: filesDir
                File(dir, "aiohub-crash.txt").writeText(trace)
            } catch (_: Exception) {
            }
            try {
                val intent = Intent(this, CrashActivity::class.java).apply {
                    addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_CLEAR_TASK
                    )
                    putExtra(CrashActivity.EXTRA_CRASH, trace)
                }
                startActivity(intent)
            } catch (_: Exception) {
            }
            defaultHandler?.uncaughtException(thread, throwable)
        }
    }
}
