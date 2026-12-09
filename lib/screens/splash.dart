// Splash screen (Screens.kt SplashScreen): logo + name, then Home
// after 1400 ms.

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../l10n/strings.dart';
import '../theme.dart';
import 'widgets.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({
    super.key,
    required this.state,
    required this.onNavigate,
  });

  final AppState state;
  final void Function(String route) onNavigate;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(milliseconds: 1400), () {
      if (mounted) widget.onNavigate('home');
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = accentPalette(widget.state.themeColor);
    final darkTheme = isDarkTheme(widget.state, context);
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // The real AIO HUB PSM logo in a gold-ringed circle.
          LogoCircle(size: 120, palette: palette),
          const SizedBox(height: 20),
          Text(
            AppStrings.t(widget.state, 'app_name'),
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: palette.textFor(darkTheme),
                ),
          ),
          Text(
            AppStrings.t(widget.state, 'tagline'),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurface.withOpacity(0.7),
                ),
          ),
          const SizedBox(height: 32),
          SizedBox(
            width: 160,
            child: LinearProgressIndicator(
              color: palette.textFor(darkTheme),
              backgroundColor: scheme.surface,
            ),
          ),
        ],
      ),
    );
  }
}
