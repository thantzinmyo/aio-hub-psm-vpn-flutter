// CrashScreen — Dart crash screen (port of CrashActivity.kt).
//
// Shown by AppShell when AppState.crashTrace is set (a Dart /
// Flutter error was caught by CrashReporter). Shows the trace and
// a "Copy crash report" button, like the old native Activity did.
// The app stays usable underneath: closing the screen returns to
// Home. A native crash (Go core, JNI) cannot reach this screen —
// see CrashReporter.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../l10n/strings.dart';

class CrashScreen extends StatelessWidget {
  const CrashScreen({
    super.key,
    required this.state,
    required this.trace,
    required this.onClose,
  });

  final AppState state;
  final String trace;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppStrings.t(state, 'crash_title'),
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            AppStrings.t(state, 'crash_message'),
            style: TextStyle(
              color: scheme.onSurface.withOpacity(0.75),
            ),
          ),
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: scheme.outline.withOpacity(0.4)),
            ),
            child: SelectableText(
              trace,
              style: const TextStyle(fontSize: 12),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: ElevatedButton(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: trace));
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            AppStrings.t(state, 'copied'),
                          ),
                        ),
                      );
                    },
                    child: Text(
                      AppStrings.t(state, 'copy_crash_report'),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: OutlinedButton(
                    onPressed: onClose,
                    child: Text(AppStrings.t(state, 'close')),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
