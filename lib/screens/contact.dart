// Contact screen (Screens2.kt ContactScreen): Telegram
// Channel/Group/Admin cards, Check for Updates row, version display.
//
// The in-app update flow is DISABLED in this test build (CONTRACT
// getUpdateInfo -> {available: false}; the Kotlin update flow targets
// the Kotlin v1.5.0 release), so tapping "Check for Updates" shows a
// test-build message instead of checking. No url_launcher: tapping a
// contact card copies the URL and shows it (see copyLink).

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../l10n/strings.dart';
import '../theme.dart';
import 'widgets.dart';

class ContactScreen extends StatelessWidget {
  const ContactScreen({
    super.key,
    required this.state,
    required this.onBack,
  });

  final AppState state;
  final VoidCallback onBack;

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
            title: AppStrings.t(state, 'contact'),
            onBack: onBack,
          ),
          const SizedBox(height: 12),
          Text(
            AppStrings.t(state, 'about_text'),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurface.withOpacity(0.85),
                ),
          ),
          const SizedBox(height: 16),
          ContactCard(
            title: AppStrings.t(state, 'channel'),
            url: TelegramLinks.channel,
            icon: Icons.send,
            state: state,
          ),
          ContactCard(
            title: AppStrings.t(state, 'group'),
            url: TelegramLinks.group,
            icon: Icons.group,
            state: state,
          ),
          ContactCard(
            title: AppStrings.t(state, 'admin'),
            url: TelegramLinks.admin,
            icon: Icons.person,
            state: state,
          ),
          const SizedBox(height: 20),
          // Check for Updates (v1.3.3 in Kotlin) — DISABLED in this
          // test build: show the test-build message instead.
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content:
                        Text(AppStrings.t(state, 'update_test_build_msg')),
                  ),
                );
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: palette.accent,
                foregroundColor: palette.onAccent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.system_update, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    AppStrings.t(state, 'check_update'),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '${AppStrings.t(state, 'version')} ${state.appVersionName}',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurface.withOpacity(0.75),
                ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          // Services as accent chips instead of a dim one-line footer.
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final service in [
                'VPN',
                'Streaming',
                'Software',
                'Subscription',
                'Support',
              ])
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: palette.accent.withOpacity(0.14),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    service,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: scheme.primary,
                        ),
                  ),
                ),
            ],
          ),
          // Credits (v1.2.0) — the developer and the shop.
          const SizedBox(height: 28),
          Center(
            child: Column(
              children: [
                Text(
                  AppStrings.t(state, 'developer_by'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurface.withOpacity(0.75),
                      ),
                ),
                Text(
                  AppStrings.t(state, 'products_by'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurface.withOpacity(0.75),
                      ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
