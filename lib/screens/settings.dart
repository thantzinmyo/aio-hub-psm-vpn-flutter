// Settings (Screens2.kt SettingsScreen, v1.4.4): a clean drill-in
// menu — five rows, each opening its own sub-screen. Contact moved
// here from the removed bottom tab.
//
// Row icons (hue offset from the theme colour): Appearance 0
// (Palette), Connection 55 (Wifi), Split Tunnel 110 (Shield),
// About 200 (Info), Contact 290 (Contacts).

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../l10n/strings.dart';
import '../theme.dart';
import 'widgets.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.state,
    required this.onNavigate,
  });

  final AppState state;
  final void Function(String route) onNavigate;

  @override
  Widget build(BuildContext context) {
    final palette = accentPalette(state.themeColor);
    final darkTheme = isDarkTheme(state, context);
    final scheme = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppStrings.t(state, 'settings'),
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: scheme.primary,
                ),
          ),
          const SizedBox(height: 12),
          SettingsMenuRow(
            title: AppStrings.t(state, 'settings_section_appearance'),
            icon: Icons.palette,
            hueOffset: 0,
            palette: palette,
            darkTheme: darkTheme,
            onClick: () => onNavigate('settings/appearance'),
          ),
          SettingsMenuRow(
            title: AppStrings.t(state, 'settings_section_connection'),
            icon: Icons.wifi,
            hueOffset: 55,
            palette: palette,
            darkTheme: darkTheme,
            onClick: () => onNavigate('settings/connection'),
          ),
          SettingsMenuRow(
            title: AppStrings.t(state, 'settings_section_privacy'),
            icon: Icons.shield,
            hueOffset: 110,
            palette: palette,
            darkTheme: darkTheme,
            onClick: () => onNavigate('settings/split-tunnel'),
          ),
          SettingsMenuRow(
            title: AppStrings.t(state, 'settings_section_about'),
            icon: Icons.info,
            hueOffset: 200,
            palette: palette,
            darkTheme: darkTheme,
            onClick: () => onNavigate('settings/about'),
          ),
          SettingsMenuRow(
            title: AppStrings.t(state, 'contact'),
            icon: Icons.contacts,
            hueOffset: 290,
            palette: palette,
            darkTheme: darkTheme,
            onClick: () => onNavigate('contact'),
          ),
        ],
      ),
    );
  }
}
