import com.android.build.api.variant.HostTestBuilder
import org.gradle.api.artifacts.component.ModuleComponentIdentifier
import org.gradle.api.artifacts.result.UnresolvedDependencyResult

plugins {
    id("com.android.application")
}

val usesCompose = name in setOf("compose", "overlay")
val testsRequests = name in setOf("okhttp", "http")
if (usesCompose) apply(plugin = "org.jetbrains.kotlin.plugin.compose")

android {
    namespace = "com.example.consumer"
    if (providers.gradleProperty("stack").get() == "baseline") {
        compileSdk = 36
    } else {
        compileSdk { version = release(37) { minorApiLevel = 2 } }
    }
    defaultConfig {
        minSdk = 24
        targetSdk = 36
    }
    buildFeatures.compose = usesCompose
    buildTypes.named("release") {
        isMinifyEnabled = true
        proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), rootProject.file("consumer.pro"))
    }
    sourceSets.named("main") { manifest.srcFile(rootProject.file("AndroidManifest.xml")) }
    if (testsRequests) sourceSets.named("test") { kotlin.directories.add("../requests") }
    testOptions.unitTests.isIncludeAndroidResources = usesCompose
}

androidComponents {
    beforeVariants(selector().withBuildType("release")) { variant ->
        variant.hostTests.getValue(HostTestBuilder.UNIT_TEST_TYPE).enable = true
    }
}

fun DependencyHandler.snapo(artifact: String, hasNoop: Boolean = true) {
    val version = providers.gradleProperty("snapoVersion").orNull ?: return
    val releaseArtifact = if (hasNoop) "$artifact-noop" else artifact
    add("debugImplementation", "com.openai.snapo:$artifact:$version")
    add("releaseImplementation", "com.openai.snapo:$releaseArtifact:$version")
}

dependencies {
    testImplementation(libs.junit4)
    if (testsRequests) testImplementation(libs.okhttp3.mockwebserver3)
    if (usesCompose) {
        implementation(platform(libs.androidx.compose.bom))
        implementation("androidx.compose.runtime:runtime")
    }

    when (project.name) {
        "network" -> {
            implementation(libs.serialization.json)
            snapo("network", hasNoop = false)
            snapo("tool-core", hasNoop = false)
        }
        "okhttp" -> {
            implementation(platform(libs.okhttp3.bom))
            implementation("com.squareup.okhttp3:okhttp")
            implementation("com.squareup.okhttp3:okhttp-coroutines")
            snapo("network-okhttp3")
        }
        "http" -> {
            implementation(libs.serialization.json)
            snapo("network-httpurlconnection")
        }
        "views" -> {
            implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:${libs.versions.coroutines.get()}")
            snapo("tweaks-core")
            snapo("tweaks-views", hasNoop = false)
        }
        "compose" -> snapo("tweaks")
        "overlay" -> {
            implementation("androidx.compose.material3:material3")
            implementation("androidx.compose.ui:ui-test-manifest")
            testImplementation("androidx.compose.ui:ui-test-junit4")
            testImplementation(libs.robolectric)
            snapo("tweaks")
            snapo("tweaks-overlay")
        }
    }
}

tasks.register("snapshot") {
    val directory = providers.gradleProperty("snapshotDirectory")
    val filename = "${project.name}.txt"
    doLast {
        file(directory.get()).resolve(filename).bufferedWriter().use { out ->
            for (classpath in listOf(
                "debugCompileClasspath", "debugRuntimeClasspath",
                "releaseCompileClasspath", "releaseRuntimeClasspath",
            )) {
                val resolution = configurations.getByName(classpath).incoming.resolutionResult
                resolution.allDependencies.filterIsInstance<UnresolvedDependencyResult>()
                    .forEach { throw it.failure }
                for (component in resolution.allComponents) {
                    val id = component.id as? ModuleComponentIdentifier ?: continue
                    out.appendLine("$classpath ${id.group}:${id.module} ${id.version}")
                }
            }
        }
    }
}
