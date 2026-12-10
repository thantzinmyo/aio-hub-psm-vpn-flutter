// AppLog — Dart-side logging (port of util/AppLog.kt).
//
// Silent in release builds (kDebugMode only), same as the Kotlin
// side. SECURITY: never log redeem codes, server links, UUIDs /
// passwords or full server configs — not even in debug. Callers
// log coarse events only ("redeem ok", "status failed").

import 'package:flutter/foundation.dart';

class AppLog {
  static const String _tag = 'AIOHUB';

  static void d(String tag, String message) {
    if (kDebugMode) {
      debugPrint('$_tag [$tag] $message');
    }
  }

  static void e(String tag, String message, [Object? error]) {
    if (kDebugMode) {
      debugPrint('$_tag [$tag] $message${error == null ? '' : ': $error'}');
    }
  }
}
