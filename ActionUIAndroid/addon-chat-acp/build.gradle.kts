// The `acp-remote` transport for the `Chat` element: an agent on another machine, over a WebSocket to a
// chatview-acp-bridge. A module of its own, so that only an app that links it carries OkHttp.

plugins {
    alias(libs.plugins.android.library)
}

android {
    namespace = "com.abracode.actionui.addon.chat.acp"
    compileSdk = 36
    defaultConfig { minSdk = 31 }
    compileOptions {
        // Java 17 to match the ChatView library it links.
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

dependencies {
    api(project(":addon-chat"))
    // Substituted for the ChatView library's local Gradle build by includeBuild.
    implementation("com.abracode:chatview-acp")
}

// The notices of OkHttp, Okio and the Public Suffix List that OkHttp carries, into assets/licenses/ of every app that
// links this module. ChatView's own license comes with :addon-chat.
extra["actionUILicenseFiles"] = mapOf(
    "OkHttp-Okio-NOTICE.txt" to layout.projectDirectory.file("licenses/OkHttp-Okio-NOTICE.txt").asFile,
)
apply(from = "../actionui-licenses.gradle")
