// Servers screen (Screens.kt ServersScreen): search, tabs All / Free
// / Premium, per-server ping + ms, favourites sort first, locked
// premium rows (lock icon, tap -> Redeem offer), tap server -> select
// + (if connected to another server) trySwitchServer else select and
// go Home; custom servers section + add-key dialog + subscription
// add/refresh/delete; delete button (and long-press) to delete a
// custom server.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../l10n/strings.dart';
import '../theme.dart';
import 'widgets.dart';

enum ServerCategory { all, free, premium }

extension on ServerCategory {
  bool matches(ServerInfo server) {
    return switch (this) {
      ServerCategory.all => true,
      ServerCategory.free => server.free,
      // A locked free server is premium too — the lock is what the
      // user sees.
      ServerCategory.premium => !server.free || server.locked,
    };
  }
}

class ServersScreen extends StatefulWidget {
  const ServersScreen({
    super.key,
    required this.state,
    required this.onBack,
  });

  final AppState state;
  final VoidCallback onBack;

  @override
  State<ServersScreen> createState() => _ServersScreenState();
}

class _ServersScreenState extends State<ServersScreen> {
  String _query = '';
  ServerCategory _category = ServerCategory.all;
  bool _pingAutoTried = false;
  String? _lastShownCustomError;

  AppState get state => widget.state;

  @override
  Widget build(BuildContext context) {
    final palette = accentPalette(state.themeColor);
    final darkTheme = isDarkTheme(state, context);
    final scheme = Theme.of(context).colorScheme;
    final accentText = palette.textFor(darkTheme);

    // Measure every server's latency once when the list first loads,
    // so the ping is already there when the user looks at it.
    if (!_pingAutoTried &&
        state.servers.isNotEmpty &&
        state.pingMs.isEmpty &&
        !state.pingTesting) {
      _pingAutoTried = true;
      state.testPing();
    }
    // Show a subscription failure once, as a SnackBar.
    if (state.customError != null &&
        state.customError != _lastShownCustomError) {
      _lastShownCustomError = state.customError;
      final msg = switch (state.customError) {
        'invalid_sub_url' => AppStrings.t(state, 'invalid_sub_url'),
        'sub_failed' => AppStrings.t(state, 'sub_failed'),
        'sub_empty' => AppStrings.t(state, 'sub_empty'),
        _ => state.customError!,
      };
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg)),
        );
        state.clearCustomError();
      });
    }

    final query = _query;
    final filtered = state.servers.where((s) {
      if (query.isEmpty) return true;
      final q = query.toLowerCase();
      return s.name.toLowerCase().contains(q) ||
          formatServerName(s.name).toLowerCase().contains(q) ||
          s.country.toLowerCase().contains(q) ||
          s.protocol.toLowerCase().contains(q);
    }).where((s) => _category.matches(s)).toList()
      // Favourites first, then the rest in server order.
      ..sort((a, b) {
        final fa = state.isFavorite(a.name) ? 1 : 0;
        final fb = state.isFavorite(b.name) ? 1 : 0;
        return fb.compareTo(fa);
      });

    // Custom servers: same search, same category tab, favourites first.
    final customFiltered = state.customServers.where((c) {
      if (query.isEmpty) return true;
      final q = query.toLowerCase();
      return c.name.toLowerCase().contains(q) ||
          formatServerName(c.name).toLowerCase().contains(q) ||
          c.toServerInfo().protocol.toLowerCase().contains(q);
    }).where((c) => _category.matches(c.toServerInfo())).toList()
      ..sort((a, b) {
        final fa = state.isFavorite(a.name) ? 1 : 0;
        final fb = state.isFavorite(b.name) ? 1 : 0;
        return fb.compareTo(fa);
      });
    final manualCustoms =
        customFiltered.where((c) => c.subId == null).toList();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                AppStrings.t(state, 'server_list'),
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: scheme.primary,
                    ),
              ),
            ),
            IconButton(
              onPressed: state.testPing,
              icon: state.pingTesting
                  ? SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        color: accentText,
                        strokeWidth: 2.5,
                      ),
                    )
                  : Icon(Icons.speed, color: accentText),
              tooltip: AppStrings.t(state, 'test_ping'),
            ),
            IconButton(
              onPressed: state.refreshServers,
              icon: const Icon(Icons.refresh),
              tooltip: AppStrings.t(state, 'refresh'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        // Category tabs (v1.4.2, trimmed v1.4.7): All / Free /
        // Premium. One horizontal scroll row, gold pill when
        // selected.
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final tab in ServerCategory.values) ...[
                _CategoryTab(
                  label: AppStrings.t(state, switch (tab) {
                    ServerCategory.all => 'tab_all',
                    ServerCategory.free => 'tab_free',
                    ServerCategory.premium => 'tab_premium',
                  }),
                  selected: tab == _category,
                  palette: palette,
                  onTap: () => setState(() => _category = tab),
                ),
                const SizedBox(width: 8),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          onChanged: (v) => setState(() => _query = v),
          decoration: InputDecoration(
            hintText: AppStrings.t(state, 'search_hint'),
            prefixIcon: const Icon(Icons.search),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
        const SizedBox(height: 8),
        // ---- My Servers (v1.3.0): keys the user added ----
        Row(
          children: [
            Expanded(
              child: Text(
                AppStrings.t(state, 'my_servers'),
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: scheme.primary,
                    ),
              ),
            ),
            if (state.subscriptions.isNotEmpty)
              IconButton(
                onPressed:
                    state.subLoading ? null : state.refreshSubscriptions,
                icon: state.subLoading
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          color: accentText,
                          strokeWidth: 2.5,
                        ),
                      )
                    : Icon(Icons.refresh, color: accentText),
                tooltip: AppStrings.t(state, 'refresh_subscriptions'),
                constraints:
                    const BoxConstraints.tightFor(width: 36, height: 36),
              ),
            SizedBox(
              height: 40,
              child: ElevatedButton(
                onPressed: _showAddKeyDialog,
                style: ElevatedButton.styleFrom(
                  backgroundColor: palette.accent,
                  foregroundColor: palette.onAccent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                child: Text(
                  AppStrings.t(state, 'add_key'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              height: 40,
              child: OutlinedButton(
                onPressed: _showAddSubscriptionDialog,
                style: OutlinedButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                child: Text(
                  AppStrings.t(state, 'add_subscription'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        // One header row per subscription, then its servers.
        for (final sub in state.subscriptions) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  sub.name,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: scheme.primary,
                  ),
                ),
              ),
              IconButton(
                onPressed: state.subLoading
                    ? null
                    : () => state.refreshSubscription(sub.id),
                icon: Icon(Icons.refresh, color: accentText),
                tooltip: AppStrings.t(state, 'refresh_subscriptions'),
                constraints:
                    const BoxConstraints.tightFor(width: 36, height: 36),
              ),
              IconButton(
                onPressed: () => _confirmDeleteSub(sub),
                icon: Icon(
                  Icons.delete,
                  color: scheme.onSurface.withOpacity(0.65),
                ),
                tooltip: AppStrings.t(state, 'delete_subscription'),
                constraints:
                    const BoxConstraints.tightFor(width: 36, height: 36),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final custom
              in customFiltered.where((c) => c.subId == sub.id)) ...[
            CustomServerRow(
              state: state,
              custom: custom,
              subName: sub.name,
              isSelected: custom.name == state.selectedServerName,
              isFav: state.isFavorite(custom.name),
              ping: state.pingMs[custom.name],
              pingTesting: state.pingTesting,
              onTap: () => _onCustomTap(custom),
              onToggleFavorite: () =>
                  state.toggleFavorite(custom.name),
              onDelete: () => _confirmDeleteCustom(custom),
              onLongPress: () => _confirmDeleteCustom(custom),
            ),
            const SizedBox(height: 8),
          ],
        ],
        // Pasted keys (no subscription).
        for (final custom in manualCustoms) ...[
          CustomServerRow(
            state: state,
            custom: custom,
            subName: null,
            isSelected: custom.name == state.selectedServerName,
            isFav: state.isFavorite(custom.name),
            ping: state.pingMs[custom.name],
            pingTesting: state.pingTesting,
            onTap: () => _onCustomTap(custom),
            onToggleFavorite: () => state.toggleFavorite(custom.name),
            onDelete: () => _confirmDeleteCustom(custom),
            onLongPress: () => _confirmDeleteCustom(custom),
          ),
          const SizedBox(height: 8),
        ],
        SectionHeader(AppStrings.t(state, 'servers_section')),
        const SizedBox(height: 8),
        if (state.serversLoading)
          const Center(child: CircularProgressIndicator())
        else if (state.serversError.isNotEmpty)
          Column(
            children: [
              Text(AppStrings.t(state, 'error_network')),
              const SizedBox(height: 8),
              GoldButton(
                text: AppStrings.t(state, 'retry'),
                palette: palette,
                onClick: state.refreshServers,
              ),
            ],
          )
        else if (filtered.isEmpty)
          Center(child: Text(AppStrings.t(state, 'no_servers')))
        else
          for (final server in filtered) ...[
            ServerRow(
              state: state,
              server: server,
              isSelected: server.name == state.selectedServerName,
              isFav: state.isFavorite(server.name),
              ping: state.pingMs[server.name],
              pingTesting: state.pingTesting,
              onTap: () => _onServerTap(server),
              onToggleFavorite: () =>
                  state.toggleFavorite(server.name),
            ),
            const SizedBox(height: 8),
          ],
      ],
    );
  }

  Future<void> _onServerTap(ServerInfo server) async {
    final locked = server.locked || (!server.free && !state.isPremium);
    if (locked) {
      await showDialog<void>(
        context: context,
        builder: (_) => LockedServerDialog(state: state, server: server),
      );
      return;
    }
    // Free daily limit used up — the Redeem dialog is shown; stay here.
    if (!state.canConnect(server)) return;
    final switched = await state.trySwitchServer(server);
    if (!switched) {
      await state.selectServer(server.name);
    }
    // Switching: the old connection is being stopped and the new one
    // started — go back to Home and watch it happen.
    widget.onBack();
  }

  Future<void> _onCustomTap(CustomServer custom) async {
    final info = custom.toServerInfo();
    final switched = await state.trySwitchServer(info);
    if (!switched) {
      await state.selectServer(custom.name);
    }
    widget.onBack();
  }

  Future<void> _showAddKeyDialog() async {
    await showDialog<void>(
      context: context,
      builder: (_) => _AddKeyDialog(state: state),
    );
  }

  Future<void> _showAddSubscriptionDialog() async {
    await showDialog<void>(
      context: context,
      builder: (_) => _AddSubscriptionDialog(state: state),
    );
  }

  Future<void> _confirmDeleteCustom(CustomServer custom) async {
    await showDialog<void>(
      context: context,
      builder: (_) => DeleteServerDialog(
        state: state,
        onDelete: () => state.removeCustomServer(custom.id),
      ),
    );
  }

  Future<void> _confirmDeleteSub(Subscription sub) async {
    await showDialog<void>(
      context: context,
      builder: (_) => DeleteSubscriptionDialog(
        state: state,
        onDelete: () => state.removeSubscription(sub.id),
      ),
    );
  }
}

class _CategoryTab extends StatelessWidget {
  const _CategoryTab({
    required this.label,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final AccentPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? palette.accent : scheme.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected
                ? palette.accent
                : scheme.onSurface.withOpacity(0.4),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontWeight: selected ? FontWeight.bold : FontWeight.normal,
            color: selected ? palette.onAccent : scheme.onSurface,
          ),
        ),
      ),
    );
  }
}

/// Paste-one-key dialog (v1.3.0): a vless/vmess/ss/trojan/hysteria2/
/// socks/http link, added to My Servers.
class _AddKeyDialog extends StatefulWidget {
  const _AddKeyDialog({required this.state});

  final AppState state;

  @override
  State<_AddKeyDialog> createState() => _AddKeyDialogState();
}

class _AddKeyDialogState extends State<_AddKeyDialog> {
  final _controller = TextEditingController();
  String? _errorKey;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return AlertDialog(
      title: Text(AppStrings.t(state, 'add_key')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _controller,
            onChanged: (_) => setState(() => _errorKey = null),
            minLines: 3,
            maxLines: 6,
            decoration: InputDecoration(
              hintText: AppStrings.t(state, 'paste_key_hint'),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          Row(
            children: [
              TextButton(
                onPressed: () async {
                  final data =
                      await Clipboard.getData(Clipboard.kTextPlain);
                  final clip = data?.text ?? '';
                  if (clip.isNotEmpty) {
                    _controller.text = clip;
                    setState(() => _errorKey = null);
                  }
                },
                child: Text(AppStrings.t(state, 'paste')),
              ),
            ],
          ),
          if (_errorKey != null)
            Text(
              switch (_errorKey) {
                'empty_key' => AppStrings.t(state, 'empty_key'),
                'invalid_key' => AppStrings.t(state, 'invalid_key'),
                'unsupported_key' =>
                  AppStrings.t(state, 'unsupported_key'),
                'key_already_added' =>
                  AppStrings.t(state, 'key_already_added'),
                _ => _errorKey!,
              },
              style: TextStyle(
                color: dangerText(isDarkTheme(state, context)),
                fontSize: 13,
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppStrings.t(state, 'cancel')),
        ),
        TextButton(
          onPressed: () async {
            final err = await state.addCustomKey(_controller.text);
            if (err == null) {
              if (context.mounted) Navigator.of(context).pop();
            } else {
              setState(() => _errorKey = err);
            }
          },
          child: Text(AppStrings.t(state, 'add')),
        ),
      ],
    );
  }
}

/// Add-a-subscription dialog (v1.3.0): fetches the list from the
/// pasted URL.
class _AddSubscriptionDialog extends StatefulWidget {
  const _AddSubscriptionDialog({required this.state});

  final AppState state;

  @override
  State<_AddSubscriptionDialog> createState() =>
      _AddSubscriptionDialogState();
}

class _AddSubscriptionDialogState extends State<_AddSubscriptionDialog> {
  final _urlController = TextEditingController();
  final _nameController = TextEditingController();
  bool _urlError = false;

  @override
  void dispose() {
    _urlController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return AlertDialog(
      title: Text(AppStrings.t(state, 'add_subscription')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _urlController,
            onChanged: (_) => setState(() => _urlError = false),
            decoration: InputDecoration(
              hintText: AppStrings.t(state, 'sub_url_hint'),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _nameController,
            decoration: InputDecoration(
              hintText: AppStrings.t(state, 'sub_name_hint'),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          if (_urlError) ...[
            const SizedBox(height: 4),
            Text(
              AppStrings.t(state, 'invalid_sub_url'),
              style: TextStyle(
                color: dangerText(isDarkTheme(state, context)),
                fontSize: 13,
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppStrings.t(state, 'cancel')),
        ),
        TextButton(
          onPressed: state.subLoading
              ? null
              : () {
                  final clean = _urlController.text.trim();
                  // https:// only: an http:// sub URL would send
                  // the panel token and the whole server list in
                  // cleartext.
                  if (!clean.startsWith('https://')) {
                    setState(() => _urlError = true);
                    return;
                  }
                  state.addSubscription(
                      _nameController.text, _urlController.text);
                  Navigator.of(context).pop();
                },
          child: Text(AppStrings.t(state, 'add')),
        ),
      ],
    );
  }
}
