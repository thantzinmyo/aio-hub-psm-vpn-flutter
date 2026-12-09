// AIO HUB PSM — gold/black premium theme.
// Port of ui/theme/Theme.kt + ui/theme/NetworkBackground.kt (v1.4.4–v1.4.7).
//
// Five accent palettes (gold/red/blue/jade/thingyan), dark / light /
// system theme mode. The plain accent as TEXT fails contrast in the
// light theme, so text/icons must use [AccentPalette.textFor] (the
// contrast-safe variant), never [AccentPalette.accent] — same rule as
// Theme.kt's AccentText().
//
// Colours (Theme.kt, verified WCAG AA there):
//   dark background #0C0C0F, dark surface #1C1C1E, premium black #0A0A0A
//   light background/surface: pure white #FFFFFF (v1.4.7 "true milky
//     white" — no gold/cream tint anywhere in light mode)
//   success green #2ECC71 / danger red #E74C3C as fills;
//   as text: light #157347 / #A93226, dark #2ECC71 / #E74C3C.
// Note: res/values/colors.xml lists gold as #D4AF37, but Theme.kt —
// the authority for the theme — uses #D9A92C; that value is used here.

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// One accent palette — the same five colours as the Calendar app.
class AccentPalette {
  const AccentPalette({
    required this.id,
    required this.accent,
    required this.onAccent,
    required this.textDark,
    required this.textLight,
    required this.light,
    required this.glow,
    required this.pale,
    required this.hue,
  });

  final String id;

  /// The accent as a FILL (buttons, chips, pills, borders).
  final Color accent;

  /// Text/icon colour ON an accent fill (e.g. button label).
  final Color onAccent;

  /// Accent as TEXT / icon tint on a dark background.
  final Color textDark;

  /// Accent as TEXT / icon tint on a light background.
  final Color textLight;

  /// Light variant of the accent (secondary fills, gradients).
  final Color light;

  /// Dark background gradient top (follows the accent).
  final Color glow;

  /// Pale variant of the accent (power-button gradient).
  final Color pale;

  /// Base hue (0-360) — Settings row icons are hue offsets from it.
  final double hue;

  /// Contrast-safe accent-as-text for the given theme.
  Color textFor(bool darkTheme) => darkTheme ? textDark : textLight;
}

const AccentPalette goldPalette = AccentPalette(
  id: 'gold',
  accent: Color(0xFFD9A92C),
  onAccent: Color(0xFF0A0A0A),
  textDark: Color(0xFFD9A92C),
  textLight: Color(0xFF7A5F16),
  light: Color(0xFFF2CD5C),
  glow: Color(0xFF2A2110),
  pale: Color(0xFFFFE89A),
  hue: 45,
);

const AccentPalette redPalette = AccentPalette(
  id: 'red',
  accent: Color(0xFFE0115F),
  onAccent: Color(0xFFFFFFFF),
  textDark: Color(0xFFF48FB1),
  textLight: Color(0xFFC2185B),
  light: Color(0xFFF48FB1),
  glow: Color(0xFF2A1016),
  pale: Color(0xFFF48FB1),
  hue: 340,
);

const AccentPalette bluePalette = AccentPalette(
  id: 'blue',
  accent: Color(0xFF42A5F5),
  onAccent: Color(0xFF0A0A0A),
  textDark: Color(0xFF90CAF9),
  textLight: Color(0xFF1565C0),
  light: Color(0xFF90CAF9),
  glow: Color(0xFF101826),
  pale: Color(0xFF90CAF9),
  hue: 210,
);

const AccentPalette jadePalette = AccentPalette(
  id: 'jade',
  accent: Color(0xFF2ECC71),
  onAccent: Color(0xFF0A0A0A),
  textDark: Color(0xFF6EE7B7),
  textLight: Color(0xFF145A32),
  light: Color(0xFF6EE7B7),
  glow: Color(0xFF0E241B),
  pale: Color(0xFF6EE7B7),
  hue: 150,
);

const AccentPalette thingyanPalette = AccentPalette(
  id: 'thingyan',
  accent: Color(0xFF4DD0E1),
  onAccent: Color(0xFF0A0A0A),
  textDark: Color(0xFF80DEEA),
  textLight: Color(0xFF006064),
  light: Color(0xFF80DEEA),
  glow: Color(0xFF0E2A2E),
  pale: Color(0xFF80DEEA),
  hue: 187,
);

const List<AccentPalette> accentPalettes = [
  goldPalette,
  redPalette,
  bluePalette,
  jadePalette,
  thingyanPalette,
];

AccentPalette accentPalette(String id) =>
    accentPalettes.firstWhere((p) => p.id == id, orElse: () => goldPalette);

// Legacy gold values (Theme.kt).
const Color goldDeep = Color(0xFF9A7414);
const Color premiumBlack = Color(0xFF0A0A0A);
const Color darkBackground = Color(0xFF0C0C0F);
const Color darkSurface = Color(0xFF1C1C1E);
const Color lightBackground = Color(0xFFFFFFFF);
const Color lightSurface = Color(0xFFFFFFFF);
const Color successGreen = Color(0xFF2ECC71);
const Color dangerRed = Color(0xFFE74C3C);

/// Green as TEXT — contrast-safe in both themes.
Color successText(bool darkTheme) =>
    darkTheme ? successGreen : const Color(0xFF157347);

/// Red as TEXT — contrast-safe in both themes.
Color dangerText(bool darkTheme) =>
    darkTheme ? dangerRed : const Color(0xFFA93226);

/// Settings drill-in row icon colour: the accent hue shifted by
/// [hueOffset] degrees (offsets: Appearance 0, Connection 55,
/// Split Tunnel 110, About 200, Contact 290). Saturation 0.85;
/// lightness 0.68 (dark) / 0.30 (light).
Color settingsRowIconColor(
    AccentPalette palette, bool darkTheme, double hueOffset) {
  return HSLColor.fromAHSL(
    1.0,
    (palette.hue + hueOffset) % 360,
    0.85,
    darkTheme ? 0.68 : 0.30,
  ).toColor();
}

ThemeData aioHubThemeData(AccentPalette palette, bool darkTheme) {
  final scheme = darkTheme
      ? ColorScheme.dark(
          primary: palette.textDark,
          secondary: palette.light,
          tertiary: palette.accent,
          surface: darkSurface,
          onPrimary: premiumBlack,
          onSecondary: premiumBlack,
          onTertiary: palette.onAccent,
          onSurface: Colors.white,
        )
      : ColorScheme.light(
          primary: palette.textLight,
          secondary: palette.accent,
          tertiary: palette.light,
          surface: lightSurface,
          onPrimary: Colors.white,
          onSecondary: palette.onAccent,
          onTertiary: premiumBlack,
          onSurface: premiumBlack,
        );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: Colors.transparent,
    useMaterial3: true,
  );
}

/// The design's screen background: a radial accent glow at the top
/// fading to rich black (dark) / pure white (light), with the animated
/// network (constellation) behind the content. Wrap every screen in
/// this, like GradientBackground in Theme.kt.
class GradientBackground extends StatelessWidget {
  const GradientBackground({
    super.key,
    required this.palette,
    required this.darkTheme,
    required this.child,
  });

  final AccentPalette palette;
  final bool darkTheme;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(0.5, -0.08),
          radius: 1.15,
          colors: darkTheme
              ? [palette.glow, const Color(0xFF121216), darkBackground]
              : const [Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0xFFFFFFFF)],
        ),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: NetworkCanvas(
              accentText: palette.textFor(darkTheme),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

class _Particle {
  _Particle(this.x, this.y, this.vx, this.vy, this.r);
  double x, y; // normalised 0..1 across the screen
  double vx, vy; // drift per frame (normalised)
  final double r; // radius in px
}

/// Animated "network" background (v1.2.0): gold particles drifting
/// slowly across the screen, joined by thin lines when they are close
/// — the constellation / network effect, in the theme colour, very
/// subtle (low alpha) so text stays crisp. ~42 particles, ~30 fps.
/// The animation pauses while the app is in the background
/// (TickerMode via [AnimatedBuilder] + [AppLifecycleListener]).
class NetworkCanvas extends StatefulWidget {
  const NetworkCanvas({super.key, required this.accentText});

  final Color accentText;

  @override
  State<NetworkCanvas> createState() => _NetworkCanvasState();
}

class _NetworkCanvasState extends State<NetworkCanvas>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final List<_Particle> _particles;
  late final AppLifecycleListener _lifecycleListener;
  int _tick = 0;
  bool _resumed = true;

  @override
  void initState() {
    super.initState();
    final rnd = math.Random(DateTime.now().microsecondsSinceEpoch);
    _particles = List.generate(42, (_) {
      return _Particle(
        rnd.nextDouble(),
        rnd.nextDouble(),
        (rnd.nextDouble() - 0.5) * 0.0009,
        (rnd.nextDouble() - 0.5) * 0.0009,
        2.4 * (0.7 + rnd.nextDouble() * 0.7),
      );
    });
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 33),
    )..addListener(_step);
    _controller.repeat();
    // Pause while the app is in the background (no battery cost).
    _lifecycleListener = AppLifecycleListener(
      onResume: () => _resumed = true,
      onPause: () => _resumed = false,
      onInactive: () => _resumed = false,
      onHide: () => _resumed = false,
    );
  }

  void _step() {
    if (!_resumed) return;
    for (final p in _particles) {
      p.x += p.vx;
      p.y += p.vy;
      if (p.x < 0) {
        p.x = 0;
        p.vx = -p.vx;
      }
      if (p.x > 1) {
        p.x = 1;
        p.vx = -p.vx;
      }
      if (p.y < 0) {
        p.y = 0;
        p.vy = -p.vy;
      }
      if (p.y > 1) {
        p.y = 1;
        p.vy = -p.vy;
      }
    }
    _tick++;
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return CustomPaint(
          painter: _NetworkPainter(
            particles: _particles,
            tick: _tick,
            color: widget.accentText,
          ),
        );
      },
    );
  }
}

class _NetworkPainter extends CustomPainter {
  _NetworkPainter({
    required this.particles,
    required this.tick,
    required this.color,
  });

  final List<_Particle> particles;
  final int tick;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const linkDist = 110.0;
    final shimmer = 0.45 + 0.07 * math.sin(tick * 0.06);
    final w = size.width;
    final h = size.height;
    // Lines first (behind the dots).
    for (var i = 0; i < particles.length; i++) {
      for (var j = i + 1; j < particles.length; j++) {
        final a = particles[i];
        final b = particles[j];
        final dx = (a.x - b.x) * w;
        final dy = (a.y - b.y) * h;
        final d = math.sqrt(dx * dx + dy * dy);
        if (d < linkDist) {
          final alpha = (1 - d / linkDist) * 0.16;
          canvas.drawLine(
            Offset(a.x * w, a.y * h),
            Offset(b.x * w, b.y * h),
            Paint()..color = color.withOpacity(alpha),
          );
        }
      }
    }
    // Dots on top — crisp, not blurred.
    for (final p in particles) {
      canvas.drawCircle(
        Offset(p.x * w, p.y * h),
        p.r,
        Paint()..color = color.withOpacity(shimmer),
      );
    }
  }

  @override
  bool shouldRepaint(_NetworkPainter oldDelegate) => true;
}

/// The app header (title bar) from MainActivity: the real logo in a
/// gold-ringed circle, "AIO HUB PSM" (PSM in the accent), "PREMIUM
/// SERVICE MYANMAR", and the plan pill on the right.
/// [logoAsset] is the Flutter asset for R.drawable.logo_aiohub.
class AppHeader extends StatelessWidget {
  const AppHeader({
    super.key,
    required this.isPremium,
    required this.palette,
    required this.darkTheme,
    this.logoAsset = 'assets/logo_aiohub.jpg',
  });

  final bool isPremium;
  final AccentPalette palette;
  final bool darkTheme;
  final String logoAsset;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 6),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: palette.accent, width: 1.5),
            ),
            child: ClipOval(
              child: Image.asset(
                logoAsset,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Container(
                  color: palette.accent.withOpacity(0.2),
                  alignment: Alignment.center,
                  child: Text(
                    'AIO',
                    style: TextStyle(
                      color: palette.textFor(darkTheme),
                      fontWeight: FontWeight.bold,
                      fontSize: 11,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'AIO HUB ',
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.bold,
                      fontSize: 16.5,
                      letterSpacing: 0.3,
                    ),
                  ),
                  Text(
                    'PSM',
                    style: TextStyle(
                      color: scheme.primary,
                      fontWeight: FontWeight.bold,
                      fontSize: 16.5,
                      letterSpacing: 0.3,
                    ),
                  ),
                ],
              ),
              Text(
                'PREMIUM SERVICE MYANMAR',
                style: TextStyle(
                  color: scheme.onSurface.withOpacity(0.75),
                  fontWeight: FontWeight.w600,
                  fontSize: 10,
                  letterSpacing: 1.8,
                ),
              ),
            ],
          ),
          const Spacer(),
          PlanPill(isPremium: isPremium, palette: palette),
        ],
      ),
    );
  }
}

/// Plan pill: gold gradient "PREMIUM" when premium, bordered
/// "FREE PLAN" otherwise. (Lives here with [AppHeader].)
class PlanPill extends StatelessWidget {
  const PlanPill({super.key, required this.isPremium, required this.palette});

  final bool isPremium;
  final AccentPalette palette;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final label = isPremium ? 'PREMIUM' : 'FREE PLAN';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        gradient: isPremium
            ? LinearGradient(colors: [palette.light, palette.accent])
            : null,
        color: isPremium ? null : scheme.surface,
        border: isPremium
            ? null
            : Border.all(color: scheme.onSurface.withOpacity(0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isPremium
                  ? palette.onAccent
                  : scheme.onSurface.withOpacity(0.75),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              color: isPremium
                  ? palette.onAccent
                  : scheme.onSurface.withOpacity(0.8),
              fontWeight: FontWeight.bold,
              fontSize: 11,
              letterSpacing: 0.7,
            ),
          ),
        ],
      ),
    );
  }
}
