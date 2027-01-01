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
// ActionUIAddOnTestApp exercises them. Four add-on libraries live in their own repositories and are consumed as
// composite builds (the `com.abracode:<name>` module is substituted for the binary dependency) from checkouts
// beside the ActionUI repo. This build is nested one level deeper, as ActionUI/ActionUIAndroid, so a checkout is
// two directories up.
//
// A checkout is built in ONLY when the build names it. A folder that merely sits beside ActionUI is not enough:
// its Gradle scripts run with the rights of this build, so which code takes part is a choice, never a find.
// Name the checkouts in one of two places, as a list separated by commas (or "all"):
//   - the Gradle property:  ./gradlew -Pactionui.siblingBuilds=AsyncImageCache,RichText ...
//     (or the same key in ~/.gradle/gradle.properties)
//   - the file local.properties of this folder, which is not under version control:
//     actionui.siblingBuilds=all
// The Gradle property wins when both are set, and an empty one (-Pactionui.siblingBuilds=) names none, whatever
// local.properties says. With no checkout named, the core library, :demoApp and the modules above build with no
// dependency on the other repositories.
val siblingBuildsKey = "actionui.siblingBuilds"
val siblingBuildFolders = linkedMapOf(
    "asyncimagecache" to "AsyncImageCache",
    "richtext" to "RichText",
    "diffview" to "DiffView",
    "chatview" to "ChatView",
)
// What each checkout needs besides itself: RichText draws inline images with AsyncImageCache, and ChatView draws
// with RichText, DiffView and AsyncImageCache.
val siblingBuildNeeds = mapOf(
    "richtext" to listOf("asyncimagecache"),
    "chatview" to listOf("asyncimagecache", "richtext", "diffview"),
)

fun siblingBuildsSetting(): String? {
    val fromProperty = providers.gradleProperty(siblingBuildsKey).orNull
    if (fromProperty != null) {
        return fromProperty
    }
    val localFile = rootDir.resolve("local.properties")
    if (!localFile.isFile) {
        return null
    }
    val local = java.util.Properties()
    localFile.inputStream().use { local.load(it) }
    return local.getProperty(siblingBuildsKey)
}

val namedSiblingBuilds: Set<String> = run {
    val words = (siblingBuildsSetting() ?: "").split(",").map { it.trim().lowercase() }.filter { it.isNotEmpty() }
    for (word in words) {
        if (word != "all" && word !in siblingBuildFolders) {
            throw GradleException(
                "$siblingBuildsKey names \"$word\", which is not one of " +
                    "${siblingBuildFolders.values.joinToString(", ")} (or \"all\")."
            )
        }
    }
    val names = if (words.contains("all")) siblingBuildFolders.keys.toList() else words
    for (name in names) {
        val folder = siblingBuildFolders.getValue(name)
        if (!rootDir.resolve("../../$folder/android").isDirectory) {
            throw GradleException(
                "$siblingBuildsKey names $folder, but there is no folder " +
                    "${rootDir.resolve("../../$folder/android").normalize()}. Check out $folder beside ActionUI or " +
                    "take it off the list."
            )
        }
        for (needed in siblingBuildNeeds[name].orEmpty()) {
            if (needed !in names) {
                throw GradleException(
                    "$siblingBuildsKey names $folder, which also needs ${siblingBuildFolders.getValue(needed)}. " +
                        "Add it to the list."
                )
            }
        }
    }
    names.toSet()
}

// The commit a checkout is at, for the line printed below, so a build log says which code was built in.
fun siblingBuildCommit(folder: File): String {
    return try {
        val answer = providers.exec {
            commandLine("git", "-C", folder.path, "rev-parse", "--short=12", "HEAD")
            isIgnoreExitValue = true
        }
        val commit = answer.standardOutput.asText.get().trim()
        if (answer.result.get().exitValue == 0 && commit.isNotEmpty()) "commit $commit" else "commit unknown"
    } catch (problem: Exception) {
        "commit unknown"
    }
}

// The folder of a checkout when the build names it, else null. Prints one line either way for a checkout that
// is present, so a folder left out is never a surprise.
fun siblingBuild(name: String): File? {
    val folder = siblingBuildFolders.getValue(name)
    val build = rootDir.resolve("../../$folder/android").normalize()
    if (name in namedSiblingBuilds) {
        println("[ActionUIAndroid] Building in $folder from $build (${siblingBuildCommit(build.parentFile)}).")
        return build
    }
    if (build.isDirectory) {
        println("[ActionUIAndroid] $folder is at $build but $siblingBuildsKey does not name it; left out.")
    }
    return null
}

// The CachedImage add-on depends on the AsyncImageCache library.
val asyncImageCacheBuild = siblingBuild("asyncimagecache")
if (asyncImageCacheBuild != null) {
    includeBuild(asyncImageCacheBuild)
    include(":addon-cachedimage")
}

// The RichText add-on wraps the RichText Compose renderer.
val richTextBuild = siblingBuild("richtext")
if (richTextBuild != null) {
    // Name it explicitly: its directory is also "android" (like AsyncImageCache/android), which would collide on
    // the default dir-derived build path ":android". The name is just a build identifier; the dependency
    // substitution is by the com.abracode:richtext coordinate, so naming does not affect it. RichText's own
    // settings include AsyncImageCache/android too, but that is the same directory as the include above, so
    // Gradle coalesces them into one build.
    includeBuild(richTextBuild) { name = "richtext" }
    include(":addon-richtext")
    // The add-on test app links the CachedImage and RichText add-ons always, and the Diff and Chat add-ons when
    // they are part of the build.
    include(":addon-testapp")
}

// The Diff add-on wraps the DiffView Compose view. It is named for the same reason as RichText: its directory is
// also "android".
val diffViewBuild = siblingBuild("diffview")
if (diffViewBuild != null) {
    includeBuild(diffViewBuild) { name = "diffview" }
    include(":addon-diff")
}

// The Chat add-on wraps the ChatView Compose view. :addon-chat-acp is its transport to an agent on another
// machine, and :addon-chat-openai the one to a server with the API of OpenAI.
val chatViewBuild = siblingBuild("chatview")
if (chatViewBuild != null) {
    includeBuild(chatViewBuild) { name = "chatview" }
    include(":addon-chat")
    include(":addon-chat-acp")
    include(":addon-chat-openai")
}
