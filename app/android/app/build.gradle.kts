plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseKeyPath = System.getenv("CT_ANDROID_KEYSTORE_PATH")?.takeIf { it.isNotBlank() }

android {
    namespace = "app.cybertime.shop"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "app.cybertime.shop"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    packaging {
        jniLibs {
            // Store native libraries compressed so the APK fits small chat upload limits.
            useLegacyPackaging = true
        }
    }

    signingConfigs {
        if (releaseKeyPath != null) {
            create("cybertimeRelease") {
                storeFile = file(releaseKeyPath)
                storePassword = requireNotNull(System.getenv("CT_ANDROID_KEYSTORE_PASSWORD"))
                keyAlias = requireNotNull(System.getenv("CT_ANDROID_KEY_ALIAS"))
                keyPassword = requireNotNull(System.getenv("CT_ANDROID_KEY_PASSWORD"))
            }
        }
    }
    buildTypes {
        release {
            // Debug-signed builds are for testing only; never distribute them as production.
            signingConfig = signingConfigs.getByName(if (releaseKeyPath != null) "cybertimeRelease" else "debug")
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
