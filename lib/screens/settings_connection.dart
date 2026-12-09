// Connection sub-screen (Screens2.kt ConnectionSettingsScreen):
// auto-connect, kill switch, custom DNS.

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../l10n/strings.dart';
import '../theme.dart';
import 'widgets.dart';

class ConnectionSettingsScreen extends StatefulWidget {
  const ConnectionSettingsScreen({
    super.key,
    required this.state,
    required this.onBack,
  });

  final AppState state;
  final VoidCallback onBack;

  @override
  State<ConnectionSettingsScreen> createState() =>
      _ConnectionSettingsScreenState();
}

class _ConnectionSettingsScreenState
    extends State<ConnectionSettingsScreen> {
  late final TextEditingController _dnsController;

  @override
  void initState() {
    super.initState();
    _dnsController = TextEditingController(text: widget.state.customDns);
  }

  @override
  void dispose() {
    _dnsController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final palette = accentPalette(state.themeColor);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SubScreenHeader(
            title: AppStrings.t(state, 'settings_section_connection'),
            onBack: widget.onBack,
          ),
          SwitchRow(
            label: AppStrings.t(state, 'auto_connect'),
            checked: state.autoConnect,
            onChange: state.setAutoConnect,
            palette: palette,
          ),
          SwitchRow(
            label: AppStrings.t(state, 'kill_switch'),
            checked: state.killSwitch,
            onChange: state.setKillSwitch,
            palette: palette,
          ),
          SettingsItemLabel(AppStrings.t(state, 'custom_dns')),
          TextField(
            controller: _dnsController,
            onChanged: state.setCustomDns,
            decoration: InputDecoration(
              hintText: AppStrings.t(state, 'custom_dns_hint'),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
