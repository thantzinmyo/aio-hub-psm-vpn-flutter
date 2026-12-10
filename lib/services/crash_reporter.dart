// CrashReporter — Dart port of the crash UI in CrashActivity.kt.
//
// The Kotlin side was a native crash-screen Activity in its own
// ":crash" process: it showed the stack trace and a "Copy crash
// report" button. That Activity is deleted; Dart errors are caught
// here (FlutterError.onError + PlatformDispatcher.onError) and the
// trace is handed to AppState, which swaps the app body for the
// Dart crash screen (lib/screens/crash_screen.dart) with the same
// trace + copy button.
//
// LIMIT (honest): this only catches DART / Flutter errors. A native
// crash — the libv2ray Go core calling os.Exit(1), a JNI fault —
// cannot be caught from Dart; the process just dies. The native
// handler in AioHubFlutterApp still writes the trace to
// aiohub-crash.txt before the process exits, so a native crash is
// still diagnosable from the file.

import 'package:flutter/foundation.dart';

class CrashReporter {
  /// Install the Dart error handlers. [onCrash] receives the full
  /// trace string; AppState stores it and shows the crash screen.
  static void install(void Function(String trace) onCrash) {
    FlutterError.onError = (details) {
      final trace = _formatFlutterError(details);
      FlutterError.presentError(details);
      onCrash(trace);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      final trace = _formatAsyncError(error, stack);
      onCrash(trace);
      return true;
    };
  }

  static String _formatFlutterError(FlutterErrorDetails details) {
    final buf = StringBuffer();
    buf.writeln(details.exceptionAsString());
    if (details.stack != null) {
      buf.writeln(details.stack.toString());
    }
    return buf.toString();
  }

  static String _formatAsyncError(Object error, StackTrace stack) {
    return '$error\n$stack';
  }
}
