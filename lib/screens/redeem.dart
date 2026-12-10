// Redeem screen (Screens2.kt RedeemScreen): code field, Redeem
// button, states idle/loading/success/error, last redeemed code
// shown, device ID shown (copyable).

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../l10n/strings.dart';
import '../theme.dart';
import 'widgets.dart';

class RedeemScreen extends StatefulWidget {
  const RedeemScreen({
    super.key,
    required this.state,
    required this.onNavigate,
  });

  final AppState state;
  final void Function(String route) onNavigate;

  @override
  State<RedeemScreen> createState() => _RedeemScreenState();
}

class _RedeemScreenState extends State<RedeemScreen> {
  final _codeController = TextEditingController();
  RedeemStatus _lastStatus = RedeemStatus.idle;

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final palette = accentPalette(state.themeColor);
    final darkTheme = isDarkTheme(state, context);
    final scheme = Theme.of(context).colorScheme;
    final accentText = palette.textFor(darkTheme);
    final redeemState = state.redeemState;

    // Clear the input field after a successful redeem.
    if (redeemState.status != _lastStatus) {
      _lastStatus = redeemState.status;
      if (redeemState.status == RedeemStatus.success &&
          _codeController.text.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _codeController.clear();
        });
      }
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppStrings.t(state, 'redeem_code'),
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
          ),
          const SizedBox(height: 16),
          // Premium status on this screen too (v1.1.1).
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
                      AppStrings.t(state, 'free_plan'),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Text(
                      AppStrings.t(state, 'not_premium_yet'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.onSurface.withOpacity(0.75),
                          ),
                    ),
                  ],
                ),
              ),
            ),
          // Premium-expiry warning — moved from Home (Alexander's
          // word: this card lives on Redeem ONLY, never on Home).
          // Shown when 3 days or less are left, with a one-tap way
          // to reach Admin to renew.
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
            const SizedBox(height: 20),
          ],
          const SizedBox(height: 20),
          // Device ID — the admin generates codes for THIS id.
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
                    AppStrings.t(state, 'device_id'),
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          state.deviceId,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      IconButton(
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: state.deviceId),
                          );
                          if (context.mounted) showCopied(context, state);
                        },
                        icon: const Icon(Icons.content_copy),
                        tooltip: AppStrings.t(state, 'copy'),
                      ),
                    ],
                  ),
                  Text(
                    AppStrings.t(state, 'one_device_note'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurface.withOpacity(0.75),
                        ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _codeController,
            onChanged: (v) {
              final filtered = v.toUpperCase().replaceAll(
                    RegExp(r'[^A-Z0-9\-]'),
                    '',
                  );
              if (filtered != v) {
                _codeController.value = TextEditingValue(
                  text: filtered,
                  selection:
                      TextSelection.collapsed(offset: filtered.length),
                );
              }
            },
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
              labelText: AppStrings.t(state, 'redeem_code'),
              hintText: AppStrings.t(state, 'redeem_hint'),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          const SizedBox(height: 12),
          GoldButton(
            text: AppStrings.t(state, 'redeem_button'),
            palette: palette,
            onClick: () => state.redeem(_codeController.text),
            enabled: redeemState.status != RedeemStatus.loading,
          ),
          const SizedBox(height: 12),
          switch (redeemState.status) {
            RedeemStatus.loading => Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator(color: accentText),
                  ),
                  const SizedBox(width: 8),
                  Text(AppStrings.t(state, 'redeeming')),
                ],
              ),
            RedeemStatus.success => Text(
                AppStrings.t(state, 'redeem_success',
                    [redeemState.daysLeft ?? 0]),
                style: TextStyle(
                  color: successText(darkTheme),
                  fontWeight: FontWeight.bold,
                ),
              ),
            RedeemStatus.error => Text(
                switch (redeemState.message) {
                  'network' => AppStrings.t(state, 'error_network'),
                  'empty_code' => AppStrings.t(state, 'empty_code'),
                  _ => redeemState.message ?? '',
                },
                style: TextStyle(
                  color: dangerText(darkTheme),
                  fontWeight: FontWeight.bold,
                ),
              ),
            RedeemStatus.idle => const SizedBox.shrink(),
          },
          const SizedBox(height: 20),
          // The code this device redeemed (already used).
          if (state.lastRedeemedCode.isNotEmpty) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: palette.accent.withOpacity(0.12),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppStrings.t(state, 'your_code'),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: scheme.primary,
                        ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          state.lastRedeemedCode,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      IconButton(
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: state.lastRedeemedCode),
                          );
                          if (context.mounted) showCopied(context, state);
                        },
                        icon: const Icon(Icons.content_copy),
                        tooltip: AppStrings.t(state, 'copy'),
                      ),
                    ],
                  ),
                  Text(
                    AppStrings.t(state, 'code_used_note'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurface.withOpacity(0.75),
                        ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
          ],
          SizedBox(
            width: double.infinity,
            height: 52,
            child: OutlinedButton(
              onPressed: () => copyLink(context, state, TelegramLinks.admin),
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: Text(
                AppStrings.t(state, 'buy_code'),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
