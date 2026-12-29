// GPLv3 runtime imported from FongMi/TV. See THIRD_PARTY_NOTICES.md at the
// repository root for provenance and licence obligations.
plugins {
    id("com.android.library")
}

android {
    namespace = "com.github.catvod.crawler"
    compileSdk = 37

    defaultConfig {
        minSdk = 24
        consumerProguardFiles("consumer-rules.pro")
    }

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_21
        targetCompatibility = JavaVersion.VERSION_21
    }
}

dependencies {
    // api (not implementation): quickjs consumes catvod's Gson/OkHttp types
    // directly in its Spider bridge, so they must be on its compile classpath.
    api("androidx.annotation:annotation:1.11.0")
    api("org.brotli:dec:0.1.2")
    api("com.squareup.okhttp3:okhttp:5.5.1")
    api("com.squareup.okhttp3:okhttp-dnsoverhttps:5.5.1")
    api("com.squareup.okhttp3:logging-interceptor:5.5.1")
    api("com.google.code.gson:gson:2.15.0")
    api("com.google.guava:guava:33.8.0-android")
    api("com.googlecode.juniversalchardet:juniversalchardet:1.0.3")
    api("com.orhanobut:logger:2.2.0")
    api("androidx.preference:preference:1.2.1")
    api("com.github.thegrizzlylabs:sardine-android:0.9")
    api("com.hierynomus:smbj:0.15.0")
    api("androidx.startup:startup-runtime:1.2.0")
    api("com.google.zxing:core:3.5.4")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs_nio:2.1.5")
}
