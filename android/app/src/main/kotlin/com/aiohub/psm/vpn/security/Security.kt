package com.aiohub.psm.vpn.security

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import com.aiohub.psm.vpn.util.AppLog
import com.google.android.play.core.integrity.IntegrityManagerFactory
import com.google.android.play.core.integrity.IntegrityTokenRequest
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.CertificatePinner
import java.io.File
import kotlin.coroutines.resume

// =====================================================================
// Security configuration.
//
// Honest note: no app is 100% uncrackable. What this app does is make
// extraction pointless — the valuable secrets (server links, feed URL,
// tokens) never live on the device at all. These checks raise the bar
// for tampering and for traffic interception.
// =====================================================================

object SecurityConfig {
    /**
     * SHA-256 pins for the Backend host (SPKI pins, "sha256/<base64>").
     *
     * The pin is the Cloudflare edge intermediate that issues the
     * Backend's leaf certificate, NOT the leaf itself:
     *   Google Trust Services "WE1" (issuer: GTS Root R4),
     *   valid Dec 2023 – Feb 2029.
     * Verified 2026-11-09 from the live chain (SSL Labs scan of the
     * Backend host) and the actual WE1 certificate (crt.sh) — the
     * SPKI hash was computed from the real certificate's public key,
     * and the same pin came back from both cross-signed copies of WE1.
     *
     * Why the intermediate and not the leaf: Cloudflare rotates the
     * leaf certificate (and its key) every ~90 days, which would break
     * a leaf pin. The intermediate is stable until 2029, so the pin
     * survives leaf rotations. A forged certificate from a
     * user-installed CA (MITM proxy) is signed by a different CA, so
     * it never matches this pin and the connection is refused.
     *
     * Why no root pin: the server does not send the root certificate
     * in the TLS handshake (only leaf + intermediate), so a root pin
     * would never match and is useless.
     *
     * If Cloudflare ever changes intermediates (rare), the app will
     * refuse the Backend until this pin is updated — that is the
     * intended fail-closed behaviour. Update the pin from the live
     * chain (SSL Labs / crt.sh) and ship a new APK.
     */
    val CERT_PINS: List<String> = listOf(
        "sha256/kIdp6NNEd8wsugYyyIYFsi1ylMCED3hZbSR8ZFsa/A4="
    )

    const val BACKEND_HOST = "aio-hub-psm-backend.thantzinmyothant.workers.dev"

    fun certificatePinner(): CertificatePinner? {
        if (CERT_PINS.isEmpty()) return null
        val builder = CertificatePinner.Builder()
        CERT_PINS.forEach { builder.add(BACKEND_HOST, it) }
        return builder.build()
    }

    /**
     * Google Cloud project number for Play Integrity. 0 = disabled.
     * Set it only if the app is distributed through Google Play with
     * Integrity API enabled; sideloaded installs skip the check.
     */
    const val PLAY_CLOUD_PROJECT_NUMBER: Long = 0L
}

object DeviceSecurity {
    /** Refuse VPN on rooted devices (see VpnManager). Best-effort checks. */
    const val BLOCK_ON_ROOT = true

    fun isRooted(context: Context): Boolean {
        if (!BLOCK_ON_ROOT) return false
        // test-keys build
        if (Build.TAGS?.contains("test-keys") == true) return true
        // su binary in common locations
        val suPaths = listOf(
            "/system/bin/su", "/system/xbin/su", "/sbin/su",
            "/system/sd/xbin/su", "/data/local/xbin/su", "/data/local/bin/su"
        )
        if (suPaths.any { File(it).exists() }) return true
        // Known root-management apps
        val rootApps = listOf(
            "com.topjohnwu.magisk", "eu.chainfire.supersu", "com.koushikdutta.superuser",
            "com.thirdparty.superuser", "com.yellowes.su"
        )
        val pm = context.packageManager
        if (rootApps.any { pkg ->
                try {
                    pm.getPackageInfo(pkg, 0); true
                } catch (_: PackageManager.NameNotFoundException) {
                    false
                }
            }) return true
        return false
    }

    fun isEmulator(): Boolean {
        return (Build.FINGERPRINT?.startsWith("generic") == true) ||
            (Build.FINGERPRINT?.startsWith("unknown") == true) ||
            (Build.MODEL?.contains("google_sdk") == true) ||
            (Build.MODEL?.contains("Emulator") == true) ||
            (Build.MODEL?.contains("Android SDK built for x86") == true) ||
            (Build.MANUFACTURER?.contains("Genymotion") == true) ||
            (Build.BRAND?.startsWith("generic") == true && Build.DEVICE?.startsWith("generic") == true)
    }
}

object IntegrityCheck {
    /**
     * Best-effort Play Integrity token request. Returns the token, or
     * null when Integrity is unavailable / not configured. Never blocks
     * the user on failure — the server-side redeem rules are the real
     * enforcement; this is only an extra signal.
     */
    suspend fun requestToken(context: Context): String? {
        if (SecurityConfig.PLAY_CLOUD_PROJECT_NUMBER == 0L) return null
        return try {
            suspendCancellableCoroutine { cont ->
                val manager = IntegrityManagerFactory.create(context)
                val request = IntegrityTokenRequest.builder()
                    .setCloudProjectNumber(SecurityConfig.PLAY_CLOUD_PROJECT_NUMBER)
                    .build()
                manager.requestIntegrityToken(request)
                    .addOnSuccessListener { cont.resume(it.token()) }
                    .addOnFailureListener { e ->
                        AppLog.e("Integrity", "token failed", e)
                        cont.resume(null)
                    }
            }
        } catch (e: Exception) {
            AppLog.e("Integrity", "token error", e)
            null
        }
    }
}
