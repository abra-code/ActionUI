// ActionUI Add-On Test App - the Android counterpart of Apple's Add-ons/ActionUIAddOnTestApp. It exists so the
// core :demoApp (and the core :library) stay free of any add-on dependency: add-on elements are optional, and
// this small app is the only place that links them and exercises their example JSON files. It links
// :addon-cachedimage, :addon-richtext and :addon-hostsurface, and :addon-diff and :addon-chat when they are part of the build.

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
}

// Null when the build does not name the DiffView checkout (settings.gradle.kts). The app is then built without the
// Diff element and its screen, src/diff/assets/Diff.json.
val diffAddOn = findProject(":addon-diff")

// The same for the ChatView checkout, the Chat element and its screens in src/chat/assets.
val chatAddOn = findProject(":addon-chat")

android {
    namespace = "com.abracode.actionui.addontest"
    compileSdk = 36
    ndkVersion = "29.0.14206865"

    defaultConfig {
        applicationId = "com.abracode.actionui.addontest"
        minSdk = 31
        targetSdk = 36
        versionCode = 1
        versionName = "1.0"
    }

    buildTypes {
        release { isMinifyEnabled = false }
    }
    compileOptions {
        // 17 to match the AsyncImageCache library linked transitively through :addon-cachedimage.
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures {
        compose = true
    }
    // The HostSurface demo's C client (src/main/cpp), built with ndk-build from the NDK.
    externalNativeBuild {
        ndkBuild {
            path = file("src/main/cpp/Android.mk")
        }
    }
    // The HostSurface demo's Rust client, when built (ActionUIRust/BUILD_GUIDE.md, Android):
    // -PrustDemoLibs=<folder with arm64-v8a/libhost_surface_android.so>.
    (project.findProperty("rustDemoLibs") as String?)?.let { folder ->
        sourceSets.getByName("main").jniLibs.srcDir(folder)
    }
    if (diffAddOn != null) {
        sourceSets.getByName("main").assets.directories.add("src/diff/assets")
    }
    if (chatAddOn != null) {
        sourceSets.getByName("main").assets.directories.add("src/chat/assets")
    }
}

dependencies {
    implementation(project(":library"))
    // The add-on(s) under test. Each self-registers its element at startup via a ContentProvider.
    implementation(project(":addon-cachedimage"))
    implementation(project(":addon-richtext"))
    implementation(project(":addon-hostsurface"))
    diffAddOn?.let { implementation(it) }
    chatAddOn?.let { implementation(it) }

    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.compose.material3)
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.core.ktx)
}

// ── ActionUI JSON asset validation ───────────────────────────────────────────
// Same as the core demoApp: runs the shared Python validator over this app's add-on JSON files. Add-on element
// schemas (e.g. CachedImage) are auto-discovered from Add-ons/<AddOn>/Schemas when the validator runs in-place.
fun isPythonAvailable(): Boolean = try {
    ProcessBuilder("python3", "--version").redirectErrorStream(true).start().waitFor() == 0
} catch (e: Exception) {
    false
}

val verifyJsonResources by tasks.registering(Exec::class) {
    group = "verification"
    description = "Validate ActionUI add-on JSON assets for the Android platform."

    val repoRoot = rootProject.projectDir.parentFile
    val validator = repoRoot.resolve("Tools/verifier/validate_actionui.py")
    val assetsDirs = listOf("src/main/assets", "src/diff/assets", "src/chat/assets").map { layout.projectDirectory.dir(it).asFile }

    inputs.files(assetsDirs).withPropertyName("assets")
    inputs.file(validator).withPropertyName("validator")
    val marker = layout.buildDirectory.file("actionui/json-validation.ok")
    outputs.file(marker)

    workingDir = repoRoot
    commandLine(
        listOf("python3", validator.path) + assetsDirs.map { it.path } + listOf("--recursive", "--platform", "android"),
    )

    doFirst {
        if (!isPythonAvailable()) {
            logger.warn("python3 not found on PATH — skipping ActionUI JSON validation")
            throw StopExecutionException()
        }
        if (!validator.exists()) {
            logger.warn("ActionUI validator not found at $validator — skipping")
            throw StopExecutionException()
        }
    }
    doLast {
        marker.get().asFile.apply {
            parentFile.mkdirs()
            writeText("ok\n")
        }
    }
}

tasks.named("preBuild") {
    dependsOn(verifyJsonResources)
}
