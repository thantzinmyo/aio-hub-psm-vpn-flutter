# Flutter port — MethodChannel contract (Dart <-> Kotlin plugin)

Channel: `com.aiohub.psm.vpn/vpn` (MethodChannel)
Events: `com.aiohub.psm.vpn/vpn-events` (EventChannel — pushes a full `getVpnState` snapshot on every VpnManager.state change, free-limit flag change, and IP change. Dart also polls `getVpnState` every 1s while connected for speeds.)

## Security rule
Server LINKS never cross to Dart. The plugin strips `link` from every server map. Dart connects by NAME only; the native side resolves the link. Custom-server links likewise never leave native code — they live in the native vault (CustomServerStore, EncryptedSharedPreferences "aiohub_custom") and Dart holds only metadata (name, protocol label, subscription URL).

## Thin bridge ("full Flutter code" standard)
Dart owns ALL app logic now. The plugin is pure MethodChannel / EventChannel forwarding to the VPN ENGINE ONLY (VpnManager / AioVpnService / VpnCore, the server cache, the native link vault, the subscription fetcher). The Dart services are:

- `lib/services/api_client.dart` — Backend API: redeem, getStatus, reportKey, update check (plain JSON over HTTPS, with the V2Ray SOCKS proxy route while connected — port of `vpnAwareProxySelector`). **TLS pinning gap (disclosed, same as the Windows app):** Dart's HttpClient exposes only the leaf certificate, so the OkHttp intermediate pin (Cloudflare WE1) cannot be done here; these calls use the system trust store. The native getServers path keeps the pin.
- `lib/services/custom_store.dart` — custom-server / subscription METADATA store (shared_preferences). Links stay in the native vault.
- `lib/services/usage_history.dart` — per-day usage history (shared_preferences, same `day:yyyy-MM-dd` key format as the Kotlin side, but in Flutter's own prefs file — history starts fresh on the Flutter build).
- `lib/services/ping_service.dart` — TCP ping via `Socket.connect` over the native endpoints.
- `lib/services/update_checker.dart` — update check. **DISABLED in this test build** — the Flutter port has no published update.json yet and the Backend serves the Kotlin v1.5.0 manifest (versionCode 36).
- `lib/services/premium_reminder.dart` — premium-expiry notification (flutter_local_notifications, channel `aiohub_premium`, at most once a day, 3 days or less left; tap opens Redeem).
- `lib/services/crash_reporter.dart` + `lib/screens/crash_screen.dart` — Dart crash handling. LIMIT: only Dart/Flutter errors are caught; a native crash (Go core `os.Exit`, JNI) cannot show UI — the native handler still writes `aiohub-crash.txt`.
- `lib/services/app_log.dart` — debug-only logging (never log links/codes).

NOT moved (genuinely need native — proven, not assumed):
- `ApiClient.reportFreeUsage` stays native: VpnManager calls it from the service while the VPN runs, even when the Flutter UI is dead — Dart cannot run then, so moving it would let the Backend's free-used total lag and weaken the 2h/day backstop (the backend sync is what prevents data-clear abuse).
- `util/MemorySharedPreferences.kt` stays: it is the fail-CLOSED fallback for ServerCache (the native server cache, part of the getServers path) — a broken Keystore must never downgrade cached premium links to plaintext prefs.
- `util/AppLog.kt` stays: every staying engine file (VpnCore, VpnManager, AioVpnService, HevTunnel, BootReceiver, Security, UpdateDownloadReceiver, AioHubFlutterApp, VpnPlugin) logs through it.

## Methods (Dart -> native)
- `getDeviceId()` -> String — `AIO-<ANDROID_ID>` (native DeviceIdStore).
- `getPrefs()` -> Map — all PreferencesStore values: language, theme, themeColor, autoConnect, killSwitch, customDns, splitTunnelApps, selectedServerName, premiumDaysLeft, premiumExpiresAt, lastRedeemedCode, favoriteServers (comma string).
- `setPref({key, value})` -> void — value String/bool/int.
- `loadCachedServers()` -> `{servers: [...], isPremium: bool}` | null.
- `refreshServers()` -> `{ok, servers, isPremium, error?}` — failure keeps last-known list (native ServerRepository.refresh returns failure on ok=false).
- `connect({name})` -> `{ok, error?, permissionNeeded?}` — native resolves name (custom -> feed -> free fallback), enforces free limit / rooted / locked via VpnManager.start. If VPN permission not yet granted, the plugin launches the system prepare intent, stores the pending server, returns `permissionNeeded: true`; on RESULT_OK it starts the tunnel; on cancel it pushes an error event. Dart must NOT show its own permission UI.
- `disconnect()` -> void.
- `getVpnState()` -> `{state: disconnected|connecting|connected|blocked|error, serverName, upBps, downBps, errorCode?, connectedSince, currentIp, sessionDown, sessionUp, todayDown, todayUp, freeUsedSeconds, freeRemainingSeconds, freeLimitReached}`.
- `selectServer({name})` -> void (persists selected name; empty string clears).
- `getSelectedServer()` -> String.
- `getCustomServers()` -> List of `{id, name, protocol, source, subId, addedAt}` (NO link). **MIGRATION-ONLY read** — used once by CustomStore.init() when Dart's store is empty; Dart owns the list afterwards.
- `addCustomKey({link})` -> `{ok, error?, name?, id?, protocol?}` — error keys: empty_key / invalid_key / unsupported_key / key_already_added. The native side validates the link and stores it in the vault; Dart persists the returned metadata and sends the key-add report itself.
- `removeCustomServer({id})` -> void.
- `getSubscriptions()` -> List of `{id, name, url, lastRefresh, usage: {upload, download, total, expire}}` (usage fields per CustomServers.kt SubUsage; 0/null when the panel sends none). **MIGRATION-ONLY read** (see getCustomServers).
- `addSubscription({name, url})` -> `{ok, error?, sub?, servers?}` — invalid_sub_url / sub_empty / sub_failed. Returns the created sub + the imported servers' metadata. Dart persists them and sends the sub-add report itself.
- `refreshSubscription({id})` -> `{ok, error?, sub?, servers?}` — returns the updated sub + the imported servers' metadata.
- `removeSubscription({id})` -> void.
- `getServerEndpoints()` -> List of `{name, host, port, protocol}` — ping metadata ONLY (no link, no credentials) for every server with a link; locked servers (no link) are skipped. Used by the Dart PingService.
- `getInstalledApps()` -> List of `{label, packageName, icon}` — launcher apps only, own package skipped, sorted by label; icon is a 96px PNG (empty bytes when unreadable). Split-tunnel app picker.
- `syncFreeUsed({seconds})` -> void — thin forwarding for the Dart status call: adopts the Backend's free-used total into the service's local counter.
- `dismissFreeLimit()` -> void.
- `getAppVersion()` -> `{versionCode, versionName}` (BuildConfig).
- `prepareVpnPermission()` -> `{needed, granted}` — first-launch chain step 1: launches the prepare intent when needed; result arrives via the events channel as a state snapshot (and `getVpnState` stays disconnected on cancel).
- `requestNotificationPermission()` -> void — API 33+ POST_NOTIFICATIONS; result ignored (informational only).
- `canRequestPackageInstalls()` -> bool; `openInstallAppsSettings()` -> void — first-launch chain step 3 (in-app updater allowance; asked once, never blocks Home).

### Removed from the plugin (moved to Dart — calling them returns notImplemented)
`getStatus`, `redeem`, `getUsageHistory`, `testPing`, `getUpdateInfo` — see the Dart services above.

## Server map (Dart side — NO link field)
`{name, country, protocol, free, locked}`

## Custom-server map (Dart side — NO link field)
`{id, name, protocol, source, subId, addedAt}` — `protocol` is the native display label (e.g. "VMess", "VLESS", "SS"), derived from the link scheme natively, so custom rows show it exactly like the Kotlin CustomServerRow.

## VpnState codes (errorCode values from VpnManager)
`core_start`, `device_not_secure`, `server_config`, `free_limit`, `vpn_permission`, `unsupported_protocol`, `hev_missing`, `hev_start_failed`.

## Dart architecture
- `lib/main.dart` — entry, AppState (ChangeNotifier), bottom nav (Home / Servers / Redeem / Settings) + sub-routes (settings/appearance, settings/connection, settings/split-tunnel, settings/about, contact) + crash screen.
- `lib/app_state.dart` — AppState; owns the Dart services (ApiClient, CustomStore, UsageHistoryService, PingService, UpdateChecker, PremiumReminder) and the thin VpnApi bridge.
- `lib/services/vpn_api.dart` — MethodChannel wrapper + EventChannel listener + 1s poll while connected.
- `lib/services/api_client.dart`, `custom_store.dart`, `usage_history.dart`, `ping_service.dart`, `update_checker.dart`, `premium_reminder.dart`, `crash_reporter.dart`, `app_log.dart` — the moved app logic.
- `lib/l10n/strings.dart` — Myanmar + English maps, copied from the Kotlin app's res/values/strings.xml + res/values-my/strings.xml, plus port-only extra keys (crash screen, split-tunnel empty state, test-build update message).
- `lib/theme.dart` — gold/black premium theme, 5 accent palettes (gold/red/blue/jade/thingyan), dark/light/system. Home is ALWAYS gold + black (brand design); GradientBackground (animated network) + AppHeader (Title Bar) wrap every route except Splash.
- `lib/screens/` — home.dart, servers.dart, redeem.dart, settings.dart (+ appearance, connection, split_tunnel, about, contact), splash.dart, widgets.dart, crash_screen.dart.
- Dependencies: flutter, provider ^6.1.2, shared_preferences ^2.5.6, flutter_local_notifications ^23.0.4 (+ flutter_test, flutter_lints dev). No url_launcher by design — links are copied, never opened.

## Kotlin files left (the VPN engine ONLY)
`AioHubFlutterApp.kt` (Application.onCreate: setContext + GeoAssets + crash-file write), `MainActivity.kt` (FlutterActivity), `VpnPlugin.kt` (thin bridge), `vpn/AioVpnService.kt`, `vpn/VpnCore.kt` (libv2ray Go bridge + ServerLinkParser), `vpn/HevTunnel.kt`, `vpn/VpnManager.kt`, `vpn/BootReceiver.kt`, `security/Security.kt` (+ DeviceSecurity), `data/Api.kt` (getServers + reportFreeUsage only, SubscriptionClient, DeviceIdStore, PreferencesStore, ServerCache, ServerRepository), `data/CustomServers.kt` (native link vault + link parsing), `data/UpdateDownloadReceiver.kt`, `util/AppLog.kt`, `util/MemorySharedPreferences.kt` (fail-closed fallback for ServerCache). Deleted in the move: `CrashActivity.kt`, `data/UsageHistory.kt`, `data/PremiumReminder.kt`, `data/UpdateChecker.kt`, `vpn/PingTester.kt`, `TelegramLinks.kt`.
