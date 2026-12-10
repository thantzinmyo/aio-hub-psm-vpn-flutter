// Shared small widgets + pure formatting helpers.
// Port of ui/Components.kt, ui/ServerNames.kt (display layer only),
// the shared rows/dialogs of ui/Screens.kt + ui/Screens2.kt and
// MainActivity's dialogs.
//
// No url_launcher: every place the Kotlin app opens a link instead
// copies the URL to the clipboard and shows it in a SnackBar — see
// [copyLink]. No new dependencies.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../l10n/strings.dart';
import '../theme.dart';

// =====================================================================
// Links
// =====================================================================

/// Official AIO HUB PSM Telegram contacts (public links).
abstract class TelegramLinks {
  static const String channel = 'https://t.me/aiohubpsmshop';
  static const String group = 'https://t.me/aiohubsupport';
  static const String admin = 'https://t.me/DoubleT2245';
}

/// Copy [url] to the clipboard and show it, so the user can paste it
/// into Telegram/a browser. Used everywhere the Kotlin app opened a
/// link with an intent (no url_launcher dependency in this build).
Future<void> copyLink(BuildContext context, AppState state, String url) async {
  await Clipboard.setData(ClipboardData(text: url));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text('${AppStrings.t(state, 'copied')}: $url')),
  );
}

void showCopied(BuildContext context, AppState state) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(AppStrings.t(state, 'copied'))),
  );
}

// =====================================================================
// Formatting helpers (Components.kt / Screens.kt)
// =====================================================================

/// Bytes per second -> "12.4 KB/s" / "1.2 MB/s".
String formatSpeed(int bytesPerSec) {
  if (bytesPerSec < 1024) return '$bytesPerSec B/s';
  if (bytesPerSec < 1024 * 1024) {
    return '${(bytesPerSec / 1024).toStringAsFixed(1)} KB/s';
  }
  return '${(bytesPerSec / 1024 / 1024).toStringAsFixed(2)} MB/s';
}

/// A byte count for the data-usage display (v1.2.0).
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

/// Milliseconds -> "00:00:00" (HH:MM:SS) for the Duration timer.
String formatDuration(int millis) {
  final totalSeconds = millis < 0 ? 0 : millis ~/ 1000;
  final h = totalSeconds ~/ 3600;
  final m = (totalSeconds % 3600) ~/ 60;
  final s = totalSeconds % 60;
  return '${h.toString().padLeft(2, '0')}:'
      '${m.toString().padLeft(2, '0')}:'
      '${s.toString().padLeft(2, '0')}';
}

/// Seconds -> "59 min" / "1 h 5 min" / "35 s" for the free-time countdown.
String formatFreeTimeLeft(int seconds) {
  final s = seconds < 0 ? 0 : seconds;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = s % 60;
  if (h > 0) return '$h h $m min';
  if (m > 0) return '$m min';
  return '$sec s';
}

const List<String> _monthShort = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// Local "yyyy-MM-dd, h:mm a" (12-hour clock, Locale.US AM/PM).
String formatDateTime12h(DateTime dt) {
  final hour12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
  final ampm = dt.hour < 12 ? 'AM' : 'PM';
  final min = dt.minute.toString().padLeft(2, '0');
  final month = dt.month.toString().padLeft(2, '0');
  final day = dt.day.toString().padLeft(2, '0');
  return '${dt.year}-$month-$day, $hour12:$min $ampm';
}

/// Unix seconds (the panel's Subscription-Userinfo `expire`) ->
/// "2026-12-10, 2:08 PM" in the device's local timezone, 12-hour
/// clock. Empty string when the value is unusable.
String formatSubExpiry(int unixSeconds) {
  try {
    return formatDateTime12h(
      DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000),
    );
  } catch (_) {
    return '';
  }
}

/// Format an ISO-8601 UTC expiry (e.g. "2027-11-09T04:15:02.823Z")
/// as "2027-11-09, 10:45 AM" in the device's local timezone, 12-hour
/// clock. Falls back to just the date if parsing fails.
String formatExpiryDateTime(String iso) {
  try {
    final cleaned = iso.split('.').first.replaceAll('Z', '');
    final parsed = DateTime.parse('${cleaned}Z');
    return formatDateTime12h(parsed.toLocal());
  } catch (_) {
    return iso.length >= 10 ? iso.substring(0, 10) : iso;
  }
}

/// A usage-history day ("2026-12-09") -> "Dec 9". Falls back to the
/// raw date when parsing fails.
String formatUsageDay(String date) {
  try {
    final parsed = DateTime.parse(date);
    return '${_monthShort[parsed.month - 1]} ${parsed.day}';
  } catch (_) {
    return date;
  }
}

/// Mask an IP address for privacy (v1.2.1): every number becomes ***,
/// so 1.2.3.4 shows as ***.***.***.*** and an IPv6 address masks each
/// group the same way. Anything unrecognised just becomes *****.
String maskIp(String ip) {
  if (ip.contains('.')) {
    return ip.split('.').map((_) => '***').join('.');
  }
  if (ip.contains(':')) {
    return ip.split(':').map((_) => '***').join(':');
  }
  return '*****';
}

/// Country code ("US") -> flag emoji. Returns "" for unknown codes.
String flagEmoji(String countryCode) {
  final code = countryCode.trim().toUpperCase();
  if (code.length != 2 || !RegExp(r'^[A-Z]{2}$').hasMatch(code)) return '';
  const base = 0x1F1E6;
  return String.fromCharCode(base + (code.codeUnitAt(0) - 65)) +
      String.fromCharCode(base + (code.codeUnitAt(1) - 65));
}

/// Error code from VpnManager -> the user-facing message.
String errorMessage(AppState state, String? code) {
  return switch (code) {
    'device_not_secure' => AppStrings.t(state, 'device_not_secure'),
    'core_start' => AppStrings.t(state, 'core_start_failed'),
    'hev_missing' => AppStrings.t(state, 'hev_missing'),
    'hev_start_failed' => AppStrings.t(state, 'hev_start_failed'),
    'server_config' => AppStrings.t(state, 'server_config_error'),
    'unsupported_protocol' =>
      AppStrings.t(state, 'unsupported_protocol_error'),
    'vpn_permission' => AppStrings.t(state, 'vpn_permission_error'),
    'free_limit' => AppStrings.t(state, 'free_time_used_up'),
    _ => AppStrings.t(state, 'error_network'),
  };
}

// =====================================================================
// Server name cleanup (ui/ServerNames.kt) — DISPLAY LAYER ONLY.
// =====================================================================

/// Standalone protocol token (uppercased) -> the one display label.
const Map<String, String> _protocolLabels = {
  'SS': 'Shadowsocks',
  'SHADOWSOCKS': 'Shadowsocks',
  'VLESS': 'VLESS',
  'VMESS': 'VMess',
  'TROJAN': 'Trojan',
  'SSR': 'SSR',
  'SHADOWSOCKSR': 'SSR',
  'SOCKS': 'SOCKS',
  'SOCKS5': 'SOCKS',
  'HYSTERIA2': 'Hysteria2',
  'HY2': 'Hysteria2',
  'HYSTERIA': 'Hysteria',
};

/// Transport words that carry no identity — dropped, never shown.
const Set<String> _transportTokens = {
  'WS', 'WSS', 'TCP', 'UDP', 'GRPC', 'H2', 'HTTP', 'TLS', 'REALITY', 'XHTTP',
};

/// 2-letter code -> itself (the set of codes we accept as countries).
final Map<String, String> _countryCodes = {
  for (final c in
      'SG US TH JP KR MY ID VN IN GB DE FR NL CA AU HK TW MM CN RU BR '
              'TR AE PH PK BD NP LA KH LK IR IQ IL EG NG KE ZA ES IT SE NO FI '
              'DK PL UA CH AT BE IE PT GR CZ HU RO NZ MX AR CL CO PE'
          .split(' '))
    c: c,
  'UK': 'GB',
};

/// Full country name (uppercased) -> 2-letter code.
const Map<String, String> _countryNames = {
  'SINGAPORE': 'SG',
  'UNITED STATES': 'US', 'USA': 'US', 'AMERICA': 'US',
  'THAILAND': 'TH',
  'JAPAN': 'JP',
  'KOREA': 'KR', 'SOUTH KOREA': 'KR',
  'MALAYSIA': 'MY',
  'INDONESIA': 'ID',
  'VIETNAM': 'VN', 'VIET NAM': 'VN',
  'INDIA': 'IN',
  'UNITED KINGDOM': 'GB', 'ENGLAND': 'GB',
  'GERMANY': 'DE',
  'FRANCE': 'FR',
  'NETHERLANDS': 'NL', 'HOLLAND': 'NL',
  'CANADA': 'CA',
  'AUSTRALIA': 'AU',
  'HONG KONG': 'HK',
  'TAIWAN': 'TW',
  'MYANMAR': 'MM', 'BURMA': 'MM',
  'CHINA': 'CN',
  'RUSSIA': 'RU',
  'BRAZIL': 'BR',
  'TURKEY': 'TR', 'TURKIYE': 'TR',
  'UAE': 'AE', 'DUBAI': 'AE',
  'PHILIPPINES': 'PH',
  'PAKISTAN': 'PK',
  'BANGLADESH': 'BD',
  'NEPAL': 'NP',
  'LAOS': 'LA',
  'CAMBODIA': 'KH',
  'SRI LANKA': 'LK',
  'IRAN': 'IR',
  'IRAQ': 'IQ',
  'ISRAEL': 'IL',
  'EGYPT': 'EG',
  'NIGERIA': 'NG',
  'KENYA': 'KE',
  'SOUTH AFRICA': 'ZA',
  'SPAIN': 'ES',
  'ITALY': 'IT',
  'SWEDEN': 'SE',
  'NORWAY': 'NO',
  'FINLAND': 'FI',
  'DENMARK': 'DK',
  'POLAND': 'PL',
  'UKRAINE': 'UA',
  'SWITZERLAND': 'CH',
  'AUSTRIA': 'AT',
  'BELGIUM': 'BE',
  'IRELAND': 'IE',
  'PORTUGAL': 'PT',
  'GREECE': 'GR',
  'CZECH': 'CZ', 'CZECHIA': 'CZ',
  'HUNGARY': 'HU',
  'ROMANIA': 'RO',
  'NEW ZEALAND': 'NZ',
  'MEXICO': 'MX',
  'ARGENTINA': 'AR',
  'CHILE': 'CL',
  'COLOMBIA': 'CO',
  'PERU': 'PE',
};

/// "AIO HUB PSM — US Shadowsocks 1" -> "US 1 · Shadowsocks" (see
/// ServerNames.kt rules 1-5). NOTHING here changes stored names.
String formatServerName(String raw) {
  final cleaned = cleanServerName(raw);
  if (cleaned.isEmpty) return raw.trim();

  // 1) Country from a flag emoji anywhere in the name.
  String? country = countryFromFlagEmoji(raw);

  // 2) Tokenise what is left. Multi-word country names are replaced
  // by their code first, or tokenising would split them apart.
  var text = cleaned;
  for (final entry in _countryNames.entries) {
    if (entry.key.contains(' ')) {
      text = text.replaceAll(
        RegExp('\\b${RegExp.escape(entry.key)}\\b', caseSensitive: false),
        entry.value,
      );
    }
  }
  final tokens = text
      .split(RegExp(r'[\s\-–—·•|_,;:/]+'))
      .where((t) => t.isNotEmpty)
      .toList();

  int? vipNumber;
  int? number;
  String? protocol;
  final leftover = <String>[];

  for (final token in tokens) {
    final upper = token.toUpperCase();
    final vipMatch = RegExp(r'^VIP(\d{1,3})$').firstMatch(upper);
    if (vipMatch != null) {
      vipNumber = int.tryParse(vipMatch.group(1)!);
      continue;
    }
    if (upper == 'VIP') {
      vipNumber = -1; // marker: take the next numeric token
      continue;
    }
    if (vipNumber == -1 && RegExp(r'^\d+$').hasMatch(token)) {
      vipNumber = int.tryParse(token);
      continue;
    }
    final proto = _protocolLabels[upper];
    if (proto != null) {
      protocol = proto;
      continue;
    }
    if (_transportTokens.contains(upper)) continue;
    if (country == null) {
      if (RegExp(r'^[A-Z]+$').hasMatch(token)) {
        final code = _countryCodes[upper];
        if (code != null) {
          country = code;
          continue;
        }
      }
      final byName = _countryNames[upper];
      if (byName != null) {
        country = byName;
        continue;
      }
    }
    if (RegExp(r'^\d+$').hasMatch(token) && token.length <= 3) {
      number ??= int.tryParse(token);
      continue;
    }
    leftover.add(token);
  }

  if (vipNumber == -1) vipNumber = null;

  // 3) Bail out (rule 5): an identifier-like leftover means this is
  // a user custom name — show the cleaned name exactly as written.
  final hasIdentifierLeftover = leftover.any(
    (t) => RegExp(r'\d').hasMatch(t) || RegExp(r'[^A-Za-z]').hasMatch(t),
  );
  if (hasIdentifierLeftover) return cleaned;
  if (country == null ||
      (vipNumber == null && number == null && protocol == null)) {
    return cleaned;
  }

  // 4) Rebuild.
  final parts = StringBuffer(country);
  if (vipNumber != null && vipNumber > 0) {
    parts.write(' VIP $vipNumber');
  } else if (number != null) {
    parts.write(' $number');
  }
  if (protocol != null) {
    parts.write(' · $protocol');
  }
  return parts.toString();
}

/// The protocol sub-line for a feed server row ("SG • VLESS"), or
/// null when the formatted name already says the country and the
/// protocol — showing it again would just repeat the name.
String? feedServerSubtitle(ServerInfo server) {
  final display = formatServerName(server.name);
  final proto = protocolDisplayLabel(server.protocol);
  final country = server.country.trim().toUpperCase();
  final hasProto =
      proto.isNotEmpty && display.toLowerCase().contains(proto.toLowerCase());
  final hasCountry = country.isNotEmpty && display.contains(country);
  if (hasProto && hasCountry) return null;
  final parts = [
    if (country.isNotEmpty) country,
    if (proto.isNotEmpty) proto.toUpperCase(),
  ];
  final joined = parts.join(' • ');
  return joined.isEmpty ? null : joined;
}

/// A protocol field value ("ss", "vless", "Shadowsocks") -> the one
/// display label.
String protocolDisplayLabel(String protocol) {
  return _protocolLabels[protocol.trim().toUpperCase()] ?? protocol.trim();
}

/// Strip brand / flag emoji / "**" junk and tidy separators, WITHOUT
/// restructuring anything.
String cleanServerName(String raw) {
  var s = raw;
  s = s.replaceAll(
    RegExp(r'aio[\s_\-]*hub[\s_\-]*psm', caseSensitive: false),
    ' ',
  );
  s = stripFlagEmoji(s);
  s = s.replaceAll(RegExp(r'\*+'), ' ');
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  s = s.replaceAll(RegExp(r'^[\-–—·•|_,;:]+|[\-–—·•|_,;:]+$'), '').trim();
  return s;
}

/// First flag emoji in the text -> its ISO country code ("🇸🇬" ->
/// "SG"), or null when there is none.
String? countryFromFlagEmoji(String text) {
  final indicators = <int>[];
  for (final cp in text.runes) {
    if (cp >= 0x1F1E6 && cp <= 0x1F1FF) indicators.add(cp - 0x1F1E6);
  }
  if (indicators.length < 2) return null;
  final code = String.fromCharCode(65 + indicators[0]) +
      String.fromCharCode(65 + indicators[1]);
  return _countryCodes.containsKey(code) ? code : null;
}

/// Remove flag emoji (regional-indicator pairs / singles) from text.
String stripFlagEmoji(String text) {
  final out = StringBuffer();
  for (final cp in text.runes) {
    if (cp < 0x1F1E6 || cp > 0x1F1FF) out.writeCharCode(cp);
  }
  return out.toString();
}

// =====================================================================
// Shared widgets
// =====================================================================

/// Resolve the effective dark theme for [state]: 'dark' -> true,
/// 'light' -> false, 'system' -> the platform brightness.
bool isDarkTheme(AppState state, BuildContext context) {
  return switch (state.theme) {
    'light' => false,
    'dark' => true,
    _ => MediaQuery.platformBrightnessOf(context) == Brightness.dark,
  };
}

// =====================================================================
// Shared widgets
// =====================================================================

/// The gold button (Components.kt GoldButton): full width, 52 high,
/// rounded 14, accent fill, on-accent bold label.
class GoldButton extends StatelessWidget {
  const GoldButton({
    super.key,
    required this.text,
    required this.onClick,
    required this.palette,
    this.enabled = true,
  });

  final String text;
  final VoidCallback onClick;
  final AccentPalette palette;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: ElevatedButton(
        onPressed: enabled ? onClick : null,
        style: ElevatedButton.styleFrom(
          backgroundColor: palette.accent,
          foregroundColor: palette.onAccent,
          disabledBackgroundColor: palette.accent.withOpacity(0.4),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16),
        ),
        child: Text(
          text,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
        ),
      ),
    );
  }
}

/// A card with the gold-tinted look used all over Home/Servers:
/// 1dp accent border (50% alpha), 16 radius, accent-tinted fill
/// (the palette accent, like Theme.kt's Accent() — NOT the scheme
/// primary, which is the darker text-safe variant in light mode).
class AioCard extends StatelessWidget {
  const AioCard({
    super.key,
    required this.child,
    required this.palette,
    this.accentAlpha = 0.15,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget child;
  final AccentPalette palette;
  final double accentAlpha;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: palette.accent.withOpacity(accentAlpha),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: palette.accent.withOpacity(0.5),
        ),
      ),
      child: child,
    );
  }
}

/// The real AIO HUB PSM logo in a gold-ringed circle (Splash, About,
/// AppHeader). [asset] is the Flutter asset for R.drawable.logo_aiohub
/// ('assets/logo_aiohub.jpg' — main.dart must list it in pubspec).
/// Falls back to a gold "AIO" disc when the asset is missing.
class LogoCircle extends StatelessWidget {
  const LogoCircle({
    super.key,
    required this.size,
    required this.palette,
    this.borderWidth = 2,
    this.asset = 'assets/logo_aiohub.jpg',
  });

  final double size;
  final AccentPalette palette;
  final double borderWidth;
  final String asset;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: palette.accent, width: borderWidth),
      ),
      child: ClipOval(
        child: Image.asset(
          asset,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => Container(
            color: palette.accent.withOpacity(0.2),
            alignment: Alignment.center,
            child: Text(
              'AIO',
              style: TextStyle(
                color: palette.accent,
                fontWeight: FontWeight.bold,
                fontSize: size / 4,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Section header inside the Servers list ("My Servers",
/// "AIO HUB PSM Servers"): titleMedium, bold, primary colour.
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: Theme.of(context).textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.bold,
            color: Theme.of(context).colorScheme.primary,
          ),
    );
  }
}

/// Sub-screen header (v1.4.4): back arrow + title. Every Settings
/// drill-in sub-screen (including Contact) starts with this.
class SubScreenHeader extends StatelessWidget {
  const SubScreenHeader({
    super.key,
    required this.title,
    required this.onBack,
  });

  final String title;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        IconButton(
          onPressed: onBack,
          icon: const Icon(Icons.arrow_back),
          color: scheme.onSurface,
          iconSize: 24,
          constraints: const BoxConstraints.tightFor(width: 40, height: 40),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            title,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: scheme.onSurface,
                ),
          ),
        ),
      ],
    );
  }
}

/// A label above a settings field (SettingsItemLabel).
class SettingsItemLabel extends StatelessWidget {
  const SettingsItemLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 6),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.onSurface,
            ),
      ),
    );
  }
}

/// One switch row (SwitchRow): bold primary label + Switch.
class SwitchRow extends StatelessWidget {
  const SwitchRow({
    super.key,
    required this.label,
    required this.checked,
    required this.onChange,
    required this.palette,
  });

  final String label;
  final bool checked;
  final ValueChanged<bool> onChange;
  final AccentPalette palette;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
          Switch(
            value: checked,
            onChanged: onChange,
            activeThumbColor: palette.accent,
          ),
        ],
      ),
    );
  }
}

/// One Settings menu row (v1.4.4): a multi-colour icon in a tinted
/// disc (icon colour derives from the theme colour + [hueOffset]),
/// a bold title, and a chevron.
class SettingsMenuRow extends StatelessWidget {
  const SettingsMenuRow({
    super.key,
    required this.title,
    required this.icon,
    required this.hueOffset,
    required this.palette,
    required this.darkTheme,
    required this.onClick,
  });

  final String title;
  final IconData icon;
  final double hueOffset;
  final AccentPalette palette;
  final bool darkTheme;
  final VoidCallback onClick;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final iconColor =
        settingsRowIconColor(palette, darkTheme, hueOffset);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: InkWell(
        onTap: onClick,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: palette.accent.withOpacity(0.35),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: iconColor.withOpacity(0.16),
                ),
                child: Icon(icon, color: iconColor, size: 26),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              Icon(
                Icons.chevron_right,
                color: scheme.onSurface.withOpacity(0.65),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A tappable link card (Contact / About): accent-tinted icon disc,
/// bold title, URL in primary colour, chevron. Tapping copies the
/// URL (no url_launcher in this build) — see [copyLink].
class ContactCard extends StatelessWidget {
  const ContactCard({
    super.key,
    required this.title,
    required this.url,
    required this.icon,
    required this.state,
  });

  final String title;
  final String url;
  final IconData icon;
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final palette = accentPalette(state.themeColor);
    final darkTheme = isDarkTheme(state, context);
    final accentText = palette.textFor(darkTheme);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: InkWell(
        onTap: () => copyLink(context, state, url),
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: palette.accent.withOpacity(0.35),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: palette.accent.withOpacity(0.16),
                ),
                child: Icon(icon, color: accentText, size: 26),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Text(
                      url,
                      style: TextStyle(
                        fontSize: 13,
                        color: scheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right,
                color: scheme.onSurface.withOpacity(0.65),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// =====================================================================
// Server rows (ServersScreen)
// =====================================================================

/// Ping text + colour: green < 100ms, gold 100-300ms, red above;
/// "—" when failed, "…" while testing, nothing when never tested.
Widget? pingLine(AppState state, int? ping, bool pingTesting, bool darkTheme) {
  final palette = accentPalette(state.themeColor);
  final String? text;
  Color? color;
  if (pingTesting && ping == null) {
    text = '…';
    color = null;
  } else if (ping == null) {
    return null;
  } else if (ping < 0) {
    text = '—';
    color = null;
  } else {
    text = '$ping ms';
    color = ping < 100
        ? successText(darkTheme)
        : ping < 300
            ? palette.textFor(darkTheme)
            : dangerText(darkTheme);
  }
  return Text(
    '${AppStrings.t(state, 'ping')}: $text',
    style: TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.bold,
      color: color,
    ),
  );
}

/// One feed server row (ServersScreen). Locked when the Backend says
/// so, or when this is a premium server and the device is not
/// premium. Locked servers show a lock, cannot be selected — tapping
/// one offers Redeem.
class ServerRow extends StatelessWidget {
  const ServerRow({
    super.key,
    required this.state,
    required this.server,
    required this.isSelected,
    required this.isFav,
    required this.ping,
    required this.pingTesting,
    required this.onTap,
    required this.onToggleFavorite,
  });

  final AppState state;
  final ServerInfo server;
  final bool isSelected;
  final bool isFav;
  final int? ping;
  final bool pingTesting;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final palette = accentPalette(state.themeColor);
    final darkTheme = isDarkTheme(state, context);
    final scheme = Theme.of(context).colorScheme;
    final locked =
        server.locked || (!server.free && !state.isPremium);
    final displayName = formatServerName(server.name);
    final freeRemaining = state.freeRemainingSeconds;
    return Card(
      color: isSelected
          ? palette.accent.withOpacity(0.18)
          : scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Text(flagEmoji(server.country), style: const TextStyle(fontSize: 24)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayName,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    () {
                      final subtitle = feedServerSubtitle(server);
                      if (subtitle == null) return const SizedBox.shrink();
                      return Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 13,
                          color: scheme.onSurface.withOpacity(0.75),
                        ),
                      );
                    }(),
                    if (!locked) ...[
                      pingLine(state, ping, pingTesting, darkTheme) ??
                          const SizedBox.shrink(),
                      if (server.free && !state.isPremium)
                        Text(
                          freeRemaining > 0
                              ? AppStrings.t(state, 'free_time_left_short',
                                  [formatFreeTimeLeft(freeRemaining)])
                              : AppStrings.t(state, 'free_time_used_up_today'),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: freeRemaining > 0
                                ? successText(darkTheme)
                                : dangerText(darkTheme),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              IconButton(
                onPressed: onToggleFavorite,
                icon: Icon(isFav ? Icons.star : Icons.star_border),
                color: isFav
                    ? palette.textFor(darkTheme)
                    : scheme.onSurface.withOpacity(0.65),
                iconSize: 22,
                constraints:
                    const BoxConstraints.tightFor(width: 36, height: 36),
              ),
              if (locked) ...[
                Icon(Icons.lock, color: palette.textFor(darkTheme)),
                const SizedBox(width: 6),
                Text(
                  AppStrings.t(state, 'premium'),
                  style: TextStyle(
                    color: scheme.primary,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                ),
              ] else if (server.free)
                Text(
                  AppStrings.t(state, 'free'),
                  style: TextStyle(
                    color: successText(darkTheme),
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                ),
              if (isSelected) ...[
                const SizedBox(width: 8),
                Icon(Icons.check, color: palette.textFor(darkTheme)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// One user-added server (v1.3.0). Same look as a feed row — the
/// name, the protocol and the ping — but the key icon instead of a
/// country flag (a custom key has no country) and a delete button
/// instead of a lock/free badge. The raw link is never shown.
/// The protocol IS shown: the native side passes it as metadata
/// (a display label derived from the link scheme) alongside the
/// server name — the link itself never crosses.

/// Protocol sub-line (Screens.kt CustomServerRow, exact logic):
/// the protocol shows as "$proto • $sub" unless the formatted
/// name already carries it, in which case just "$sub".
String _customSubLine(
  AppState state,
  CustomServer custom,
  String? subName,
  String displayName,
) {
  final proto = custom.protocol;
  final base = subName ?? AppStrings.t(state, 'custom_server');
  if (proto.isNotEmpty &&
      displayName.toLowerCase().contains(proto.toLowerCase())) {
    return base;
  }
  return '$proto • $base';
}

class CustomServerRow extends StatelessWidget {
  const CustomServerRow({
    super.key,
    required this.state,
    required this.custom,
    required this.subName,
    required this.isSelected,
    required this.isFav,
    required this.ping,
    required this.pingTesting,
    required this.onTap,
    required this.onToggleFavorite,
    required this.onDelete,
    this.onLongPress,
  });

  final AppState state;
  final CustomServer custom;
  final String? subName;
  final bool isSelected;
  final bool isFav;
  final int? ping;
  final bool pingTesting;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;
  final VoidCallback onDelete;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final palette = accentPalette(state.themeColor);
    final darkTheme = isDarkTheme(state, context);
    final scheme = Theme.of(context).colorScheme;
    final displayName = formatServerName(custom.name);
    return Card(
      color: isSelected
          ? palette.accent.withOpacity(0.18)
          : scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              const Text('🔑', style: TextStyle(fontSize: 24)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayName,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    // Protocol sub-line (Screens.kt CustomServerRow):
                    // the protocol shows unless the formatted name
                    // already carries it.
                    Text(
                      _customSubLine(state, custom, subName, displayName),
                      style: TextStyle(
                        fontSize: 13,
                        color: scheme.onSurface.withOpacity(0.75),
                      ),
                    ),
                    pingLine(state, ping, pingTesting, darkTheme) ??
                        const SizedBox.shrink(),
                  ],
                ),
              ),
              IconButton(
                onPressed: onToggleFavorite,
                icon: Icon(isFav ? Icons.star : Icons.star_border),
                color: isFav
                    ? palette.textFor(darkTheme)
                    : scheme.onSurface.withOpacity(0.65),
                iconSize: 22,
                constraints:
                    const BoxConstraints.tightFor(width: 36, height: 36),
              ),
              IconButton(
                onPressed: onDelete,
                icon: const Icon(Icons.delete),
                color: scheme.onSurface.withOpacity(0.65),
                iconSize: 22,
                constraints:
                    const BoxConstraints.tightFor(width: 36, height: 36),
              ),
              if (isSelected) ...[
                const SizedBox(width: 8),
                Icon(Icons.check, color: palette.textFor(darkTheme)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// =====================================================================
// Dialogs (MainActivity + Screens.kt)
// =====================================================================

/// Back on Home -> exit confirmation. VPN keeps running in background.
/// Returns true when the user confirmed Exit.
Future<bool> showExitConfirmDialog(
  BuildContext context,
  AppState state,
) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(AppStrings.t(state, 'exit_title')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(AppStrings.t(state, 'exit_message')),
          if (state.isConnected) ...[
            const SizedBox(height: 8),
            Text(AppStrings.t(state, 'exit_keep_vpn')),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(AppStrings.t(state, 'cancel')),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(AppStrings.t(state, 'exit')),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// Free-server daily limit: when the day's free hours run out —
/// either by trying to connect to the free server or by being
/// auto-disconnected mid-connection — offer the Redeem screen
/// (unlimited Premium).
class FreeLimitDialog extends StatelessWidget {
  const FreeLimitDialog({
    super.key,
    required this.state,
    required this.onRedeem,
  });

  final AppState state;
  final VoidCallback onRedeem;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(AppStrings.t(state, 'free_time_used_up')),
      content: Text(AppStrings.t(state, 'free_time_used_up_msg')),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppStrings.t(state, 'cancel')),
        ),
        TextButton(
          onPressed: () {
            Navigator.of(context).pop();
            onRedeem();
          },
          child: Text(AppStrings.t(state, 'redeem')),
        ),
      ],
    );
  }
}

/// First-launch permissions intro (v1.4.0): one dialog on the Home
/// screen, then the chain VPN -> notifications -> "Install unknown
/// apps". Shown once ever. Skip, dismiss, or any denial just proceeds
/// without that capability — Home is never blocked.
class FirstLaunchDialog extends StatelessWidget {
  const FirstLaunchDialog({
    super.key,
    required this.state,
    required this.onContinue,
    required this.onSkip,
  });

  final AppState state;
  final VoidCallback onContinue;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        AppStrings.t(state, 'perm_first_launch_title'),
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
      content: Text(AppStrings.t(state, 'perm_first_launch_msg')),
      actions: [
        TextButton(onPressed: onSkip, child: Text(AppStrings.t(state, 'perm_skip'))),
        TextButton(
          onPressed: onContinue,
          child: Text(
            AppStrings.t(state, 'perm_continue'),
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
      ],
    );
  }
}

/// "Install unknown apps" step dialog (first-launch chain step 3).
/// The setting is offered, never opened unannounced.
class InstallAppsDialog extends StatelessWidget {
  const InstallAppsDialog({
    super.key,
    required this.state,
    required this.onOpenSettings,
    required this.onSkip,
  });

  final AppState state;
  final VoidCallback onOpenSettings;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        AppStrings.t(state, 'perm_install_title'),
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
      content: Text(AppStrings.t(state, 'perm_install_msg')),
      actions: [
        TextButton(onPressed: onSkip, child: Text(AppStrings.t(state, 'perm_skip'))),
        TextButton(
          onPressed: onOpenSettings,
          child: Text(
            AppStrings.t(state, 'open_settings'),
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
      ],
    );
  }
}

/// Locked premium server: tapping one offers Redeem / Contact Admin.
class LockedServerDialog extends StatelessWidget {
  const LockedServerDialog({
    super.key,
    required this.state,
    required this.server,
  });

  final AppState state;
  final ServerInfo server;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(formatServerName(server.name)),
      content: Text(AppStrings.t(state, 'premium_locked')),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppStrings.t(state, 'cancel')),
        ),
        TextButton(
          onPressed: () {
            Navigator.of(context).pop();
            copyLink(context, state, TelegramLinks.admin);
          },
          child: Text(AppStrings.t(state, 'contact_admin')),
        ),
      ],
    );
  }
}

/// Delete-one-custom-server confirm dialog.
class DeleteServerDialog extends StatelessWidget {
  const DeleteServerDialog({
    super.key,
    required this.state,
    required this.onDelete,
  });

  final AppState state;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(AppStrings.t(state, 'delete_server_title')),
      content: Text(AppStrings.t(state, 'delete_server_text')),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppStrings.t(state, 'cancel')),
        ),
        TextButton(
          onPressed: () {
            Navigator.of(context).pop();
            onDelete();
          },
          child: Text(AppStrings.t(state, 'delete_server')),
        ),
      ],
    );
  }
}

/// Delete-one-subscription confirm dialog.
class DeleteSubscriptionDialog extends StatelessWidget {
  const DeleteSubscriptionDialog({
    super.key,
    required this.state,
    required this.onDelete,
  });

  final AppState state;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(AppStrings.t(state, 'delete_subscription_title')),
      content: Text(AppStrings.t(state, 'delete_subscription_text')),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppStrings.t(state, 'cancel')),
        ),
        TextButton(
          onPressed: () {
            Navigator.of(context).pop();
            onDelete();
          },
          child: Text(AppStrings.t(state, 'delete_subscription')),
        ),
      ],
    );
  }
}
