// Split Tunnel sub-screen (Screens2.kt PrivacySettingsScreen):
// per-app picker — list installed apps with checkboxes
// (ui/AppPicker.kt).
//
// The picker is REAL now: the native side exposes the installed
// apps via VpnPlugin.getInstalledApps (PackageManager, launcher
// apps only, own package skipped, 96px PNG icons) and this screen
// shows the same picker dialog Kotlin does — search field, loading
// state, icon + label + package + checkbox rows, Save / Cancel.
// The selection is saved as the comma-separated package list in
// the `splitTunnelApps` pref the service reads. The old
// package-name text field is gone.

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../l10n/strings.dart';
import '../services/vpn_api.dart';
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
  List<InstalledApp>? _apps;
  bool _loading = false;

  Set<String> get _selected => widget.state.splitTunnelApps
      .split(',')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toSet();

  @override
  void initState() {
    super.initState();
    _loadApps();
  }

  Future<void> _loadApps() async {
    if (_loading) return;
    setState(() => _loading = true);
    final apps = await widget.state.loadInstalledApps();
    if (!mounted) return;
    setState(() {
      _apps = apps;
      _loading = false;
    });
  }

  Future<void> _openPicker() async {
    final apps = _apps ?? await widget.state.loadInstalledApps();
    if (!mounted) return;
    if (apps.isEmpty && _apps == null) {
      setState(() => _apps = apps);
    }
    final selected = await showDialog<Set<String>>(
      context: context,
      builder: (_) => _AppPickerDialog(
        state: widget.state,
        apps: apps,
        initiallySelected: _selected,
      ),
    );
    if (selected != null && mounted) {
      final sorted = selected.toList()..sort();
      await widget.state.setSplitTunnelApps(sorted.join(', '));
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final scheme = Theme.of(context).colorScheme;
    final selected = _selected;
    // Show labels for the selected apps when the list is loaded,
    // falling back to the package name.
    final labels = selected.map((pkg) {
      final match = _apps?.where((a) => a.packageName == pkg).firstOrNull;
      return match?.label ?? pkg;
    }).toList();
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
          if (selected.isEmpty)
            Text(
              AppStrings.t(state, 'split_tunnel_none'),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurface.withOpacity(0.75),
                  ),
            )
          else
            ...labels.map(
              (label) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '• $label',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: OutlinedButton(
              onPressed: _loading ? null : _openPicker,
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
          if (_loading) ...[
            const SizedBox(height: 16),
            Center(
              child: Text(AppStrings.t(state, 'apps_loading')),
            ),
          ],
        ],
      ),
    );
  }
}

/// The app picker dialog (AppPickerDialog in ui/AppPicker.kt):
/// search field, loading state, icon + label + package + checkbox
/// rows, Save (bold accent) / Cancel.
class _AppPickerDialog extends StatefulWidget {
  const _AppPickerDialog({
    required this.state,
    required this.apps,
    required this.initiallySelected,
  });

  final AppState state;
  final List<InstalledApp> apps;
  final Set<String> initiallySelected;

  @override
  State<_AppPickerDialog> createState() => _AppPickerDialogState();
}

class _AppPickerDialogState extends State<_AppPickerDialog> {
  late Set<String> _selected;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _selected = Set.of(widget.initiallySelected);
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final scheme = Theme.of(context).colorScheme;
    final q = _query.trim().toLowerCase();
    final filtered = widget.apps.where((a) {
      if (q.isEmpty) return true;
      return a.label.toLowerCase().contains(q) ||
          a.packageName.toLowerCase().contains(q);
    }).toList();
    return AlertDialog(
      title: Text(AppStrings.t(state, 'select_apps_title')),
      content: SizedBox(
        width: double.maxFinite,
        height: 420,
        child: Column(
          children: [
            TextField(
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: AppStrings.t(state, 'search_apps'),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                prefixIcon: const Icon(Icons.search),
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: widget.apps.isEmpty
                  ? Center(
                      child: Text(AppStrings.t(state, 'apps_loading')),
                    )
                  : ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (context, i) {
                        final app = filtered[i];
                        final checked =
                            _selected.contains(app.packageName);
                        return CheckboxListTile(
                          value: checked,
                          onChanged: (v) {
                            setState(() {
                              if (v == true) {
                                _selected.add(app.packageName);
                              } else {
                                _selected.remove(app.packageName);
                              }
                            });
                          },
                          secondary: app.iconBytes.isNotEmpty
                              ? Image.memory(
                                  app.iconBytes,
                                  width: 36,
                                  height: 36,
                                )
                              : const Icon(Icons.android, size: 36),
                          title: Text(
                            app.label,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            app.packageName,
                            style: TextStyle(
                              fontSize: 12,
                              color:
                                  scheme.onSurface.withOpacity(0.65),
                            ),
                          ),
                          controlAffinity:
                              ListTileControlAffinity.trailing,
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppStrings.t(state, 'cancel')),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_selected),
          child: Text(
            AppStrings.t(state, 'save'),
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
      ],
    );
  }
}
