package com.aiohub.psm.vpn.data

import android.content.Context
import com.aiohub.psm.vpn.util.AppLog
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.util.Calendar

// =====================================================================
// Per-day data-usage history (v1.4.0, item 8) — ACTUAL usage, not
// estimates. The VPN service feeds every second's bytes here (see
// AioVpnService.startStatsPolling); the Data Usage card on Home
// reads the snapshot StateFlow.
//
// STORAGE: plain SharedPreferences "aiohub_usage_history" (usage
// totals are not sensitive — same as the existing VpnManager
// counters in PreferencesStore), one entry per day:
//   "day:2026-12-09" -> "123456,7890"   (down bytes, up bytes)
// The last 90 days are kept; older days are pruned on load and on
// every rollover. Writes are throttled to at most once every 30s
// while connected, plus a flush on disconnect (AioVpnService
// .stopTunnel), so a crash loses at most ~30s of counting.
//
// ROLLOVER: the current day is checked on every record() and every
// observe(). At midnight the in-memory day flips and the new day
// starts at 0; a month boundary needs no special case — the month
// total is just the sum of this month's "yyyy-MM-*" day keys.
// Month total therefore survives an app restart and a month change
// with no migration.
//
// UPGRADE SEED: on the very first load, if today has no history
// entry yet, today is seeded from VpnManager's persisted today
// counters (PreferencesStore.dataTodayDown/Up, same date only) —
// so usage from earlier today, before this update, is not lost.
// After that first seed the history is the source of truth and the
// seed never runs again for that day.
// =====================================================================

object UsageHistory {

    /** One day's carried bytes (down + up). */
    data class DayUsage(val date: String, val downBytes: Long, val upBytes: Long) {
        val totalBytes: Long get() = downBytes + upBytes
    }

    /** Everything the Data Usage card shows, recomputed on every change. */
    data class UsageSnapshot(
        val todayDown: Long = 0L,
        val todayUp: Long = 0L,
        val monthDown: Long = 0L,
        val monthUp: Long = 0L,
        /** Last 7 days WITH usage, most recent first, excluding today. */
        val recentDays: List<DayUsage> = emptyList()
    ) {
        val todayTotal: Long get() = todayDown + todayUp
        val monthTotal: Long get() = monthDown + monthUp
    }

    private const val PREFS_NAME = "aiohub_usage_history"
    private const val KEY_DAY_PREFIX = "day:"
    private const val MAX_DAYS = 90
    private const val PERSIST_THROTTLE_MS = 30_000L

    private val _snapshot = MutableStateFlow(UsageSnapshot())
    val snapshot: StateFlow<UsageSnapshot> = _snapshot.asStateFlow()

    private val lock = Any()
    private var appContext: Context? = null
    private var initialised = false
    private var currentDay = ""
    /** date ("yyyy-MM-dd") -> that day's totals, in memory. */
    private val days = LinkedHashMap<String, DayUsage>()
    /** Days changed since the last persist (written by persist()). */
    private val dirtyDays = mutableSetOf<String>()
    /** Day keys deleted by pruning since the last persist. */
    private val prunedKeys = mutableSetOf<String>()
    private var lastPersistAt = 0L

    /**
     * The snapshot flow for the UI. Lazily loads the history on
     * first use, so no Application / Activity hook is needed.
     */
    fun observe(context: Context): StateFlow<UsageSnapshot> {
        ensureInit(context)
        return snapshot
    }

    /**
     * Add one stats-poll tick's bytes (called once a second while
     * connected). Zero ticks are ignored. Thread-safe — the service
     * calls this from its IO coroutine while the UI reads the flow.
     */
    fun record(context: Context, downBytes: Long, upBytes: Long) {
        if (downBytes <= 0L && upBytes <= 0L) return
        synchronized(lock) {
            ensureInitLocked(context)
            rolloverIfNeededLocked()
            val today = days[currentDay] ?: DayUsage(currentDay, 0L, 0L)
            days[currentDay] = today.copy(
                downBytes = today.downBytes + downBytes,
                upBytes = today.upBytes + upBytes
            )
            dirtyDays.add(currentDay)
            refreshSnapshotLocked()
            val now = System.currentTimeMillis()
            if (now - lastPersistAt >= PERSIST_THROTTLE_MS) {
                persistLocked()
                lastPersistAt = now
            }
        }
    }

    /** Persist any unflushed bytes now (called on disconnect). */
    fun flush(context: Context) {
        synchronized(lock) {
            ensureInitLocked(context)
            if (dirtyDays.isNotEmpty() || prunedKeys.isNotEmpty()) {
                persistLocked()
                lastPersistAt = System.currentTimeMillis()
            }
        }
    }

    // ---- internals (all called with `lock` held) --------------------

    private fun ensureInit(context: Context) {
        synchronized(lock) { ensureInitLocked(context) }
    }

    private fun ensureInitLocked(context: Context) {
        if (initialised) return
        appContext = context.applicationContext
        val prefs = appContext!!.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val today = todayString()
        val oldestKept = daysAgoString(MAX_DAYS - 1)
        for ((key, value) in prefs.all) {
            if (!key.startsWith(KEY_DAY_PREFIX)) continue
            val date = key.removePrefix(KEY_DAY_PREFIX)
            if (date < oldestKept) {
                // Older than the 90-day window — drop it.
                prunedKeys.add(key)
                continue
            }
            val parsed = parseDayValue(value.toString()) ?: continue
            days[date] = DayUsage(date, parsed.first, parsed.second)
        }
        currentDay = today
        if (days[today] == null) {
            // First run (or first run of the day): seed today from
            // VpnManager's persisted today counters so usage from
            // before this update is not lost. Only when the stored
            // counters really are today's — never a stale date.
            try {
                val store = PreferencesStore(appContext!!)
                if (store.dataTodayDate == today &&
                    (store.dataTodayDown > 0L || store.dataTodayUp > 0L)
                ) {
                    days[today] = DayUsage(today, store.dataTodayDown, store.dataTodayUp)
                    dirtyDays.add(today)
                }
            } catch (e: Exception) {
                AppLog.e("UsageHistory", "seed from VpnManager counters failed", e)
            }
        }
        pruneLocked()
        persistLocked()
        lastPersistAt = System.currentTimeMillis()
        initialised = true
        refreshSnapshotLocked()
    }

    /** Midnight (or a clock change): flip to the new day, prune old days. */
    private fun rolloverIfNeededLocked() {
        val today = todayString()
        if (today == currentDay) return
        currentDay = today
        days.getOrPut(today) { DayUsage(today, 0L, 0L) }
        pruneLocked()
        // The new day and any pruning must reach disk even if the
        // 30s throttle has not elapsed — a day boundary is rare.
        persistLocked()
        lastPersistAt = System.currentTimeMillis()
    }

    /** Drop days older than the 90-day window. */
    private fun pruneLocked() {
        val oldestKept = daysAgoString(MAX_DAYS - 1)
        val it = days.keys.iterator()
        while (it.hasNext()) {
            val date = it.next()
            if (date < oldestKept) {
                it.remove()
                prunedKeys.add(KEY_DAY_PREFIX + date)
            }
        }
    }

    private fun persistLocked() {
        val ctx = appContext ?: return
        try {
            val prefs = ctx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val editor = prefs.edit()
            for (date in dirtyDays) {
                val day = days[date] ?: continue
                editor.putString(KEY_DAY_PREFIX + date, "${day.downBytes},${day.upBytes}")
            }
            for (key in prunedKeys) editor.remove(key)
            editor.apply()
            dirtyDays.clear()
            prunedKeys.clear()
        } catch (e: Exception) {
            AppLog.e("UsageHistory", "persist failed", e)
        }
    }

    private fun refreshSnapshotLocked() {
        val monthPrefix = currentDay.take(7) // "yyyy-MM"
        var monthDown = 0L
        var monthUp = 0L
        for ((date, day) in days) {
            if (date.startsWith(monthPrefix)) {
                monthDown += day.downBytes
                monthUp += day.upBytes
            }
        }
        val today = days[currentDay] ?: DayUsage(currentDay, 0L, 0L)
        val recent = days.values
            .filter { it.date != currentDay && it.totalBytes > 0L }
            .sortedByDescending { it.date }
            .take(7)
        _snapshot.value = UsageSnapshot(
            todayDown = today.downBytes,
            todayUp = today.upBytes,
            monthDown = monthDown,
            monthUp = monthUp,
            recentDays = recent
        )
    }

    private fun parseDayValue(value: String): Pair<Long, Long>? {
        return try {
            val parts = value.split(",")
            if (parts.size != 2) return null
            Pair(parts[0].toLong(), parts[1].toLong())
        } catch (_: Exception) {
            null
        }
    }

    /** Today as "yyyy-MM-dd" in the device's local timezone. */
    private fun todayString(): String {
        val cal = Calendar.getInstance()
        return "%04d-%02d-%02d".format(
            cal.get(Calendar.YEAR),
            cal.get(Calendar.MONTH) + 1,
            cal.get(Calendar.DAY_OF_MONTH)
        )
    }

    /** The date N days ago as "yyyy-MM-dd" (lexicographic compare works). */
    private fun daysAgoString(daysAgo: Int): String {
        val cal = Calendar.getInstance()
        cal.add(Calendar.DAY_OF_YEAR, -daysAgo)
        return "%04d-%02d-%02d".format(
            cal.get(Calendar.YEAR),
            cal.get(Calendar.MONTH) + 1,
            cal.get(Calendar.DAY_OF_MONTH)
        )
    }
}
