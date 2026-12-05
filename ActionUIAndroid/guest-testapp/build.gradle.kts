// The guest shell's test app: a C guest (src/main/cpp/guest_c_demo.c) that ActionUIGuestActivity starts, linked
// against libactionui.so from :guest, with instrumented tests that drive it (src/androidTest).

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
}

// libactionui.so per ABI, for linking the C guest against: a guest's library names it as a dependency, so the
// Android loader finds ActionUI's C functions for it. The app gets the library itself from :guest.
val actionUILinkDir = layout.buildDirectory.dir("actionui-link")

android {
    namespace = "com.abracode.actionui.guest.testapp"
    compileSdk = 36
    ndkVersion = "29.0.14206865"

    defaultConfig {
        applicationId = "com.abracode.actionui.guest.testapp"
        minSdk = 31
        targetSdk = 36
        versionCode = 1
        versionName = "1.0"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        externalNativeBuild {
            ndkBuild {
                arguments += "ACTIONUI_LIB_DIR=${actionUILinkDir.get().asFile.absolutePath}"
            }
        }
    }

    buildTypes {
        release { isMinifyEnabled = false }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
    buildFeatures {
        compose = true
    }
    externalNativeBuild {
        ndkBuild {
            path = file("src/main/cpp/Android.mk")
        }
    }
}

// Collects :guest's libactionui.so (any build type: only its exported names matter for linking) into
// build/actionui-link/<abi>/ before the C guest is built.
val linkActionUI = tasks.register<Sync>("linkActionUI") {
    dependsOn(":guest:buildNdkBuildDebug")
    from(project(":guest").layout.buildDirectory.dir("intermediates/cxx/Debug")) {
        include("**/obj/local/*/libactionui.so")
        eachFile { path = "${file.parentFile.name}/libactionui.so" }
    }
    includeEmptyDirs = false
    into(actionUILinkDir)
}
tasks.configureEach {
    if (name.startsWith("configureNdkBuild") || name.startsWith("buildNdkBuild")) {
        dependsOn(linkActionUI)
    }
}

dependencies {
    implementation(project(":guest"))
    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.compose.material3)
    implementation(libs.androidx.compose.ui)

    androidTestImplementation(libs.androidx.junit)
    androidTestImplementation(platform(libs.androidx.compose.bom))
    androidTestImplementation(libs.androidx.compose.ui.test.junit4)
    debugImplementation(libs.androidx.compose.ui.test.manifest)
}
