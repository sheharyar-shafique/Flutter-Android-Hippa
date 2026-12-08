import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

// Read android/key.properties (gitignored). When the file is present we
// use it to sign release builds; otherwise we fall back to debug signing
// so `flutter build apk --release` still works on developer machines.
val keyPropsFile = rootProject.file("key.properties")
val keyProps = Properties().apply {
    if (keyPropsFile.exists()) {
        load(FileInputStream(keyPropsFile))
    }
}

android {
    namespace = "com.pronoteai.medical"
    // Several Flutter plugins (speech_to_text, record_android,
    // shared_preferences_android, url_launcher_android,
    // flutter_plugin_android_lifecycle) compile against SDK 36.
    // Android SDKs are forward-compatible, so this is safe.
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    @Suppress("DEPRECATION")
    kotlinOptions {
        jvmTarget = "17"
    }

    defaultConfig {
        // Google Play app ID. "com.pronoteai.medical" is already taken on
        // Google Play, so the store app uses com.pronoteai.app. (The Kotlin
        // namespace/package above stays com.pronoteai.medical — it is
        // internal and doesn't have to match.) Never change this again once
        // the app is published.
        applicationId = "com.pronoteai.app"
        minSdk = 24
        // Google Play requires new apps and updates to target Android 16
        // (API 36) since Aug 31, 2026.
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (keyPropsFile.exists()) {
                storeFile = file(keyProps["storeFile"] as String)
                storePassword = keyProps["storePassword"] as String
                keyAlias = keyProps["keyAlias"] as String
                keyPassword = keyProps["keyPassword"] as String
            }
        }
    }

    buildTypes {
        debug {
            signingConfig = if (keyPropsFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
        release {
            signingConfig = if (keyPropsFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            // R8: shrink, optimise and obfuscate the Java/Kotlin code and drop
            // unused resources. Google Play requires this ("DEX code
            // optimization": at least 25% by Feb 2027) — with R8 off the app
            // scored 1% for obfuscation. These are also Flutter's own defaults
            // for release builds. App-specific keep rules go in
            // proguard-rules.pro (next to this file).
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
}

flutter {
    source = "../.."
}
