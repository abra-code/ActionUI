// The Shopping List's Android app. Its Kotlin is ActionUI's guest shell (ActionUIGuestActivity, named in the
// manifest); the app logic is the Rust crate in ../../rust, built here with cargo as libshopping_list.so for each
// ABI and packaged with the app. The window's JSON comes from ../../shared, as on Apple systems.
//
// Needs Rust (https://rustup.rs) with the Android targets: rustup target add aarch64-linux-android
// (and x86_64-linux-android for an x86_64 emulator, adding "x86_64" to rustAbis below).

import org.gradle.api.tasks.Exec

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

// The ABIs the Rust library is built for, and their Rust targets.
val rustAbis = mapOf("arm64-v8a" to "aarch64-linux-android")
val rustLibs = layout.buildDirectory.dir("rust-libs")
val rustCrate = file("../../rust")
val actionUIAndroid = file("../../../../ActionUIAndroid")

android {
    namespace = "com.abracode.actionui.examples.shoppinglist"
    compileSdk = 36
    ndkVersion = "29.0.14206865"

    defaultConfig {
        applicationId = "com.abracode.actionui.examples.shoppinglist"
        minSdk = 31
        targetSdk = 36
        versionCode = 1
        versionName = "1.0"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        ndk {
            abiFilters += rustAbis.keys
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
    buildFeatures { compose = true }
    // ShoppingList.json, the window the Rust code opens by name (ItemSheet.json is built into the library).
    sourceSets["main"].assets.directories.add("../../shared")
    sourceSets["main"].jniLibs.directories.add(rustLibs.get().asFile.path)
}

// cargo, as rustup installs it.
val cargo = (System.getenv("CARGO_HOME") ?: "${System.getProperty("user.home")}/.cargo") + "/bin/cargo"

// The NDK's clang for linking, from the NDK this app names (ndkVersion).
fun ndkClang(target: String): String {
    val host = if (System.getProperty("os.name").startsWith("Mac")) "darwin-x86_64" else "linux-x86_64"
    return androidComponents.sdkComponents.ndkDirectory.get().asFile.resolve("toolchains/llvm/prebuilt/$host/bin/${target}31-clang").path
}

// One cargo build per ABI: the crate as a shared library with the guest feature, linked against libactionui.so
// from the guest shell's build (ActionUIAndroid :guest), then copied to build/rust-libs/<abi>.
val rustTasks = rustAbis.map { (abi, target) ->
    tasks.register<Exec>("buildRust-$abi") {
        dependsOn(gradle.includedBuild("ActionUIAndroid").task(":guest:buildNdkBuildRelease"))
        // Always runs: cargo knows what the library depends on (the actionui crates in ActionUIRust among them)
        // and does nothing when it is up to date.
        outputs.upToDateWhen { false }
        outputs.dir(rustLibs.map { it.dir(abi) })
        commandLine(cargo, "rustc", "--lib", "--crate-type", "cdylib", "--release", "--features", "guest",
            "--target", target, "--manifest-path", rustCrate.resolve("Cargo.toml").path)
        doFirst {
            if (!File(cargo).isFile) {
                throw GradleException("cargo is not at $cargo. Install Rust from https://rustup.rs, or set CARGO_HOME.")
            }
            // The folder of libactionui.so for this ABI, found once the guest shell is built (the newest, if an
            // older build configuration left another).
            val actionUILib = fileTree(actionUIAndroid.resolve("guest/build/intermediates/cxx/Release")) {
                include("**/obj/local/$abi/libactionui.so")
            }.files.maxByOrNull { it.lastModified() } ?: throw GradleException("libactionui.so for $abi was not built (ActionUIAndroid :guest)")
            val clang = ndkClang(target)
            val upper = target.uppercase().replace('-', '_')
            environment("ACTIONUI_ANDROID_LIB_DIR", actionUILib.parentFile.path)
            environment("CARGO_TARGET_${upper}_LINKER", clang)
            environment("CC_${target.replace('-', '_')}", clang)
            environment("AR_${target.replace('-', '_')}", File(clang).parentFile.resolve("llvm-ar").path)
        }
        doLast {
            copy {
                from(rustCrate.resolve("target/$target/release/libshopping_list.so"))
                into(rustLibs.get().dir(abi))
            }
        }
    }
}
tasks.named("preBuild") { dependsOn(rustTasks) }

dependencies {
    implementation("com.abracode.actionui:guest")
    implementation(platform("androidx.compose:compose-bom:2026.02.01"))
    implementation("androidx.activity:activity-compose:1.8.0")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.ui:ui")

    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    androidTestImplementation(platform("androidx.compose:compose-bom:2026.02.01"))
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
}
