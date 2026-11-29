plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.chaquo.python")
}

android {
    namespace = "app.laicuiba"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "app.laicuiba"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // Chaquopy ships arm64 native Python. Match the original APK.
        ndk {
            abiFilters += listOf("arm64-v8a")
        }
        // Tiny JNI shim that dlopen()s the user-installed libnode.so. Mirrors
        // the original APK's libnodeshim.so; no Node runtime is bundled.
        externalNativeBuild {
            cmake {
                abiFilters += listOf("arm64-v8a")
            }
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/jni/CMakeLists.txt")
        }
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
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

// Python sources run in-process via Chaquopy. Versions mirror the original
// BieCuiLe 1.1.4 APK so TVBox `.py` sites work unchanged. `buildPython` must
// be the same 3.11 minor; override with LAI_CUI_BA_BUILD_PYTHON if relocated.
chaquopy {
    defaultConfig {
        version = "3.11"
        buildPython(
            System.getenv("LAI_CUI_BA_BUILD_PYTHON")
                ?: "D:/Program/pvm/v3.11.9/python.exe",
        )
        pip {
            install("requests==2.34.2")
            install("lxml==5.3.0")
            install("pycryptodome==3.21.0")
            install("pyquery==2.1.0")
            install("beautifulsoup4==4.15.0")
        }
    }
    sourceSets {
        getByName("main") {
            setSrcDirs(listOf("src/main/python"))
        }
    }
}
