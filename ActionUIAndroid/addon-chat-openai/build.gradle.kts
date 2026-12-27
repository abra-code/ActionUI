// The `openai-sse` transport for the `Chat` element: a server with the chat completions API of OpenAI, such as
// llama-server or a hosted one. A module of its own, so that only an app that links it can send a chat to such a server.

plugins {
    alias(libs.plugins.android.library)
}

android {
    namespace = "com.abracode.actionui.addon.chat.openai"
    compileSdk = 36
    defaultConfig {
        minSdk = 31
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }
    compileOptions {
        // Java 17 to match the ChatView library it links.
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

dependencies {
    // ChatView's own license comes with it.
    api(project(":addon-chat"))
    // Substituted for the ChatView library's local Gradle build by includeBuild.
    implementation("com.abracode:chatview-openai")

    androidTestImplementation(libs.androidx.junit)
    androidTestImplementation(libs.androidx.espresso.core)  // brings the test runner
}
