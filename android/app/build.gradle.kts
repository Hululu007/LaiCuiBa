import java.util.Properties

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
        // Published builds pass the full versionCode through --build-number
        // (release build ordinal * 1000, plus a dev serial). Local builds have
        // no --build-number, so Flutter falls back to pubspec's small +build
        // ordinal; scale that by the same stride so local APKs stay comparable
        // with published ones without any extra command-line flags.
        versionCode = flutter.versionCode.let { if (it < 1000) it * 1000 else it }
        versionName = flutter.versionName

        // Match the original APK's two ARM builds: x64 = arm64-v8a,
        // x32 = armeabi-v7a. Chaquopy 3.11 ships Python for both, media_kit
        // downloads libmpv for both, and NodeRuntime.kt carries a libnode.so
        // SHA256 for each.
        //
        // Chaquopy requires an explicit abiFilters, while AGP 9 forbids it
        // together with splits.abi, so --split-per-abi is not viable here.
        // CI builds one APK per ABI with --target-platform instead; Flutter
        // passes that through as -Ptarget-platform. Pin the filter to the
        // single requested ABI so libapp.so and every native library agree.
        // A plain debug/run build also ships x86_64 so `flutter run` works on
        // x86_64 emulators (MuMu/SDK): MuMu's ARM native-bridge is broken
        // (do_dlopen libhp12_x86_64.so -> instant crash loop), so an ARM-only
        // debug APK black-screens there. The device picks x86_64 first from
        // its abilist, which has a working Python. x86_64 has no Node shim,
        // but that only affects the cat-source runtime, not UI debugging.
        // Release builds are pinned to a single ARM ABI via -Ptarget-platform
        // and never include x86_64.
        val singleAbi = when (project.findProperty("target-platform")?.toString()) {
            "android-arm64" -> "arm64-v8a"
            "android-arm" -> "armeabi-v7a"
            "android-x64" -> "x86_64"
            else -> null
        }
        val buildAbis = singleAbi?.let { listOf(it) }
            ?: listOf("x86_64", "arm64-v8a", "armeabi-v7a")
        ndk {
            abiFilters += buildAbis
        }
        // Tiny JNI shim that dlopen()s the user-installed libnode.so. Mirrors
        // the original APK's libnodeshim.so; no Node runtime is bundled.
        externalNativeBuild {
            cmake {
                abiFilters += buildAbis
            }
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/jni/CMakeLists.txt")
        }
    }

    // Release builds use one fixed keystore shared by local builds and CI.
    // Without it (e.g. a fresh `flutter run --release`) we fall back to the
    // debug key so development still works; CI fails early if the Secrets
    // that create key.properties are missing, so published APKs are never
    // accidentally signed with a per-runner debug key.
    val keystorePropertiesFile = rootProject.file("key.properties")
    val keystoreProperties = Properties()
    if (keystorePropertiesFile.exists()) {
        keystoreProperties.load(keystorePropertiesFile.inputStream())
    }
    val hasReleaseKeystore = keystorePropertiesFile.exists() &&
        keystoreProperties.getProperty("storeFile")?.isNotBlank() == true

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                storeFile = rootProject.file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        debug {
            // Staged libnode_runner.so 让项目以独立进程运行（见 CMakeLists.txt）。
            externalNativeBuild {
                cmake {
                    arguments += "-DNODE_RUNNER_STAGE=${layout.buildDirectory.dir("generated/node-runner/debug").get().asFile.absolutePath.replace('\\', '/')}"
                }
            }
        }
        release {
            externalNativeBuild {
                cmake {
                    arguments += "-DNODE_RUNNER_STAGE=${layout.buildDirectory.dir("generated/node-runner/release").get().asFile.absolutePath.replace('\\', '/')}"
                }
            }
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            // The Python bridge is referenced only by name from Dart. Keep it
            // through R8 instead of shipping a release APK that silently loses
            // its Python runtime while debug still works.
            isMinifyEnabled = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }

    sourceSets {
        getByName("debug").jniLibs.srcDir(
            layout.buildDirectory.dir("generated/node-runner/debug").get().asFile,
        )
        getByName("release").jniLibs.srcDir(
            layout.buildDirectory.dir("generated/node-runner/release").get().asFile,
        )
    }

    // libnode_runner.so 必须以可执行文件落盘（Android 10+ 禁止从可写目录
    // exec，只能执行 nativeLibraryDir 里的文件），因此保留解压安装原生库。
    packaging {
        jniLibs {
            useLegacyPackaging = true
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
