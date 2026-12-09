plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.aiohub.psm.vpn"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.aiohub.psm.vpn"
        // minSdk 26 (same as the Kotlin app): VpnService + the
        // libv2ray/hev native libraries need it.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // Only 64-bit + 32-bit ARM and x86_64: the V2Ray core AAR ships these ABIs.
        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a", "x86_64")
        }
    }

    buildTypes {
        release {
            // TEST BUILD — debug signing for now; the release
            // signing story is decided later with Alexander.
            signingConfig = signingConfigs.getByName("debug")
            isMinifyEnabled = false
            isShrinkResources = false
        }
        debug {
            isMinifyEnabled = false
        }
    }

    // BuildConfig is needed: AppLog reads BuildConfig.DEBUG and
    // VpnPlugin reports BuildConfig.VERSION_CODE/VERSION_NAME.
    buildFeatures {
        buildConfig = true
    }

    packaging {
        // Legacy native-lib extraction (same behavior the manifest's
        // android:extractNativeLibs="true" used to request — AGP 8.x
        // rejects that attribute in the manifest and requires this
        // build-script flag instead; without it :app:packageDebug fails).
        jniLibs {
            useLegacyPackaging = true
        }
        resources {
            excludes += "/META-INF/{AL2.0,LGPL2.1}"
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("androidx.core:core-ktx:1.13.1")
    implementation("androidx.security:security-crypto:1.1.0-alpha06")

    // HTTP + JSON for the AIO HUB PSM Backend API (redeem / status / servers).
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("com.google.code.gson:gson:2.11.0")

    // Play Integrity (best-effort, optional at runtime — see Security.kt).
    implementation("com.google.android.play:integrity:1.4.0")

    // Coroutines (VpnManager / ApiClient / VpnPlugin).
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1")

    // ---- VPN core (V2Ray: VMess / VLESS / Trojan / Shadowsocks /
    // Hysteria2 / SOCKS / HTTP) -------------------------------------
    // libv2ray.aar v5.56.0, reassembled in CI from the split parts
    // (libv2ray.aar.part00/01/02) and SHA-256 verified before the
    // build (see .github/workflows/build-apk.yml). Same patched AAR
    // as the Kotlin app (go.Seq InnerClasses patch applied).
    implementation(files("libs/libv2ray.aar"))
}
