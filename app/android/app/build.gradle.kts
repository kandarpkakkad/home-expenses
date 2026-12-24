import java.util.Properties

// Release signing lives in android/key.properties, which is deliberately not in version
// control (CI writes it from secrets). Without it a release build falls back to the debug
// key; release.yml catches that and fails rather than publishing an unshippable APK.
val keystoreProperties = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) {
        f.inputStream().use { load(it) }
    }
}
val hasReleaseKey = keystoreProperties.getProperty("storeFile") != null

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.kandarp.home_expenses"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "com.kandarp.home_expenses"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        // Where the DEBUG key comes from, said out loud. By default AGP looks under
        // ANDROID_SDK_HOME (set on CI runners) and mints a random key when it finds none,
        // so every CI debug APK would have a different signature and refuse to install over
        // the last one. CI restores the real debug keystore to android/debug.keystore;
        // absent, the default applies and local builds are unchanged.
        val projectDebugKey = rootProject.file("debug.keystore")
        if (projectDebugKey.exists()) {
            getByName("debug") {
                storeFile = projectDebugKey
                // Not secrets: every Android debug keystore uses these.
                storePassword = "android"
                keyAlias = "androiddebugkey"
                keyPassword = "android"
            }
        }

        if (hasReleaseKey) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = rootProject.file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKey) {
                signingConfigs.getByName("release")
            } else {
                logger.warn("android/key.properties not found – release build is signed with the DEBUG key")
                signingConfigs.getByName("debug")
            }
        }
    }
}

flutter {
    source = "../.."
}
