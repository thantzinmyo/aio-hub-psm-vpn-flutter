// Split Tunnel sub-screen (Screens2.kt PrivacySettingsScreen):
// per-app picker — list installed apps with checkboxes
// (ui/AppPicker.kt).
//
// KNOWN GAP: the native side exposes installed apps via a plugin
// method that is NOT in CONTRACT.md, so the app picker cannot be
// built here. This screen keeps the text field for package names
// (comma-separated, same `splitTunnelApps` pref the service reads)
// plus a note explaining the picker is unavailable, and the
// "Choose apps" button is disabled. DO NOT invent a MethodChannel
// method to fill this gap — the native side must add it to the
// contract first.

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../l10n/strings.dart';
import 'widgets.dart';

class SplitTunnelSettingsScreen extends StatefulWidget {
  const SplitTunnelSettingsScreen({
    super.key,
    required this.state,
    required this.onBack,
  });

  final AppState state;
  final VoidCallback onBack;

  @override
  State<SplitTunnelSettingsScreen> createState() =>
      _SplitTunnelSettingsScreenState();
}

class _SplitTunnelSettingsScreenState
    extends State<SplitTunnelSettingsScreen> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller =
        TextEditingController(text: widget.state.splitTunnelApps);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final scheme = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SubScreenHeader(
            title: AppStrings.t(state, 'settings_section_privacy'),
            onBack: widget.onBack,
          ),
          SettingsItemLabel(AppStrings.t(state, 'split_tunnel')),
          TextField(
            controller: _controller,
            onChanged: state.setSplitTunnelApps,
            minLines: 3,
            maxLines: 6,
            decoration: InputDecoration(
              hintText: AppStrings.t(state, 'split_tunnel_hint'),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          const SizedBox(height: 8),
          // The app picker (v1.1.0 in Kotlin: pick the excluded apps
          // from the phone's app list instead of typing package
          // names) needs a native method that is not in CONTRACT.md
          // yet — see the file header. The button stays visible but
          // disabled so the gap is obvious, with the note below it.
          SizedBox(
            width: double.infinity,
            height: 48,
            child: OutlinedButton(
              onPressed: null,
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(
                AppStrings.t(state, 'choose_apps'),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            AppStrings.t(state, 'split_tunnel_picker_note'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurface.withOpacity(0.75),
                ),
          ),
        ],
      ),
    );
  }
}
