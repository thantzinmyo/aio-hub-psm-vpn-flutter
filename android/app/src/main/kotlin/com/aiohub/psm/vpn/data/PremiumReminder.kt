package com.aiohub.psm.vpn.data

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import com.aiohub.psm.vpn.R
import com.aiohub.psm.vpn.TelegramLinks

/**
 * Premium-expiry reminder (v1.2.0): posts a notification when the
 * user's Premium is about to run out (3 days or less left). Tapping
 * it opens the Admin's Telegram chat so the user can renew (buy a new
 * code) — the renewal path is Admin, not the app. The caller (the
 * ViewModel) only fires this at most once a day, so the user is not
 * spammed every time the app opens.
 */
object PremiumReminder {
    private const val CHANNEL_ID = "aiohub_premium"
    private const val NOTIF_ID = 2001

    fun createChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            context.getString(R.string.premium_reminder_title),
            NotificationManager.IMPORTANCE_DEFAULT
        ).apply {
            description = context.getString(R.string.premium_renew_msg)
        }
        nm.createNotificationChannel(channel)
    }

    fun notifyExpiring(context: Context, daysLeft: Int) {
        createChannel(context)
        val body = if (daysLeft <= 0) {
            context.getString(R.string.premium_reminder_body_today)
        } else {
            context.getString(R.string.premium_reminder_body, daysLeft)
        }
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(TelegramLinks.ADMIN)).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val pending = PendingIntent.getActivity(
            context, 0, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val notification = Notification.Builder(context, CHANNEL_ID)
            .setContentTitle(context.getString(R.string.premium_reminder_title))
            .setContentText(body)
            .setSmallIcon(android.R.drawable.stat_sys_warning)
            .setContentIntent(pending)
            .setAutoCancel(true)
            .build()
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(NOTIF_ID, notification)
    }
}
