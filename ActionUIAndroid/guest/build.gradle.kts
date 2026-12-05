// The shell for app logic in C or Rust on Android (a guest): libactionui.so, ActionUI's C interface (the
// ActionUIC.h and ActionUIApp.h functions, the same names as on Apple systems, Linux and Windows) over the
// Kotlin library through JNI, and ActionUIGuestActivity, which loads the guest's library, calls its start
// function and shows its window. The C library is built with ndk-build from the NDK named below, like the
// HostSurface add-on's.

plugins {
    alias(libs.plugins.android.library)
    alias(libs.plugins.kotlin.compose)
}

// ActionUI's version, from the one place every platform takes it (ActionUIVersion.string, which
// Scripts/set-version.sh writes), for actionUIGetVersion.
val actionUIVersion: String = run {
    val file = rootProject.file("../ActionUI/Core/Common/ActionUIVersion.swift")
    val found = Regex("""static let string = "([^"]+)"""").find(file.readText())
        ?: throw GradleException("no ActionUIVersion.string in ${file.path}")
    found.groupValues[1]
}

android {
    namespace = "com.abracode.actionui.guest"
    compileSdk = 36
    ndkVersion = "29.0.14206865"

    defaultConfig {
        minSdk = 31
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        // Keeps the Kotlin methods the C library calls through JNI in a minified app.
        consumerProguardFiles("consumer-rules.pro")
        buildConfigField("String", "ACTIONUI_VERSION", "\"$actionUIVersion\"")
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
    externalNativeBuild {
        ndkBuild {
            path = file("src/main/cpp/Android.mk")
        }
    }
}

dependencies {
    api(project(":library"))
    val composeBom = platform(libs.androidx.compose.bom)
    implementation(composeBom)
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.material3)
    implementation(libs.androidx.activity.compose)
    implementation(libs.kotlinx.serialization.json)
    testImplementation(libs.junit)
    androidTestImplementation(libs.androidx.junit)
}
