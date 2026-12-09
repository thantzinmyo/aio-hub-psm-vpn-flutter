// Home screen (Screens.kt HomeScreen): big power button, selected
// server card (or "tap to select a server" when nothing picked),
// connection status + speeds + duration + current IP, data usage
// (today/total), free-time remaining bar (free servers),
// premium-expiry banner (<= 3 days), favourite star on the IP row.
//
// Connect taps AppState.connect on the selected server (or the
// first-free fallback); Disconnect calls AppState.disconnect.

import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../l10n/strings.dart';
import '../theme.dart';
import 'widgets.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.state,
    required this.onNavigate,
  });

  final AppState state;
  final void Function(String route) onNavigate;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Timer? _ticker;
  bool _ipVisible = false;

  @override
  void initState() {
    super.initState();
    // Duration timer — ticks while connected.
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  /// The server the tunnel is on, if any (for the free-time line).
  ServerInfo? _currentServer() {
    final name = widget.state.vpnServerName;
    if (name.isEmpty) return null;
    for (final c in widget.state.customServers) {
      if (c.name == name) return c.toServerInfo();
    }
    for (final s in widget.state.servers) {
      if (s.name == name) return s;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final palette = accentPalette(state.themeColor);
    final darkTheme = isDarkTheme(state, context);
    final scheme = Theme.of(context).colorScheme;
    final accentText = palette.textFor(darkTheme);

    final connected = state.isConnected;
    final connecting = state.isConnecting;
    // (v1.4.9) Display: only a server the user actually picked —
    // null while disconnected with no selection.
    final selected = state.selectedServerForDisplay();
    // Connect-time server (keeps the free-server fallback).
    final connectServer = state.selectedServer();
    final upSpeed = connected ? state.upBps : 0;
    final downSpeed = connected ? state.downBps : 0;
    final usage = state.usageHistory;
    final freeRemaining = state.freeRemainingSeconds;

    final statusText = switch (state.vpnState) {
      VpnConnection.connected => AppStrings.t(state, 'connected'),
      VpnConnection.connecting => AppStrings.t(state, 'connecting'),
      VpnConnection.blocked => AppStrings.t(state, 'blocked'),
      VpnConnection.error => errorMessage(state, state.vpnErrorCode),
      VpnConnection.disconnected => AppStrings.t(state, 'disconnected'),
    };
    final statusColor = switch (state.vpnState) {
      VpnConnection.connected => successText(darkTheme),
      VpnConnection.blocked || VpnConnection.error => dangerText(darkTheme),
      _ => scheme.onSurface.withOpacity(0.85),
    };

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final durationMs = connected && state.connectedSinceMs > 0
        ? nowMs - state.connectedSinceMs
        : 0;
    final currentServer = _currentServer();
    final showFreeTime = connected &&
        (currentServer?.free ?? false) &&
        !state.isPremium;

    final displayIp = state.currentIp.isEmpty
        ? '—'
        : _ipVisible
            ? state.currentIp
            : maskIp(state.currentIp);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Status (the app name lives in the title bar above).
          Text(
            statusText,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  color: statusColor,
                  fontWeight: FontWeight.bold,
                ),
          ),
          const SizedBox(height: 4),
          Text(
            selected != null ? formatServerName(selected.name) : '',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurface.withOpacity(0.85),
                ),
          ),
          const SizedBox(height: 28),
          // Power zone: gold progress ring around a gradient power
          // button, with the label inside the button.
          SizedBox(
            width: 196,
            height: 196,
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (connecting)
                  SizedBox(
                    width: 196,
                    height: 196,
                    child: CircularProgressIndicator(
                      color: accentText,
                      strokeWidth: 5,
                    ),
                  )
                else
                  CustomPaint(
                    size: const Size(196, 196),
                    painter: _PowerRingPainter(
                      ringColor: palette.accent,
                      ringDimColor: palette.accent.withOpacity(0.22),
                      connected: connected,
                    ),
                  ),
                GestureDetector(
                  onTap: connecting
                      ? null
                      : () {
                          if (connected) {
                            state.disconnect();
                          } else if (connectServer != null) {
                            state.connect(server: connectServer);
                          } else {
                            widget.onNavigate('servers');
                          }
                        },
                  child: Container(
                    width: 150,
                    height: 150,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: connected
                            ? const [Color(0xFF5BE584), successGreen]
                            : [palette.pale, palette.light, palette.accent],
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (connecting)
                          const SizedBox(
                            width: 40,
                            height: 40,
                            child: CircularProgressIndicator(
                              color: Colors.black,
                              strokeWidth: 3,
                            ),
                          )
                        else
                          const Icon(
                            Icons.power_settings_new,
                            size: 44,
                            color: Colors.black,
                          ),
                        const SizedBox(height: 6),
                        Text(
                          connected
                              ? AppStrings.t(state, 'disconnect')
                              : AppStrings.t(state, 'tap_connect'),
                          style: const TextStyle(
                            color: Colors.black,
                            fontWeight: FontWeight.bold,
                            fontSize: 11,
                            letterSpacing: 0.5,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Duration timer — ticks while connected.
          if (connected) ...[
            const SizedBox(height: 12),
            Text(
              '${AppStrings.t(state, 'duration')} · ${formatDuration(durationMs)}',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurface.withOpacity(0.9),
                  ),
            ),
            // Free-server daily limit: while connected to the free
            // server, show how much of the day's 2 hours is left.
            if (showFreeTime) ...[
              const SizedBox(height: 4),
              Text(
                AppStrings.t(state, 'free_time_left',
                    [formatFreeTimeLeft(freeRemaining)]),
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: freeRemaining > 0
                          ? successText(darkTheme)
                          : dangerText(darkTheme),
                    ),
              ),
            ],
          ],
          const SizedBox(height: 24),
          // Selected server card
          InkWell(
            onTap: () => widget.onNavigate('servers'),
            borderRadius: BorderRadius.circular(16),
            child: AioCard(
              palette: palette,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppStrings.t(state, 'selected_server'),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: scheme.primary,
                        ),
                  ),
                  const SizedBox(height: 6),
                  if (selected != null) ...[
                    Builder(builder: (context) {
                      final displayName = formatServerName(selected.name);
                      final showProtocol = !displayName
                          .toLowerCase()
                          .contains(protocolDisplayLabel(selected.protocol)
                              .toLowerCase());
                      return Row(
                        children: [
                          Text(
                            flagEmoji(selected.country),
                            style: const TextStyle(fontSize: 22),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  displayName,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold),
                                ),
                                if (showProtocol &&
                                    protocolDisplayLabel(selected.protocol)
                                        .isNotEmpty)
                                  Text(
                                    protocolDisplayLabel(selected.protocol),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(
                                          color: scheme.onSurface
                                              .withOpacity(0.85),
                                        ),
                                  ),
                              ],
                            ),
                          ),
                          Text(
                            selected.free
                                ? AppStrings.t(state, 'free')
                                : AppStrings.t(state, 'premium'),
                            style: TextStyle(
                              color: selected.free
                                  ? successText(darkTheme)
                                  : accentText,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      );
                    }),
                  ] else
                    Text(AppStrings.t(state, 'tap_to_select')),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          // Speed + IP
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _SpeedBox(
                label: AppStrings.t(state, 'speed_down'),
                bytesPerSec: downSpeed,
                down: true,
                accentText: accentText,
              ),
              _SpeedBox(
                label: AppStrings.t(state, 'speed_up'),
                bytesPerSec: upSpeed,
                down: false,
                accentText: accentText,
              ),
            ],
          ),
          const SizedBox(height: 12),
          // IP address (v1.2.1): masked by default for privacy —
          // only shown when the star is tapped. In-memory only, so
          // the IP is hidden again every time the app opens.
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '${AppStrings.t(state, 'ip_address')}: $displayIp',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurface.withOpacity(0.9),
                    ),
              ),
              const SizedBox(width: 4),
              IconButton(
                onPressed: () => setState(() => _ipVisible = !_ipVisible),
                icon: Icon(
                  _ipVisible ? Icons.star : Icons.star_border,
                  size: 20,
                ),
                color: _ipVisible
                    ? accentText
                    : scheme.onSurface.withOpacity(0.75),
                constraints:
                    const BoxConstraints.tightFor(width: 32, height: 32),
                tooltip: AppStrings.t(
                    state, _ipVisible ? 'hide_ip' : 'show_ip'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // Data usage (v1.4.0): this month + today (down / up),
          // plus the last 7 days with usage.
          AioCard(
            palette: palette,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  AppStrings.t(state, 'data_usage'),
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: scheme.primary,
                      ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        children: [
                          Text(
                            AppStrings.t(state, 'usage_this_month'),
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(
                                  color:
                                      scheme.onSurface.withOpacity(0.7),
                                ),
                          ),
                          Text(
                            '↓ ${formatBytes(usage.monthDown)}',
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(fontWeight: FontWeight.bold),
                            maxLines: 1,
                          ),
                          Text(
                            '↑ ${formatBytes(usage.monthUp)}',
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(fontWeight: FontWeight.bold),
                            maxLines: 1,
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          Text(
                            AppStrings.t(state, 'today'),
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(
                                  color:
                                      scheme.onSurface.withOpacity(0.7),
                                ),
                          ),
                          Text(
                            '↓ ${formatBytes(usage.todayDown)}',
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(fontWeight: FontWeight.bold),
                            maxLines: 1,
                          ),
                          Text(
                            '↑ ${formatBytes(usage.todayUp)}',
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(fontWeight: FontWeight.bold),
                            maxLines: 1,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (usage.recentDays.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    AppStrings.t(state, 'usage_last_7_days'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurface.withOpacity(0.7),
                        ),
                  ),
                  const SizedBox(height: 4),
                  for (final day in usage.recentDays)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          formatUsageDay(day.date),
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(
                                color: scheme.onSurface.withOpacity(0.85),
                              ),
                        ),
                        Text(
                          formatBytes(day.total),
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                ] else if (usage.monthTotal == 0) ...[
                  const SizedBox(height: 6),
                  Text(
                    AppStrings.t(state, 'usage_no_data'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurface.withOpacity(0.7),
                        ),
                  ),
                ],
              ],
            ),
          ),
          // Subscription data (v1.3.1): when the selected server came
          // from a subscription, show its data used / remaining and
          // its expiry, with a refresh.
          Builder(builder: (context) {
            final selectedSub = state.selectedSubscription();
            if (selectedSub == null || !selectedSub.usage.hasData) {
              return const SizedBox.shrink();
            }
            final subUsage = selectedSub.usage;
            return Column(
              children: [
                const SizedBox(height: 16),
                AioCard(
                  palette: palette,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '🔗 ${selectedSub.name}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold),
                            ),
                          ),
                          if (state.subLoading)
                            SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                color: accentText,
                                strokeWidth: 2,
                              ),
                            )
                          else
                            TextButton(
                              onPressed: () =>
                                  state.refreshSubscription(selectedSub.id),
                              child: Text(
                                AppStrings.t(state, 'refresh'),
                                style: TextStyle(
                                  color: accentText,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        AppStrings.t(state, 'sub_data'),
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                      const SizedBox(height: 6),
                      if (subUsage.total > 0) ...[
                        LinearProgressIndicator(
                          value: subUsage.usedFraction,
                          color: accentText,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          AppStrings.t(state, 'sub_used', [
                            formatBytes(subUsage.used),
                            formatBytes(subUsage.total),
                          ]),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        Text(
                          AppStrings.t(state, 'sub_remaining',
                              [formatBytes(subUsage.remaining)]),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                      if (subUsage.expire > 0) ...[
                        const SizedBox(height: 4),
                        Text(
                          AppStrings.t(state, 'sub_expires',
                              [formatSubExpiry(subUsage.expire)]),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            );
          }),
          const SizedBox(height: 20),
          // Premium-expiry warning (v1.2.0): when 3 days or less are
          // left, warn on Home too and offer a one-tap way to reach
          // Admin to renew.
          if (state.isPremium &&
              state.premiumDaysLeft >= 0 &&
              state.premiumDaysLeft <= 3) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: dangerRed.withOpacity(0.12),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: dangerRed.withOpacity(0.6)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    state.premiumDaysLeft <= 0
                        ? AppStrings.t(state, 'premium_expires_today')
                        : AppStrings.t(state, 'premium_expiring',
                            [state.premiumDaysLeft]),
                    style: TextStyle(
                      color: dangerText(darkTheme),
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    AppStrings.t(state, 'premium_renew_msg'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurface.withOpacity(0.9),
                        ),
                  ),
                  const SizedBox(height: 8),
                  GoldButton(
                    text: AppStrings.t(state, 'renew'),
                    palette: palette,
                    onClick: () =>
                        copyLink(context, state, TelegramLinks.admin),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          // Premium state
          if (state.isPremium)
            AioCard(
              palette: palette,
              accentAlpha: 0.28,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '★ ${AppStrings.t(state, 'premium')}',
                    style: TextStyle(
                      color: scheme.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    AppStrings.t(state, 'days_left', [state.premiumDaysLeft]),
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (state.premiumExpiresAt != null)
                    Text(
                      AppStrings.t(state, 'premium_until', [
                        formatExpiryDateTime(state.premiumExpiresAt!),
                      ]),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.onSurface.withOpacity(0.9),
                          ),
                    ),
                ],
              ),
            )
          else
            Card(
              color: scheme.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      AppStrings.t(state, 'not_premium_yet'),
                      style:
                          const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    GoldButton(
                      text: AppStrings.t(state, 'redeem'),
                      palette: palette,
                      onClick: () => widget.onNavigate('redeem'),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
          Text(
            '${AppStrings.t(state, 'servers')}: ${state.servers.length}',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurface.withOpacity(0.75),
                ),
          ),
          // Credits (v1.2.0) — the developer and the shop.
          const SizedBox(height: 20),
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
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

class _SpeedBox extends StatelessWidget {
  const _SpeedBox({
    required this.label,
    required this.bytesPerSec,
    required this.down,
    required this.accentText,
  });

  final String label;
  final int bytesPerSec;
  final bool down;
  final Color accentText;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Row(
          children: [
            Icon(
              down ? Icons.arrow_downward : Icons.arrow_upward,
              size: 16,
              color: accentText,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: scheme.onSurface.withOpacity(0.9),
                  ),
            ),
          ],
        ),
        Text(
          formatSpeed(bytesPerSec),
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 16,
            color: scheme.onSurface,
          ),
        ),
      ],
    );
  }
}

/// Gold progress ring around the power button: dim full circle, and
/// a full gold arc while connected.
class _PowerRingPainter extends CustomPainter {
  _PowerRingPainter({
    required this.ringColor,
    required this.ringDimColor,
    required this.connected,
  });

  final Color ringColor;
  final Color ringDimColor;
  final bool connected;

  @override
  void paint(Canvas canvas, Size size) {
    const strokeWidth = 5.0;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide / 2 - strokeWidth / 2;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = ringDimColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth,
    );
    if (connected) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -3.141592653589793 / 2,
        2 * 3.141592653589793,
        false,
        Paint()
          ..color = ringColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(_PowerRingPainter oldDelegate) =>
      oldDelegate.connected != connected ||
      oldDelegate.ringColor != ringColor;
}
