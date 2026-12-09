package com.aiohub.psm.vpn.vpn

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import com.aiohub.psm.vpn.data.DeviceIdStore
import com.aiohub.psm.vpn.data.PreferencesStore
import com.aiohub.psm.vpn.data.ServerRepository
import com.aiohub.psm.vpn.util.AppLog
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

/**
 * Auto Connect on boot — only when the user enabled it AND the device
 * is premium AND a server was selected before. Otherwise does nothing.
 */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != Intent.ACTION_BOOT_COMPLETED) return
        val prefs = PreferencesStore(context)
        if (!prefs.autoConnect) return
        val serverName = prefs.selectedServerName
        if (serverName.isBlank()) return
        CoroutineScope(Dispatchers.IO).launch {
            val deviceId = DeviceIdStore(context).getOrCreate()
            val repo = ServerRepository(context)
            // Fresh fetch first; fall back to the cached list when the
            // network is not up yet at boot.
            val result = repo.refresh(deviceId)
            if (result.isFailure) repo.loadCached()
            if (repo.isPremium) {
                repo.findByName(serverName)?.let { server ->
                    AppLog.d("BootReceiver", "auto-connecting")
                    VpnManager.start(context, server, prefs, repo)
                }
            }
        }
    }
}
