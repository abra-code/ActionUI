pluginManagement {
    repositories {
        google {
            content {
                includeGroupByRegex("com\\.android.*")
                includeGroupByRegex("com\\.google.*")
                includeGroupByRegex("androidx.*")
            }
        }
        mavenCentral()
        gradlePluginPortal()
    }
}
plugins {
    id("org.gradle.toolchains.foojay-resolver-convention") version "1.0.0"
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        // Google's repository serves only the groups it owns, as for the plugins above: a
        // library of any other group comes from Maven Central and from nowhere else.
        google {
            content {
                includeGroupByRegex("com\\.android.*")
                includeGroupByRegex("com\\.google.*")
                includeGroupByRegex("androidx.*")
            }
        }
        mavenCentral()
    }
}

rootProject.name = "ActionUIAndroid"

include(":demoApp")
include(":library")
include(":map-osm")
include(":map-google")
// The HostSurface add-on has no dependency beyond the core library, so it is always part of the build.
include(":addon-hostsurface")
// The shell for app logic in C or Rust (libactionui.so and ActionUIGuestActivity).
include(":guest")
include(":guest-testapp")

// Add-ons are OPTIONAL, mirroring the Apple side where the core demo app links no add-ons and a separate
// ActionUIAddOnTestApp exercises them. The CachedImage add-on depends on the AsyncImageCache library, consumed
// as a composite build (its `com.abracode:asyncimagecache` module is substituted for the binary dependency).
// AsyncImageCache lives beside the ActionUI repo (this build is nested one level deeper as
// ActionUI/ActionUIAndroid), so it is two directories up. Include the composite build and the add-on modules
// ONLY when that sibling checkout is present, so a standalone ActionUIAndroid checkout still configures and
// builds the core library + demoApp with no dependency on AsyncImageCache.
val asyncImageCacheBuild = rootDir.resolve("../../AsyncImageCache/android")
if (asyncImageCacheBuild.exists()) {
    includeBuild(asyncImageCacheBuild)
    include(":addon-cachedimage")
    include(":addon-testapp")
} else {
    println("[ActionUIAndroid] AsyncImageCache not found at $asyncImageCacheBuild; " +
        "skipping :addon-cachedimage and :addon-testapp (core build unaffected).")
}

// The RichText add-on wraps the RichText Compose renderer, consumed via composite build (its
// `com.abracode:richtext` module is substituted for the binary dependency). RichText itself depends on
// AsyncImageCache (inline images), so it needs the AsyncImageCache composite build above too - hence the guard
// requires BOTH sibling checkouts. RichText lives beside ActionUI (this build is nested one level deeper as
// ActionUI/ActionUIAndroid), so it is two directories up. Include ONLY when present, so a standalone checkout
// still configures the core library + demoApp.
val richTextBuild = rootDir.resolve("../../RichText/android")
if (richTextBuild.exists() && asyncImageCacheBuild.exists()) {
    // Name it explicitly: its directory is also "android" (like AsyncImageCache/android), which would collide on
    // the default dir-derived build path ":android". The name is just a build identifier; the dependency
    // substitution is by the com.abracode:richtext coordinate, so naming does not affect it. RichText's own
    // settings include AsyncImageCache/android too, but that is the same directory as the include above, so
    // Gradle coalesces them into one build.
    includeBuild(richTextBuild) { name = "richtext" }
    include(":addon-richtext")
} else {
    println("[ActionUIAndroid] RichText not found at $richTextBuild (or AsyncImageCache missing); " +
        "skipping :addon-richtext (core build unaffected).")
}

// The Diff add-on wraps the DiffView Compose view, consumed via composite build like the ones above. DiffView lives
// beside ActionUI, two directories up, and is included ONLY when present, so a standalone checkout still configures
// the core library + demoApp. It is named for the same reason as RichText: its directory is also "android".
val diffViewBuild = rootDir.resolve("../../DiffView/android")
if (diffViewBuild.exists()) {
    includeBuild(diffViewBuild) { name = "diffview" }
    include(":addon-diff")
} else {
    println("[ActionUIAndroid] DiffView not found at $diffViewBuild; skipping :addon-diff (core build unaffected).")
}

// The Chat add-on wraps the ChatView Compose view, consumed the same way. ChatView draws with RichText, DiffView and
// AsyncImageCache, so it needs their checkouts too. :addon-chat-acp is its transport to an agent on another machine,
// and :addon-chat-openai the one to a server with the API of OpenAI.
val chatViewBuild = rootDir.resolve("../../ChatView/android")
if (chatViewBuild.exists() && diffViewBuild.exists() && richTextBuild.exists() && asyncImageCacheBuild.exists()) {
    includeBuild(chatViewBuild) { name = "chatview" }
    include(":addon-chat")
    include(":addon-chat-acp")
    include(":addon-chat-openai")
} else {
    println("[ActionUIAndroid] ChatView not found at $chatViewBuild (or a package it needs is missing); " +
        "skipping :addon-chat (core build unaffected).")
}
