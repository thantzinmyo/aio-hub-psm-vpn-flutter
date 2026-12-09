// Appearance sub-screen (Screens2.kt AppearanceSettingsScreen):
// language + theme + theme colour (v1.4.4).

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../l10n/strings.dart';
import '../theme.dart';
import 'widgets.dart';

class AppearanceSettingsScreen extends StatelessWidget {
  const AppearanceSettingsScreen({
    super.key,
    required this.state,
    required this.onBack,
  });

  final AppState state;
  final VoidCallback onBack;

  static const _themeModes = ['dark', 'light', 'system'];
  static const _themeModeLabels = [
    'theme_dark',
    'theme_light',
    'theme_system',
  ];

  @override
  Widget build(BuildContext context) {
    final palette = accentPalette(state.themeColor);
    final scheme = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SubScreenHeader(
            title: AppStrings.t(state, 'settings_section_appearance'),
            onBack: onBack,
          ),
          SettingsItemLabel(AppStrings.t(state, 'language')),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: Text(AppStrings.t(state, 'language_myanmar')),
                selected: state.language == 'my',
                onSelected: (_) => state.setLanguage('my'),
                selectedColor: palette.accent,
                labelStyle: TextStyle(
                  color: state.language == 'my'
                      ? palette.onAccent
                      : scheme.onSurface,
                ),
              ),
              ChoiceChip(
                label: Text(AppStrings.t(state, 'language_english')),
                selected: state.language == 'en',
                onSelected: (_) => state.setLanguage('en'),
                selectedColor: palette.accent,
                labelStyle: TextStyle(
                  color: state.language == 'en'
                      ? palette.onAccent
                      : scheme.onSurface,
                ),
              ),
            ],
          ),
          SettingsItemLabel(AppStrings.t(state, 'theme')),
          Wrap(
            spacing: 8,
            children: [
              for (var i = 0; i < _themeModes.length; i++)
                ChoiceChip(
                  label: Text(AppStrings.t(state, _themeModeLabels[i])),
                  selected: state.theme == _themeModes[i],
                  onSelected: (_) => state.setTheme(_themeModes[i]),
                  selectedColor: palette.accent,
                  labelStyle: TextStyle(
                    color: state.theme == _themeModes[i]
                        ? palette.onAccent
                        : scheme.onSurface,
                  ),
                ),
            ],
          ),
          // Theme Colour (v1.4.4): the same 5 colours as the Calendar
          // app. Choosing one changes the accent AND the icon colours
          // app-wide (buttons, tabs, highlights, Settings icons) in
          // both themes. Default GOLD.
          SettingsItemLabel(AppStrings.t(state, 'theme_color')),
          for (final p in accentPalettes)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: InkWell(
                onTap: () => state.setThemeColor(p.id),
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: state.themeColor == p.id
                          ? palette.accent
                          : scheme.onSurface.withOpacity(0.4),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: p.accent,
                        ),
                        child: state.themeColor == p.id
                            ? Icon(Icons.check,
                                color: p.onAccent, size: 18)
                            : null,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          AppStrings.t(state, switch (p.id) {
                            'red' => 'theme_red',
                            'blue' => 'theme_blue',
                            'jade' => 'theme_jade',
                            'thingyan' => 'theme_thingyan',
                            _ => 'theme_gold',
                          }),
                          style: TextStyle(
                            fontWeight: state.themeColor == p.id
                                ? FontWeight.bold
                                : FontWeight.normal,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
