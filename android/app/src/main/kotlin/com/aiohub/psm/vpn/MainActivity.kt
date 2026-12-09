package com.aiohub.psm.vpn

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/**
 * Flutter entry Activity. The VPN service's notification opens this
 * Activity (same class name + package as the Kotlin app's
 * MainActivity, so AioVpnService.openAppIntent resolves unchanged).
 * VpnPlugin is app-local code (not a pub plugin), so it is
 * registered manually here.
 */
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(VpnPlugin())
    }
}
