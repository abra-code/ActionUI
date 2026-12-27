// The ActionUI `Chat` add-on element for Android: a thin ActionUIViewConstruction around the ChatView Compose view
// (com.abracode:chatview), mirroring the Apple add-on `Add-ons/ActionUIChat`. An app links this module and has the
// element. The transports to other machines are modules of their own: :addon-chat-acp, which brings OkHttp, and
// :addon-chat-openai.

plugins {
    alias(libs.plugins.android.library)
    alias(libs.plugins.kotlin.compose)
}

android {
    namespace = "com.abracode.actionui.addon.chat"
    compileSdk = 36
    defaultConfig {
        minSdk = 31
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }
    compileOptions {
        // Java 17 to match the ChatView library it links, as the CachedImage and RichText add-ons do.
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures { compose = true }
}

dependencies {
    api(project(":library"))                    // core ActionUI, re-exported like the other add-on modules

    // The element-specific dependency: substituted for the ChatView library's local Gradle build by includeBuild.
    // api, so that an app can register a transport of its own.
    api("com.abracode:chatview")

    val composeBom = platform(libs.androidx.compose.bom)
    implementation(composeBom)
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.material3)
    implementation(libs.kotlinx.serialization.json)  // ActionUIElement.properties is a kotlinx JsonObject

    testImplementation(libs.junit)
    androidTestImplementation(libs.androidx.junit)
    androidTestImplementation(libs.androidx.compose.ui.test.junit4)
    // A library's instrumented tests run in the test APK itself, so the test activity goes there.
    androidTestImplementation(libs.androidx.compose.ui.test.manifest)
}

// The licenses of ChatView and of the packages it links, into assets/licenses/ of every app that includes this add-on, from
// the checkouts beside ActionUI that settings.gradle.kts builds them from.
extra["actionUILicenseFiles"] = listOf("ChatView", "RichText", "DiffView", "AsyncImageCache").associate {
    "$it-LICENSE.txt" to rootDir.resolve("../../$it/LICENSE")
}
apply(from = "../actionui-licenses.gradle")
