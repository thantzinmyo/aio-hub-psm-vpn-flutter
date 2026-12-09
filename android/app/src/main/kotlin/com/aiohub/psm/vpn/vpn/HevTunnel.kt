package com.aiohub.psm.vpn.vpn

import com.aiohub.psm.vpn.util.AppLog

// =====================================================================
// hev-socks5-tunnel JNI bridge — TUN <-> SOCKS5, in-process.
//
// The native library is hev-socks5-tunnel (MIT licensed,
// https://github.com/heiher/hev-socks5-tunnel), the same tunnel v2rayNG
// uses. It is built with the Android NDK (see README) with:
//   -DPKGNAME=com/aiohub/psm/vpn/vpn -DCLSNAME=HevTunnel
// so its JNI methods register on THIS class. The .so files live in
// app/src/main/jniLibs/<abi>/libhev-socks5-tunnel.so and are loaded
// automatically by the APK.
//
// API (from src/hev-jni.c, verified):
//   TProxyStartService(String configPath, int tunFd) : boolean
//       Starts the tunnel on a thread. configPath is a hev YAML config
//       file; tunFd is the raw fd from VpnService.Builder.establish().
//       The tunnel takes ownership of the fd.
//   TProxyStopService() : boolean — stops the tunnel and closes the fd.
//   TProxyIsRunning() : boolean
//   TProxyGetStats() : long[] — [tx_packets, tx_bytes, rx_packets, rx_bytes]
//
// ProGuard MUST keep this class and these method names (see
// proguard-rules.pro): the native side registers them by name at load.
// =====================================================================

object HevTunnel {

    /** False when the native library could not be loaded (missing .so). */
    var isAvailable: Boolean = false
        private set

    init {
        try {
            System.loadLibrary("hev-socks5-tunnel")
            isAvailable = true
            AppLog.d("HevTunnel", "native library loaded")
        } catch (e: Throwable) {
            AppLog.e("HevTunnel", "native library missing", e)
            isAvailable = false
        }
    }

    external fun TProxyStartService(configPath: String, fd: Int): Boolean
    external fun TProxyStopService(): Boolean
    external fun TProxyIsRunning(): Boolean
    external fun TProxyGetStats(): LongArray
}
