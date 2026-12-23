// The ActionUI `Diff` add-on element for Android: a thin ActionUIViewConstruction around the DiffView Compose view
// (com.abracode:diffview), mirroring the Apple add-on `Add-ons/ActionUIDiff`. Structure follows the
// :addon-cachedimage template: a self-registering ContentProvider plus a single element-construction object. The one
// element-specific dependency is the DiffView library, consumed via the composite build (see settings.gradle.kts).

plugins {
    alias(libs.plugins.android.library)
    alias(libs.plugins.kotlin.compose)
}

android {
    namespace = "com.abracode.actionui.addon.diff"
    compileSdk = 36
    defaultConfig {
        minSdk = 31
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }
    compileOptions {
        // Java 17 to match the DiffView library it links, as the CachedImage and RichText add-ons do.
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures { compose = true }
}

dependencies {
    api(project(":library"))                    // core ActionUI, re-exported like the other add-on modules

    // The element-specific dependency: substituted for the DiffView library's local Gradle build by includeBuild.
    implementation("com.abracode:diffview")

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

// The DiffView package's license, into assets/licenses/ of every app that includes this add-on, from the checkout
// beside ActionUI that settings.gradle.kts builds it from.
extra["actionUILicenseFiles"] = mapOf(
    "DiffView-LICENSE.txt" to rootDir.resolve("../../DiffView/LICENSE"),
)
apply(from = "../actionui-licenses.gradle")
