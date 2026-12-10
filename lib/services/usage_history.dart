// UsageHistory — Dart port of data/UsageHistory.kt (per-day data
// usage history for the Data Usage card).
//
// STORAGE: shared_preferences, one entry per day with the SAME key
// format as the Kotlin side — "day:2026-12-09" -> "123456,7890"
// (down bytes, up bytes) — but in Flutter's own prefs file, so the
// history starts fresh on the Flutter build (the native
// "aiohub_usage_history" file is not readable from Dart). The last
// 90 days are kept; older days are pruned on load and on every
// rollover. Writes are throttled to at most once every 30s while
// connected, plus a flush on disconnect, so a crash loses at most
// ~30s of counting.
//
// FEEDING: unlike the Kotlin side — where AioVpnService fed every
// second's bytes directly — Dart records from AppState's 1s poll:
// the sessionDown/sessionUp DELTAS from the getVpnState snapshot.
// The VpnManager today counters (todayDown/todayUp in the same
// snapshot) are the authoritative cumulative totals, so the service
// tops today up to them whenever it is behind — that covers the
// bytes carried while the app was dead (the service keeps counting
// natively; Dart only sees the app-alive deltas).
//
// ROLLOVER: the current day is checked on every record(). At
// midnight the in-memory day flips and the new day starts at 0; a
// month boundary needs no special case — the month total is the sum
// of this month's "yyyy-MM-*" day keys.
//
// UPGRADE SEED: on the very first load, if today has no history
// entry yet, today is seeded from the VpnManager today counters
// (same date only) — so usage from earlier today is not lost.

import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import 'app_log.dart';

int _asInt(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? 0;
  return 0;
}

String _todayString() {
  final now = DateTime.now();
  final m = now.month.toString().padLeft(2, '0');
  final d = now.day.toString().padLeft(2, '0');
  return '${now.year}-$m-$d';
}

String _daysAgoString(int daysAgo) {
  final then = DateTime.now().subtract(Duration(days: daysAgo));
  final m = then.month.toString().padLeft(2, '0');
  final d = then.day.toString().padLeft(2, '0');
  return '${then.year}-$m-$d';
}

/// One day's carried bytes (down + up).
class UsageDay {
  const UsageDay({required this.date, this.down = 0, this.up = 0});

  factory UsageDay.fromMap(Map<dynamic, dynamic> m) {
    return UsageDay(
      date: (m['date'] ?? '').toString(),
      down: _asInt(m['down']),
      up: _asInt(m['up']),
    );
  }

  final String date; // "yyyy-MM-dd"
  final int down;
  final int up;
  int get total => down + up;
}

/// Everything the Data Usage card shows.
class UsageHistory {
  const UsageHistory({
    this.todayDown = 0,
    this.todayUp = 0,
    this.monthDown = 0,
    this.monthUp = 0,
    this.recentDays = const [],
  });

  final int todayDown;
  final int todayUp;
  final int monthDown;
  final int monthUp;

  /// Last 7 days with usage, most recent first, excluding today.
  final List<UsageDay> recentDays;

  int get todayTotal => todayDown + todayUp;
  int get monthTotal => monthDown + monthUp;
}

class UsageHistoryService {
  static const String _keyDayPrefix = 'day:';
  static const int _maxDays = 90;
  static const Duration _persistThrottle =
      Duration(milliseconds: 30000);

  SharedPreferences? _prefs;

  bool _initialised = false;
  String _currentDay = '';

  /// date ("yyyy-MM-dd") -> that day's totals, in memory.
  final Map<String, UsageDay> _days = {};

  /// Days changed since the last persist (written by _persist()).
  final Set<String> _dirtyDays = {};

  /// Day keys deleted by pruning since the last persist.
  final Set<String> _prunedKeys = {};

  DateTime _lastPersistAt =
      DateTime.fromMillisecondsSinceEpoch(0);

  UsageHistory _snapshot = const UsageHistory();
  UsageHistory get snapshot => _snapshot;

  /// Load the history. [seedTodayDown]/[seedTodayUp] are the
  /// VpnManager today counters from the getVpnState snapshot — used
  /// for the first-load seed (see the file header).
  Future<void> init({
    int seedTodayDown = 0,
    int seedTodayUp = 0,
  }) async {
    if (_initialised) return;
    _prefs = await SharedPreferences.getInstance();
    final prefs = _prefs!;
    final today = _todayString();
    final oldestKept = _daysAgoString(_maxDays - 1);
    for (final key in prefs.getKeys()) {
      if (!key.startsWith(_keyDayPrefix)) continue;
      final date = key.substring(_keyDayPrefix.length);
      if (date.compareTo(oldestKept) < 0) {
        _prunedKeys.add(key);
        continue;
      }
      final parsed = _parseDayValue(prefs.getString(key) ?? '');
      if (parsed == null) continue;
      _days[date] = UsageDay(
        date: date,
        down: parsed.$1,
        up: parsed.$2,
      );
    }
    _currentDay = today;
    if (!_days.containsKey(today)) {
      // First run (or first run of the day): seed today from the
      // VpnManager counters so usage from before this update is
      // not lost. Only when the counters are really today's — the
      // snapshot values always are (VpnManager resets at midnight).
      if (seedTodayDown > 0 || seedTodayUp > 0) {
        _days[today] =
            UsageDay(date: today, down: seedTodayDown, up: seedTodayUp);
        _dirtyDays.add(today);
      }
    }
    _prune();
    await _persist();
    _lastPersistAt = DateTime.now();
    _initialised = true;
    _refreshSnapshot();
  }

  /// Add one stats-poll tick's bytes (called once a second while
  /// connected, with the sessionDown/sessionUp deltas). Zero ticks
  /// are ignored. [managerTodayDown]/[managerTodayUp] are the
  /// VpnManager today counters from the same snapshot — today is
  /// topped up to them whenever it is behind (bytes carried while
  /// the app was dead).
  Future<void> record(
    int downBytes,
    int upBytes, {
    int managerTodayDown = 0,
    int managerTodayUp = 0,
  }) async {
    if (!_initialised) return;
    if (downBytes <= 0 && upBytes <= 0 &&
        managerTodayDown <= 0 && managerTodayUp <= 0) {
      return;
    }
    _rolloverIfNeeded();
    final today = _days[_currentDay] ??
        UsageDay(date: _currentDay, down: 0, up: 0);
    var down = today.down + (downBytes > 0 ? downBytes : 0);
    var up = today.up + (upBytes > 0 ? upBytes : 0);
    // Top-up to the authoritative native counters.
    if (managerTodayDown > down) down = managerTodayDown;
    if (managerTodayUp > up) up = managerTodayUp;
    if (down != today.down || up != today.up) {
      _days[_currentDay] = UsageDay(date: _currentDay, down: down, up: up);
      _dirtyDays.add(_currentDay);
      _refreshSnapshot();
    }
    final now = DateTime.now();
    if (now.difference(_lastPersistAt) >= _persistThrottle) {
      await _persist();
      _lastPersistAt = now;
    }
  }

  /// Persist any unflushed bytes now (called on disconnect).
  Future<void> flush() async {
    if (!_initialised) return;
    if (_dirtyDays.isNotEmpty || _prunedKeys.isNotEmpty) {
      await _persist();
      _lastPersistAt = DateTime.now();
    }
  }

  /// Midnight (or a clock change): flip to the new day, prune old days.
  void _rolloverIfNeeded() {
    final today = _todayString();
    if (today == _currentDay) return;
    _currentDay = today;
    _days.putIfAbsent(
      today,
      () => UsageDay(date: today, down: 0, up: 0),
    );
    _prune();
    // The new day and any pruning must reach disk even if the 30s
    // throttle has not elapsed — a day boundary is rare.
    unawaited(_persist());
    _lastPersistAt = DateTime.now();
  }

  /// Drop days older than the 90-day window.
  void _prune() {
    final oldestKept = _daysAgoString(_maxDays - 1);
    final stale = _days.keys
        .where((date) => date.compareTo(oldestKept) < 0)
        .toList();
    for (final date in stale) {
      _days.remove(date);
      _prunedKeys.add(_keyDayPrefix + date);
    }
  }

  Future<void> _persist() async {
    final prefs = _prefs;
    if (prefs == null) return;
    try {
      for (final date in _dirtyDays) {
        final day = _days[date];
        if (day == null) continue;
        await prefs.setString(
          _keyDayPrefix + date,
          '${day.down},${day.up}',
        );
      }
      for (final key in _prunedKeys) {
        await prefs.remove(key);
      }
      _dirtyDays.clear();
      _prunedKeys.clear();
    } catch (e) {
      AppLog.e('UsageHistory', 'persist failed', e);
    }
  }

  void _refreshSnapshot() {
    final monthPrefix = _currentDay.substring(0, 7); // "yyyy-MM"
    var monthDown = 0;
    var monthUp = 0;
    for (final entry in _days.entries) {
      if (entry.key.startsWith(monthPrefix)) {
        monthDown += entry.value.down;
        monthUp += entry.value.up;
      }
    }
    final today = _days[_currentDay] ??
        UsageDay(date: _currentDay, down: 0, up: 0);
    final recent = _days.values
        .where((d) => d.date != _currentDay && d.total > 0)
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    _snapshot = UsageHistory(
      todayDown: today.down,
      todayUp: today.up,
      monthDown: monthDown,
      monthUp: monthUp,
      recentDays: recent.take(7).toList(),
    );
  }

  (int, int)? _parseDayValue(String value) {
    try {
      final parts = value.split(',');
      if (parts.length != 2) return null;
      return (int.parse(parts[0]), int.parse(parts[1]));
    } catch (_) {
      return null;
    }
  }
}
