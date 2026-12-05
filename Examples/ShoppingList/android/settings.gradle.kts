// The Shopping List example's Android host: ActionUIGuestActivity runs the Rust app logic in ../rust (a guest),
// with the window from ../shared. ActionUI comes from the repository's ActionUIAndroid build: the library and the
// guest shell (libactionui.so and the activity).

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
        google()
        mavenCentral()
    }
}

rootProject.name = "ShoppingListAndroid"
include(":shoppinglist")

includeBuild("../../../ActionUIAndroid") {
    dependencySubstitution {
        substitute(module("com.abracode.actionui:library")).using(project(":library"))
        substitute(module("com.abracode.actionui:guest")).using(project(":guest"))
    }
}
