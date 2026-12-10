// PremiumReminder — Dart port of data/PremiumReminder.kt.
//
// Posts a notification when the user's Premium is about to run out
// (3 days or less left). Tapping it opens the Redeem screen (where
// the expiry card with the renew button lives) — the Kotlin app
// opened the Admin's Telegram chat directly; this port has no
// url_launcher by design (links are copied, never opened), so the
// in-app renewal path is the tap target instead. The caller
// (AppState.refreshStatus) only fires this at most once a day, so
// the user is not spammed every time the app opens.
//
// Delivery is via flutter_local_notifications (a Dart plugin) on
// the "aiohub_premium" channel. The once-a-day gate lives in
// shared_preferences ("last_expiry_notif_date", same key name as
// the Kotlin PreferencesStore).

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

class PremiumReminder {
  static const String _channelId = 'aiohub_premium';
  static const int _notifId = 2001;
  static const String _keyLastNotifDate = 'last_expiry_notif_date';
  static const String tapPayloadRedeem = 'redeem';

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _initialised = false;

  /// Initialise the plugin once (call from main()). [onTapRedeem]
  /// runs when the user taps the reminder notification.
  Future<void> init({
    required String channelName,
    required String channelDescription,
    void Function()? onTapRedeem,
  }) async {
    if (_initialised) return;
    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const settings = InitializationSettings(android: androidSettings);
    await _plugin.initialize(
      settings: settings,
      onDidReceiveNotificationResponse: (response) {
        if (response.payload == tapPayloadRedeem) {
          onTapRedeem?.call();
        }
      },
    );
    // Create the channel explicitly so its name/description match
    // the Kotlin channel (PremiumReminder.createChannel).
    await _plugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(
          AndroidNotificationChannel(
            _channelId,
            channelName,
            description: channelDescription,
            importance: Importance.defaultImportance,
          ),
        );
    _initialised = true;
  }

  /// Maybe post the expiry reminder. Fires only when [daysLeft] is
  /// 0..3 and no reminder was posted today yet. Returns true when a
  /// notification was posted.
  Future<bool> maybeNotify({
    required int daysLeft,
    required String title,
    required String bodyToday,
    required String bodyDays,
  }) async {
    if (daysLeft < 0 || daysLeft > 3) return false;
    final prefs = await SharedPreferences.getInstance();
    final today = _todayString();
    if (prefs.getString(_keyLastNotifDate) == today) return false;
    if (!_initialised) return false;
    final body = daysLeft <= 0
        ? bodyToday
        : bodyDays.replaceFirst('%1\$d', daysLeft.toString());
    await _plugin.show(
      id: _notifId,
      title: title,
      body: body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          title,
          importance: Importance.defaultImportance,
          autoCancel: true,
        ),
      ),
      payload: tapPayloadRedeem,
    );
    await prefs.setString(_keyLastNotifDate, today);
    return true;
  }

  String _todayString() {
    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return '${now.year}-$m-$d';
  }
}
