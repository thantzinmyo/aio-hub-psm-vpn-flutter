// UpdateChecker — Dart port of data/UpdateChecker.kt.
//
// The update manifest (update.json) is fetched ONLY through the
// Backend (/v1/update), which fetches it server-side from the
// repo. There is deliberately NO direct GitHub fallback: the
// fallback used an unpinned client, so whoever could MITM it (or
// push to the repo) controlled apkUrl and forceUpdate — and a
// forced update blocks the whole app until the user installs.
// The Backend host is reachable from the phone in both states
// (VPN on/off), so the check goes through the Backend only. When
// the Backend does not answer, the check fails silently and the app
// simply continues — an update check never blocks the app by
// itself. Only a successful check that finds a newer version with
// `forceUpdate: true` blocks the UI.
//
// The APK itself is verified against the SHA-256 published in
// update.json ("sha256") before the installer is launched (see
// UpdateDownloadReceiver, native). Releases must publish the hash.
//
// DISABLED in this test build: the Flutter port has no published
// update.json yet, and the Backend serves the KOTLIN v1.5.0
// manifest (versionCode 36) — offering it to this test build
// (versionCode 1) would be wrong. AppState keeps the check gated
// off until the Flutter release + update.json exist.

import 'api_client.dart';

/// Result of a detailed check, so a manual check can tell the user
/// "you are up to date" vs "the check failed" (v1.3.3).
sealed class UpdateCheckResult {
  const UpdateCheckResult();
}

class UpdateAvailable extends UpdateCheckResult {
  const UpdateAvailable(this.info);
  final UpdateInfo info;
}

class UpdateUpToDate extends UpdateCheckResult {
  const UpdateUpToDate();
}

class UpdateFailed extends UpdateCheckResult {
  const UpdateFailed();
}

class UpdateChecker {
  UpdateChecker(this._api);

  final ApiClient _api;

  /// Returns the update info only when a NEWER version exists.
  Future<UpdateInfo?> check(int currentVersionCode) async {
    final result = await checkDetailed(currentVersionCode);
    return result is UpdateAvailable ? result.info : null;
  }

  /// Full check result; see [UpdateCheckResult]. Backend only —
  /// no direct GitHub fallback (see the file header).
  Future<UpdateCheckResult> checkDetailed(
    int currentVersionCode,
  ) async {
    final info = await _api.getUpdateInfo();
    if (info == null) return const UpdateFailed();
    if (info.versionCode > currentVersionCode &&
        info.versionName.isNotEmpty &&
        info.apkUrl.isNotEmpty) {
      return UpdateAvailable(info);
    }
    return const UpdateUpToDate();
  }
}
