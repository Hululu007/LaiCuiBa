// GPLv3 runtime imported from FongMi/TV. See THIRD_PARTY_NOTICES.md at the
// repository root for provenance and licence obligations.
plugins {
    id("com.android.library")
}

android {
    namespace = "com.fongmi.android.tv.quickjs"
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

    sourceSets {
        getByName("main") {
            jniLibs.srcDirs("libs/jniLibs")
        }
    }
}

dependencies {
    implementation("org.jsoup:jsoup:1.24.1")
    implementation(project(":catvod"))
    implementation(files("libs/wrapper-java.jar"))
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs_nio:2.1.5")
}
