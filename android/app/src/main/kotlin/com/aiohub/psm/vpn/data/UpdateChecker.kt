package com.aiohub.psm.vpn.data

import com.google.gson.annotations.SerializedName

/**
 * In-app update check (v1.1.0).
 *
 * The update manifest (update.json) is fetched ONLY through the
 * Backend (/v1/update), which fetches it server-side from the
 * repo. There is deliberately NO direct GitHub fallback any more:
 * the fallback used an unpinned client, so whoever could MITM it
 * (or push to the repo) controlled apkUrl and forceUpdate — and a
 * forced update blocks the whole app until the user installs.
 * The Backend host is reachable from the phone in both states
 * (VPN on/off), so the check goes through the pinned Backend
 * client only. When the Backend does not answer, the check fails
 * silently and the app simply continues — an update check never
 * blocks the app by itself. Only a successful check that finds a
 * newer version with `forceUpdate: true` blocks the UI.
 *
 * The APK itself is verified against the SHA-256 published in
 * update.json ("sha256") before the installer is launched (see
 * MainActivity / UpdateDownloadReceiver). Releases must publish
 * the hash: sha256sum the signed release APK and put it in
 * update.json next to apkUrl. When the field is absent (releases
 * before hash publishing), the download proceeds unverified and a
 * warning is logged — the hash is enforced from the first release
 * that publishes it.
 */
object UpdateChecker {

    data class UpdateInfo(
        @SerializedName("versionCode") val versionCode: Int = 0,
        @SerializedName("versionName") val versionName: String = "",
        @SerializedName("apkUrl") val apkUrl: String = "",
        @SerializedName("forceUpdate") val forceUpdate: Boolean = false,
        /** "What's new" lines (v1.3.1), shown in the update dialog — a JSON array in update.json. */
        @SerializedName("notes") val notes: List<String> = emptyList(),
        /**
         * SHA-256 (lowercase hex) of the release APK, published in
         * update.json by the release process. The installer is only
         * launched when the downloaded file matches this hash.
         * Empty when the release predates hash publishing.
         */
        @SerializedName("sha256") val sha256: String = ""
    )

    /** Result of a detailed check, so a manual check can tell the user
     *  "you are up to date" vs "the check failed" (v1.3.3). */
    sealed interface UpdateCheckResult {
        data class Available(val info: UpdateInfo) : UpdateCheckResult
        data object UpToDate : UpdateCheckResult
        data object Failed : UpdateCheckResult
    }

    /** Returns the update info only when a NEWER version exists. */
    suspend fun check(currentVersionCode: Int): UpdateInfo? =
        when (val result = checkDetailed(currentVersionCode)) {
            is UpdateCheckResult.Available -> result.info
            else -> null
        }

    /**
     * Full check result; see [UpdateCheckResult]. Backend only —
     * no direct GitHub fallback (see the class doc).
     */
    suspend fun checkDetailed(currentVersionCode: Int): UpdateCheckResult {
        val info = runCatching { ApiClient.getUpdateInfo() }.getOrNull()
            ?: return UpdateCheckResult.Failed
        return if (info.versionCode > currentVersionCode &&
            info.versionName.isNotBlank() && info.apkUrl.isNotBlank()
        ) {
            UpdateCheckResult.Available(info)
        } else {
            UpdateCheckResult.UpToDate
        }
    }
}
