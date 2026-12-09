package com.aiohub.psm.vpn.data

import android.app.DownloadManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import com.aiohub.psm.vpn.R
import com.aiohub.psm.vpn.util.AppLog

/**
 * In-app update download completion (v1.1.2).
 *
 * This receiver is registered in the MANIFEST (not dynamically in
 * MainActivity) so it still runs when the update APK finishes
 * downloading while the app is in the background or the Activity
 * was destroyed — that was the v1.1.0 bug: the dynamic receiver was
 * unregistered in onDestroy, so if the user left the app during the
 * 60 MB download, nothing ever launched the installer.
 *
 * What it does when OUR download completes:
 * 1. Posts a "Tap to install" notification. This is the reliable
 *    path: tapping a notification is a user gesture, so it is NOT
 *    blocked by Android 10+'s background-activity-launch restriction
 *    (which silently drops a plain startActivity from a background
 *    receiver — the other half of the v1.1.0 bug).
 * 2. Best-effort: also tries a direct startActivity (works when the
 *    app happens to be in the foreground).
 *
 * The MainActivity's own progress poll is the primary path while the
 * app is open (it launches the installer directly from the
 * foreground); this receiver is the fallback for when it is not.
 * Either way the installer is launched from the file URI
 * DownloadManager returns — no FileProvider setup is needed.
 *
 * The download id is matched against PreferencesStore
 * (updateDownloadId), written when the download is enqueued, so
 * other downloads (e.g. a crash log) never trigger an install.
 */
class UpdateDownloadReceiver : BroadcastReceiver() {

    companion object {
        const val CHANNEL_ID = "aiohub_updates"
        const val NOTIF_ID = 1001

        /** The installer Intent for a downloaded APK file URI. */
        fun installIntent(context: Context, uri: Uri): Intent =
            Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_ACTIVITY_NEW_TASK
                )
            }

        /**
         * Verify a downloaded APK against the expected SHA-256
         * (lowercase hex, from update.json via the Backend).
         * Returns true when there is nothing to check (empty
         * expected hash — releases before hash publishing) or when
         * the file matches. False on mismatch or when the file
         * cannot be read: the installer must NOT be launched then.
         * The expected hash itself is never logged.
         */
        fun verifyApkHash(context: Context, uri: Uri, expectedHex: String): Boolean {
            val expected = expectedHex.trim().lowercase()
            if (expected.isBlank()) {
                AppLog.e("UpdateReceiver", "no sha256 published for this update — installing unverified")
                return true
            }
            return try {
                val digest = java.security.MessageDigest.getInstance("SHA-256")
                context.contentResolver.openInputStream(uri)?.use { input ->
                    val buf = ByteArray(64 * 1024)
                    var n: Int
                    while (input.read(buf).also { n = it } != -1) digest.update(buf, 0, n)
                } ?: return false
                val actual = digest.digest().joinToString("") { "%02x".format(it) }
                if (actual == expected) {
                    true
                } else {
                    AppLog.e("UpdateReceiver", "update APK sha256 mismatch — refusing to install")
                    false
                }
            } catch (e: Exception) {
                AppLog.e("UpdateReceiver", "could not verify update APK hash", e)
                false
            }
        }

        fun createChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE)
                as NotificationManager
            if (nm.getNotificationChannel(CHANNEL_ID) != null) return
            nm.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    "App updates",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "AIO HUB PSM app update is ready to install"
                }
            )
        }

        /** Dismiss the "tap to install" notification (called by MainActivity when it launches the installer itself). */
        fun cancelReadyNotification(context: Context) {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE)
                as NotificationManager
            runCatching { nm.cancel(NOTIF_ID) }
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != DownloadManager.ACTION_DOWNLOAD_COMPLETE) return
        val id = intent.getLongExtra(DownloadManager.EXTRA_DOWNLOAD_ID, -1L)
        val prefs = PreferencesStore(context.applicationContext)
        if (id == -1L || id != prefs.updateDownloadId) return
        val dm = context.getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
        // Only act on a successful download.
        val query = DownloadManager.Query().setFilterById(id)
        val statusOk = runCatching {
            dm.query(query)?.use { cursor ->
                cursor.moveToFirst() &&
                    cursor.getInt(
                        cursor.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS)
                    ) == DownloadManager.STATUS_SUCCESSFUL
            } ?: false
        }.getOrDefault(false)
        if (!statusOk) {
            AppLog.d("UpdateReceiver", "download $id did not succeed, ignoring")
            return
        }
        val uri = dm.getUriForDownloadedFile(id) ?: return
        // Refuse to install a download whose hash does not match
        // update.json (or that cannot be read): delete it and clear
        // the stored id so it cannot be retried into an install.
        if (!verifyApkHash(context, uri, prefs.updateDownloadSha256)) {
            runCatching { dm.remove(id) }
            prefs.updateDownloadId = -1L
            prefs.updateDownloadSha256 = ""
            return
        }
        postReadyNotification(context, uri, prefs.updateDownloadVersion)
        // Best effort direct launch (works when the app is foreground).
        runCatching { context.startActivity(installIntent(context, uri)) }
            .onFailure { AppLog.d("UpdateReceiver", "direct install launch blocked (background), notification posted") }
    }

    private fun postReadyNotification(context: Context, uri: Uri, versionName: String) {
        createChannel(context)
        val install = installIntent(context, uri)
        val pending = PendingIntent.getActivity(
            context, 0, install,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val notification = Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle(context.getString(R.string.update_ready_title))
            .setContentText(
                context.getString(R.string.update_ready_text, versionName)
            )
            .setContentIntent(pending)
            .setAutoCancel(true)
            .build()
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as NotificationManager
        runCatching { nm.notify(NOTIF_ID, notification) }
            .onFailure { AppLog.e("UpdateReceiver", "could not post ready notification", it) }
    }
}
