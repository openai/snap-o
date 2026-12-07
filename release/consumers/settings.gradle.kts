pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositories {
        providers.gradleProperty("snapoRepository").orNull?.let { repository ->
            exclusiveContent {
                forRepository { maven { url = uri(repository) } }
                filter { includeGroup("com.openai.snapo") }
            }
        }
        google()
        mavenCentral()
    }
    versionCatalogs {
        create("libs") {
            from(files("../../gradle/libs.versions.toml"))
            when (providers.gradleProperty("stack").get()) {
                "current" -> Unit
                "baseline" -> {
                    version("agp", "9.0.0")
                    version("kotlin", "2.2.10")
                    version("coroutines", "1.10.2")
                    version("serialization", "1.9.0")
                    version("okhttpBom", "5.3.2")
                    version("composeBom", "2026.01.00")
                }
                else -> error("Expected baseline or current stack")
            }
        }
    }
}

rootProject.name = "snapo-consumers"
for (app in listOf("network", "okhttp", "http", "views", "compose", "overlay")) {
    include(":$app")
    project(":$app").buildFileName = "../app.gradle.kts"
}
