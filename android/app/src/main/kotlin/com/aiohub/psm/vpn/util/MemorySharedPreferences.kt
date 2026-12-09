package com.aiohub.psm.vpn.util

import android.content.SharedPreferences

/**
 * In-memory SharedPreferences: holds values only for the lifetime
 * of the process, never writes anything to disk.
 *
 * Used as the FAIL-CLOSED fallback when EncryptedSharedPreferences
 * cannot be created (broken or locked device Keystore): secrets
 * (server links, custom keys) must never
 * downgrade to plaintext prefs files. Data held here is lost when
 * the process dies; callers re-fetch it from the Backend on the
 * next launch. Only an identifier (the device ID) is allowed a
 * plaintext fallback — never a secret.
 */
class MemorySharedPreferences : SharedPreferences {

    private val lock = Any()
    private val data = HashMap<String, Any?>()
    private val listeners = HashSet<SharedPreferences.OnSharedPreferenceChangeListener>()

    @Suppress("UNCHECKED_CAST")
    override fun getAll(): Map<String, *> = synchronized(lock) { HashMap(data) }

    override fun getString(key: String, defValue: String?): String? =
        synchronized(lock) { (data[key] as? String) ?: defValue }

    @Suppress("UNCHECKED_CAST")
    override fun getStringSet(key: String, defValues: MutableSet<String>?): MutableSet<String>? =
        synchronized(lock) { (data[key] as? MutableSet<String>)?.toMutableSet() ?: defValues }

    override fun getInt(key: String, defValue: Int): Int =
        synchronized(lock) { (data[key] as? Int) ?: defValue }

    override fun getLong(key: String, defValue: Long): Long =
        synchronized(lock) { (data[key] as? Long) ?: defValue }

    override fun getFloat(key: String, defValue: Float): Float =
        synchronized(lock) { (data[key] as? Float) ?: defValue }

    override fun getBoolean(key: String, defValue: Boolean): Boolean =
        synchronized(lock) { (data[key] as? Boolean) ?: defValue }

    override fun contains(key: String): Boolean = synchronized(lock) { data.containsKey(key) }

    override fun edit(): SharedPreferences.Editor = Editor()

    override fun registerOnSharedPreferenceChangeListener(
        listener: SharedPreferences.OnSharedPreferenceChangeListener
    ) {
        synchronized(lock) { listeners.add(listener) }
    }

    override fun unregisterOnSharedPreferenceChangeListener(
        listener: SharedPreferences.OnSharedPreferenceChangeListener
    ) {
        synchronized(lock) { listeners.remove(listener) }
    }

    private inner class Editor : SharedPreferences.Editor {
        private val pending = HashMap<String, Any?>()
        private val removals = HashSet<String>()
        private var clearAll = false

        override fun putString(key: String, value: String?): SharedPreferences.Editor =
            apply { pending[key] = value }

        override fun putStringSet(key: String, values: MutableSet<String>?): SharedPreferences.Editor =
            apply { pending[key] = values?.toMutableSet() }

        override fun putInt(key: String, value: Int): SharedPreferences.Editor =
            apply { pending[key] = value }

        override fun putLong(key: String, value: Long): SharedPreferences.Editor =
            apply { pending[key] = value }

        override fun putFloat(key: String, value: Float): SharedPreferences.Editor =
            apply { pending[key] = value }

        override fun putBoolean(key: String, value: Boolean): SharedPreferences.Editor =
            apply { pending[key] = value }

        override fun remove(key: String): SharedPreferences.Editor =
            apply { removals.add(key) }

        override fun clear(): SharedPreferences.Editor = apply { clearAll = true }

        override fun commit(): Boolean {
            apply()
            return true
        }

        override fun apply() {
            val changed: Set<String>
            synchronized(lock) {
                if (clearAll) data.clear()
                removals.forEach { data.remove(it) }
                data.putAll(pending)
                changed = (pending.keys + removals).toSet()
            }
            val snapshot: Set<SharedPreferences.OnSharedPreferenceChangeListener>
            synchronized(lock) { snapshot = HashSet(listeners) }
            changed.forEach { key ->
                snapshot.forEach { it.onSharedPreferenceChanged(this@MemorySharedPreferences, key) }
            }
        }
    }
}
