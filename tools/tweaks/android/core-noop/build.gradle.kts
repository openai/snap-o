plugins {
    id("snapo.android.library")
    id("snapo.maven.publish")
    id("snapo.detekt")
}

description = "No-op Compose-free tweaks for release builds."

android { namespace = "com.openai.snapo.tweaks.core" }

dependencies {
    api(published.kotlinx.coroutines.core)
    implementation(published.kotlinx.coroutines.android)
    implementation(published.androidx.annotation)
    testImplementation(libs.junit4)
    testImplementation(published.kotlinx.coroutines.test)
}

val verifyNoComposeDependencies = tasks.register("verifyNoComposeDependencies") {
    group = "verification"
    description = "Checks that the core has no Compose dependencies."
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
