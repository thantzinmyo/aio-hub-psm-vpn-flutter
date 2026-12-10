// AIO HUB PSM VPN — Flutter port (test build).
//
// Entry point: wires the native plugin (VpnApi) into AppState,
// forwards vpn-events snapshots, and hosts the bottom-nav shell
// plus the app-level dialogs (first-launch intro, install-apps
// step, free-limit) that no single screen owns.
//
// Routes (plain strings, no Navigator stack — the Kotlin app uses
// a single-activity NavHost with the same flat routes):
//   splash, home, servers, redeem, settings,
//   settings/appearance, settings/connection,
//   settings/split-tunnel, settings/about, contact

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'app_state.dart';
import 'l10n/strings.dart';
import 'screens/contact.dart';
import 'screens/crash_screen.dart';
import 'screens/home.dart';
import 'screens/redeem.dart';
import 'screens/servers.dart';
import 'screens/settings.dart';
import 'screens/settings_about.dart';
import 'screens/settings_appearance.dart';
import 'screens/settings_connection.dart';
import 'screens/settings_split_tunnel.dart';
import 'screens/splash.dart';
import 'screens/widgets.dart';
import 'services/crash_reporter.dart';
import 'services/vpn_api.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final api = VpnApi();
  final state = AppState(api);
  // Dart crash handling (CrashActivity.kt, moved to Dart):
  // FlutterError + async errors show the Dart crash screen.
  CrashReporter.install(state.setCrashTrace);
  // Forward every native vpn-events snapshot into AppState.
  api.events.listen(
    state.onVpnStateEvent,
    onError: (_) {},
  );
  await state.init();
  runApp(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: const AioHubApp(),
    ),
  );
}

class AioHubApp extends StatelessWidget {
  const AioHubApp({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<AppState>(
      builder: (context, state, _) {
        final palette = accentPalette(state.themeColor);
        final mode = switch (state.theme) {
          'dark' => ThemeMode.dark,
          'light' => ThemeMode.light,
          _ => ThemeMode.system,
        };
        return MaterialApp(
          title: 'AIO HUB PSM VPN',
          debugShowCheckedModeBanner: false,
          theme: aioHubThemeData(palette, false),
          darkTheme: aioHubThemeData(palette, true),
          themeMode: mode,
          home: const AppShell(),
        );
      },
    );
  }
}

/// The four bottom-nav tabs.
const _tabRoutes = ['home', 'servers', 'redeem', 'settings'];

/// Sub-routes and the tab they return to with the system back button.
const _parentRoutes = {
  'settings/appearance': 'settings',
  'settings/connection': 'settings',
  'settings/split-tunnel': 'settings',
  'settings/about': 'settings',
  'contact': 'settings',
};

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  String _route = 'splash';
  bool _firstLaunchDialogOpen = false;
  bool _installAppsDialogOpen = false;
  bool _freeLimitDialogOpen = false;

  void _navigate(String route) {
    if (!mounted || _route == route) return;
    setState(() => _route = route);
  }

  void _goBack() {
    final parent = _parentRoutes[_route];
    if (parent != null) {
      _navigate(parent);
      return;
    }
    if (_tabRoutes.contains(_route) && _route != 'home') {
      _navigate('home');
    }
  }

  // ---- App-level dialogs (owned by the shell, not by a screen) ----

  void _maybeShowDialogs(AppState state) {
    if (_route == 'splash') return;
    if (state.showFirstLaunchDialog && !_firstLaunchDialogOpen) {
      _firstLaunchDialogOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => FirstLaunchDialog(
            state: state,
            onContinue: () {
              Navigator.of(context).pop();
              unawaited(state.startFirstLaunchPermissions());
            },
            onSkip: () {
              Navigator.of(context).pop();
              unawaited(state.skipFirstLaunchPermissions());
            },
          ),
        ).then((_) {
          _firstLaunchDialogOpen = false;
        });
      });
    }
    if (state.showInstallAppsDialog && !_installAppsDialogOpen) {
      _installAppsDialogOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => InstallAppsDialog(
            state: state,
            onOpenSettings: () {
              Navigator.of(context).pop();
              unawaited(state.openInstallAppsSettings());
            },
            onSkip: () {
              Navigator.of(context).pop();
              state.dismissInstallAppsDialog();
            },
          ),
        ).then((_) {
          _installAppsDialogOpen = false;
          if (state.showInstallAppsDialog) {
            state.dismissInstallAppsDialog();
          }
        });
      });
    }
    if (state.freeLimitDialog && !_freeLimitDialogOpen) {
      _freeLimitDialogOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => FreeLimitDialog(
            state: state,
            onRedeem: () => _navigate('redeem'),
          ),
        ).then((_) {
          _freeLimitDialogOpen = false;
          if (state.freeLimitDialog) state.dismissFreeLimit();
        });
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    _maybeShowDialogs(state);

    // A notification tap asked for a route (premium reminder ->
    // Redeem). Navigate once, after this frame.
    final notificationRoute = state.consumeNotificationRoute();
    if (notificationRoute != null && _route != notificationRoute) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _navigate(notificationRoute);
      });
    }

    final isTab = _tabRoutes.contains(_route);
    final tabIndex = _tabRoutes.indexOf(_route);

    Widget body;
    // A Dart crash was caught: show the crash screen instead of
    // the normal body (CrashActivity.kt, moved to Dart).
    if (state.crashTrace != null) {
      body = CrashScreen(
        state: state,
        trace: state.crashTrace!,
        onClose: state.clearCrashTrace,
      );
    } else {
      switch (_route) {
      case 'splash':
        body = SplashScreen(state: state, onNavigate: _navigate);
        break;
      case 'servers':
        body = ServersScreen(state: state, onBack: _goBack);
        break;
      case 'redeem':
        body = RedeemScreen(state: state, onNavigate: _navigate);
        break;
      case 'settings':
        body = SettingsScreen(state: state, onNavigate: _navigate);
        break;
      case 'settings/appearance':
        body = AppearanceSettingsScreen(state: state, onBack: _goBack);
        break;
      case 'settings/connection':
        body = ConnectionSettingsScreen(state: state, onBack: _goBack);
        break;
      case 'settings/split-tunnel':
        body = SplitTunnelSettingsScreen(state: state, onBack: _goBack);
        break;
      case 'settings/about':
        body = AboutSettingsScreen(state: state, onBack: _goBack);
        break;
      case 'contact':
        body = ContactScreen(state: state, onBack: _goBack);
        break;
      case 'home':
      default:
        body = HomeScreen(state: state, onNavigate: _navigate);
        break;
      }
    }

    final canPopToParent = _parentRoutes.containsKey(_route) ||
        (isTab && _route != 'home');

    // Chrome palette: Home is ALWAYS gold + black (Alexander's
    // word — his brand design). The stored themeColor may be
    // Thingyan (cyan) — the Kotlin app shares these prefs — so the
    // Title Bar, background glow and nav icon on Home must not
    // follow it. Other tabs keep the user's picked accent.
    final palette = accentPalette(state.themeColor);
    final darkTheme = isDarkTheme(state, context);
    final chromePalette = _route == 'home' ? goldPalette : palette;
    final showHeader = _route != 'splash';

    return PopScope(
      canPop: !canPopToParent,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goBack();
      },
      // Kotlin MainActivity structure, ported: GradientBackground
      // (animated network) wraps the whole Scaffold; the Title Bar
      // (AppHeader) sits on top on every route except Splash; the
      // bottom nav is transparent over the same background.
      child: GradientBackground(
        palette: chromePalette,
        darkTheme: darkTheme,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Column(
            children: [
              if (showHeader)
                AppHeader(
                  isPremium: state.isPremium,
                  palette: chromePalette,
                  darkTheme: darkTheme,
                ),
              Expanded(child: body),
            ],
          ),
          bottomNavigationBar: isTab
              ? BottomNavigationBar(
                  currentIndex: tabIndex < 0 ? 0 : tabIndex,
                  onTap: (i) => _navigate(_tabRoutes[i]),
                  type: BottomNavigationBarType.fixed,
                  backgroundColor: Colors.transparent,
                  elevation: 0,
                  selectedItemColor: chromePalette.textFor(darkTheme),
                  items: [
                    BottomNavigationBarItem(
                      icon: const Icon(Icons.home),
                      label: AppStrings.t(state, 'home'),
                    ),
                    BottomNavigationBarItem(
                      icon: const Icon(Icons.dns),
                      label: AppStrings.t(state, 'servers'),
                    ),
                    BottomNavigationBarItem(
                      icon: const Icon(Icons.card_membership),
                      label: AppStrings.t(state, 'redeem'),
                    ),
                    BottomNavigationBarItem(
                      icon: const Icon(Icons.settings),
                      label: AppStrings.t(state, 'settings'),
                    ),
                  ],
                )
              : null,
        ),
      ),
    );
  }
}
