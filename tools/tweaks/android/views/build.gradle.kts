plugins {
    id("snapo.android.library")
    id("snapo.maven.publish")
    id("snapo.detekt")
}

description = "View bindings for Snap-O tweak values."

android { namespace = "com.openai.snapo.tweaks.views" }

dependencies {
    api(published.kotlinx.coroutines.core)
    implementation(published.kotlinx.coroutines.android)
    implementation(published.androidx.annotation)
}

val verifyNoComposeDependencies = tasks.register("verifyNoComposeDependencies") {
    group = "verification"
    description = "Checks that the View bindings have no Compose dependencies."
    doLast {
        listOf("debugRuntimeClasspath", "releaseRuntimeClasspath").forEach { name ->
            val compose = configurations.getByName(name).incoming.resolutionResult.allComponents
                .mapNotNull { it.moduleVersion }
                .filter { it.group.startsWith("androidx.compose") }
            check(compose.isEmpty()) { "$name includes Compose: $compose" }
        }
    }
}

tasks.named("check") { dependsOn(verifyNoComposeDependencies) }
