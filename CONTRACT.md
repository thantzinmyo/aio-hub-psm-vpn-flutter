# Flutter port — MethodChannel contract (Dart <-> Kotlin plugin)

Channel: `com.aiohub.psm.vpn/vpn` (MethodChannel)
Events: `com.aiohub.psm.vpn/vpn-events` (EventChannel — pushes a full `getVpnState` snapshot on every VpnManager.state change, free-limit flag change, and IP change. Dart also polls `getVpnState` every 1s while connected for speeds.)

## Security rule
Server LINKS never cross to Dart. The plugin strips `link` from every server map. Dart connects by NAME only; the native side resolves the link. Custom-server links likewise never leave native code.

## Methods (Dart -> native)
- `getDeviceId()` -> String — `AIO-<ANDROID_ID>` (native DeviceIdStore).
- `getPrefs()` -> Map — all PreferencesStore values: language, theme, themeColor, autoConnect, killSwitch, customDns, splitTunnelApps, selectedServerName, premiumDaysLeft, premiumExpiresAt, lastRedeemedCode, favoriteServers (comma string).
- `setPref({key, value})` -> void — value String/bool/int.
- `loadCachedServers()` -> `{servers: [...], isPremium: bool}` | null.
- `refreshServers()` -> `{ok, servers, isPremium, error?}` — failure keeps last-known list (native ServerRepository.refresh returns failure on ok=false).
- `getStatus()` -> `{ok, isPremium, daysLeft, expiresAt, freeUsedSeconds, freeRemainingSeconds, error?}`.
- `redeem({code})` -> `{ok, isPremium, daysLeft, expiresAt, error?, messageMy?}`.
- `connect({name})` -> `{ok, error?, permissionNeeded?}` — native resolves name (custom -> feed -> free fallback), enforces free limit / rooted / locked via VpnManager.start. If VPN permission not yet granted, the plugin launches the system prepare intent, stores the pending server, returns `permissionNeeded: true`; on RESULT_OK it starts the tunnel; on cancel it pushes an error event. Dart must NOT show its own permission UI.
- `disconnect()` -> void.
- `getVpnState()` -> `{state: disconnected|connecting|connected|blocked|error, serverName, upBps, downBps, errorCode?, connectedSince, currentIp, sessionDown, sessionUp, todayDown, todayUp, freeUsedSeconds, freeRemainingSeconds, freeLimitReached}`.
- `selectServer({name})` -> void (persists selected name; empty string clears).
- `getSelectedServer()` -> String.
- `getCustomServers()` -> List of `{id, name, source, subId}` (NO link).
- `addCustomKey({link})` -> `{ok, error?}` — error keys: empty_key / invalid_key / unsupported_key / key_already_added. Returns created name on success: `{ok: true, name}`.
- `removeCustomServer({id})` -> void.
- `getSubscriptions()` -> List of `{id, name, url, lastRefresh, usage: {upload, download, total, expire}}` (usage fields per CustomServers.kt SubUsage; 0/null when the panel sends none).
- `addSubscription({name, url})` -> `{ok, error?}` — invalid_sub_url / sub_empty / sub_failed. Returns created sub on success.
- `refreshSubscription({id})` -> `{ok, error?}`.
- `removeSubscription({id})` -> void.
- `testPing()` -> Map name -> ms (-1 = failed). Native PingTester on feed + custom servers.
- `getUsageHistory()` -> `{todayDown, todayUp, monthDown, monthUp, last7: [{date, down, up}]}` (per UsageHistory.kt).
- `dismissFreeLimit()` -> void.
- `getUpdateInfo()` -> `{available: false}` — DISABLED in the Flutter test build (the Kotlin update flow targets the Kotlin v1.5.0 release). Contact "Check for Updates" shows a test-build message instead.
- `getAppVersion()` -> `{versionCode, versionName}` (BuildConfig).
- `prepareVpnPermission()` -> `{needed, granted}` — first-launch chain step 1: launches the prepare intent when needed; result arrives via the events channel as a state snapshot (and `getVpnState` stays disconnected on cancel).
- `requestNotificationPermission()` -> void — API 33+ POST_NOTIFICATIONS; result ignored (informational only).
- `canRequestPackageInstalls()` -> bool; `openInstallAppsSettings()` -> void — first-launch chain step 3 (in-app updater allowance; asked once, never blocks Home).

## Server map (Dart side — NO link field)
`{name, country, protocol, free, locked}`

## VpnState codes (errorCode values from VpnManager)
`core_start`, `device_not_secure`, `server_config`, `free_limit`, `vpn_permission`, `unsupported_protocol`, `hev_missing`, `hev_start_failed`.

## Dart architecture
- `lib/main.dart` — entry, AppState (ChangeNotifier), bottom nav (Home / Servers / Redeem / Settings) + sub-routes (settings/appearance, settings/connection, settings/split-tunnel, settings/about, contact).
- `lib/services/vpn_api.dart` — MethodChannel wrapper + EventChannel listener + 1s poll while connected.
- `lib/l10n/strings.dart` — Myanmar + English maps, copied from the Kotlin app's res/values/strings.xml + res/values-my/strings.xml.
- `lib/theme.dart` — gold/black premium theme, 5 accent palettes (gold/red/blue/jade/thingyan), dark/light/system.
- `lib/screens/` — home.dart, servers.dart, redeem.dart, settings.dart (+ appearance, connection, split_tunnel, about, contact), splash.dart, widgets.dart.
- Dependencies: flutter, provider ^6.1.2 (+ flutter_lints dev). No shared_preferences / secure storage — prefs and custom servers live natively.
