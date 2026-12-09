package com.aiohub.psm.vpn.util

import android.content.Context
import android.util.Log
import com.aiohub.psm.vpn.BuildConfig

/**
 * Logging that is silent in release builds.
 *
 * SECURITY: never log redeem codes, server links, UUIDs/passwords or
 * full server configs — not even in debug. Callers must only log
 * coarse events ("redeem ok", "connect failed: <error code>").
 */
object AppLog {
    private const val TAG = "AIOHUB"

    fun init(@Suppress("UNUSED_PARAMETER") context: Context) {
        // Reserved for future crash-reporting setup. Intentionally empty.
    }

    fun d(tag: String, message: String) {
        if (BuildConfig.DEBUG) Log.d(TAG, "[$tag] $message")
    }

    fun e(tag: String, message: String, throwable: Throwable? = null) {
        if (BuildConfig.DEBUG) Log.e(TAG, "[$tag] $message", throwable)
    }
}
