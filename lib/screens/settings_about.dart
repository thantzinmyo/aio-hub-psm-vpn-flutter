// About sub-screen (Screens2.kt AboutSettingsScreen, v1.4.6–v1.4.8):
// logo, app name, "Since 2020", version, package id, the About text
// from the Kotlin About screen (site text with 2020), tagline,
// what-we-do list, promises, tappable link cards aiohubpsm.tech +
// aiohubpsm.app.
//
// No url_launcher: tapping a link card copies the URL and shows it
// (see copyLink in widgets.dart). No prices anywhere.

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../l10n/strings.dart';
import '../theme.dart';
import 'widgets.dart';

class AboutSettingsScreen extends StatelessWidget {
  const AboutSettingsScreen({
    super.key,
    required this.state,
    required this.onBack,
  });

  final AppState state;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final palette = accentPalette(state.themeColor);
    final darkTheme = isDarkTheme(state, context);
    final scheme = Theme.of(context).colorScheme;
    final accentText = palette.textFor(darkTheme);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SubScreenHeader(
            title: AppStrings.t(state, 'settings_section_about'),
            onBack: onBack,
          ),
          const SizedBox(height: 24),
          Center(
            child: Column(
              children: [
                LogoCircle(size: 84, palette: palette),
                const SizedBox(height: 12),
                Text(
                  AppStrings.t(state, 'app_name'),
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: scheme.onSurface,
                      ),
                ),
                Text(
                  AppStrings.t(state, 'brand_subtitle'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurface.withOpacity(0.75),
                      ),
                ),
                const SizedBox(height: 8),
                // (v1.4.7) The shop has sold subscriptions since 2020.
                Text(
                  AppStrings.t(state, 'about_since_2020'),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: accentText,
                      ),
                ),
                const SizedBox(height: 8),
                // (v1.4.8) Fast • Secure • High Quality — aiohubpsm.tech.
                Text(
                  AppStrings.t(state, 'about_tagline'),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: accentText,
                      ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                Text(
                  '${AppStrings.t(state, 'version')} '
                  '${state.appVersionName} (${state.appVersionCode})',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurface.withOpacity(0.85),
                      ),
                ),
                Text(
                  AppState.packageId,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurface.withOpacity(0.6),
                      ),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
          const SizedBox(height: 20),
          // (v1.4.8) Main body — Alexander's own About text from
          // aiohubpsm.tech/contact/ ("About AIO Hub PSM"), year 2020
          // per his word. The website itself still says 2021; the
          // website is not touched.
          Text(
            AppStrings.t(state, 'about_body'),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurface.withOpacity(0.85),
                ),
          ),
          const SizedBox(height: 20),
          // (v1.4.8) What we do — from the site: VPN accounts
          // (ExpressVPN / Norton / Hiddify), Streaming (Netflix,
          // Spotify), Designer (Canva), Education, app sharing, and
          // this app's Premium VPN service. No prices anywhere.
          Text(
            AppStrings.t(state, 'about_what_we_do'),
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: scheme.onSurface,
                ),
          ),
          const SizedBox(height: 8),
          Text(
            AppStrings.t(state, 'about_services'),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurface.withOpacity(0.85),
                ),
          ),
          const SizedBox(height: 16),
          // (v1.4.8) The three service promises, with the site's own
          // wording: Instant Delivery, Full Warranty, 24/7 Support.
          Text(
            AppStrings.t(state, 'about_promise_delivery'),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurface.withOpacity(0.85),
                ),
          ),
          const SizedBox(height: 4),
          Text(
            AppStrings.t(state, 'about_promise_warranty'),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurface.withOpacity(0.85),
                ),
          ),
          const SizedBox(height: 4),
          Text(
            AppStrings.t(state, 'about_promise_support'),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurface.withOpacity(0.85),
                ),
          ),
          const SizedBox(height: 20),
          // (v1.4.8) Tappable website links — the shop and app sharing.
          ContactCard(
            title: AppStrings.t(state, 'about_link_shop'),
            url: 'https://aiohubpsm.tech',
            icon: Icons.link,
            state: state,
          ),
          ContactCard(
            title: AppStrings.t(state, 'about_link_app'),
            url: 'https://aiohubpsm.app',
            icon: Icons.link,
            state: state,
          ),
          const SizedBox(height: 16),
          // (v1.4.8) Footer line from aiohubpsm.tech.
          Text(
            AppStrings.t(state, 'about_footer'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurface.withOpacity(0.6),
                ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
