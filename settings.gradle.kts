pluginManagement {
    includeBuild("build-logic")
    includeBuild("tool-sdk/gradle-plugin")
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

dependencyResolutionManagement {
    versionCatalogs {
        create("published") { from(files("gradle/published.versions.toml")) }
    }
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
        ivy {
            name = "Node.js"
            url = uri("https://nodejs.org/dist/")
            patternLayout { artifact("v[revision]/[artifact](-v[revision]-[classifier]).[ext]") }
            metadataSources { artifact() }
            content { includeModule("org.nodejs", "node") }
        }
    }
}

rootProject.name = "snap-o"
include(":tool-core")
include(":tweaks-core")
include(":tweaks-core-noop")
include(":tweaks-views")
include(":tweaks")
include(":tweaks-noop")
include(":tweaks-overlay")
include(":tweaks-overlay-noop")
include(":network")
include(":network-okhttp3")
include(":network-okhttp3-noop")
include(":network-httpurlconnection")
include(":network-httpurlconnection-noop")
include(":samples:demo-tweaks")
include(":samples:demo-tweaks-views")
include(":samples:demo-okhttp")
include(":samples:demo-ktor-okhttp")
include(":samples:demo-httpurlconnection")
include(":samples:demo-shared")

// Group implementations without changing published Android artifact names.
project(":network").projectDir = file("tools/network/android/core")
project(":network-okhttp3").projectDir = file("tools/network/android/okhttp3")
project(":network-okhttp3-noop").projectDir = file("tools/network/android/okhttp3-noop")
project(":network-httpurlconnection").projectDir = file("tools/network/android/httpurlconnection")
project(":network-httpurlconnection-noop").projectDir = file("tools/network/android/httpurlconnection-noop")
project(":tweaks").projectDir = file("tools/tweaks/android/compose")
project(":tweaks-core").projectDir = file("tools/tweaks/android/core")
project(":tweaks-core-noop").projectDir = file("tools/tweaks/android/core-noop")
project(":tweaks-noop").projectDir = file("tools/tweaks/android/noop")
project(":tweaks-overlay").projectDir = file("tools/tweaks/android/overlay")
project(":tweaks-overlay-noop").projectDir = file("tools/tweaks/android/overlay-noop")
project(":tweaks-views").projectDir = file("tools/tweaks/android/views")
project(":tool-core").projectDir = file("tool-sdk/core")

project(":samples").projectDir = file("examples/android")

project(":samples:demo-httpurlconnection").projectDir = file("examples/android/demo-httpurlconnection")
project(":samples:demo-ktor-okhttp").projectDir = file("examples/android/demo-ktor-okhttp")
project(":samples:demo-okhttp").projectDir = file("examples/android/demo-okhttp")
project(":samples:demo-shared").projectDir = file("examples/android/demo-shared")
project(":samples:demo-tweaks").projectDir = file("examples/android/demo-tweaks")
project(":samples:demo-tweaks-views").projectDir = file("examples/android/demo-tweaks-views")
