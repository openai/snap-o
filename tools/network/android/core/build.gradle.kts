plugins {
    id("snapo.android.library")
    id("snapo.maven.publish")
    id("snapo.detekt")
    id("com.openai.snapo.tool-packager")
    alias(libs.plugins.kotlinx.serialization)
}

description = "Shared Android components used by Snap-O network inspection integrations."

android {
    namespace = "com.openai.snapo.network"
    lint {
        enable += "UnusedResources"
        error += "UnusedResources"
    }
}

// This build declares the Node repository in settings.gradle.kts.
node { distBaseUrl.set(null as String?) }

snapoTool {
    frontendDirectory = layout.projectDirectory.dir("../../frontend")
    id = "network"
    displayName = "Network"
    icon = "@drawable/snapo_network_inspector_icon"
}

dependencies {
    implementation(project(":tool-core"))
    api(libs.kotlinx.coroutines.core)
    // AGP 9's built-in Kotlin compiler can read the 1.11 API. JSON supplies the current runtime.
    api(libs.serialization.api)

    implementation(libs.androidx.annotation)
    implementation(libs.serialization.json)
    testImplementation(libs.junit4)
}

// Include sources outside each frontend directory in incremental builds.
tasks.named("buildSnapoToolFrontend") {
    inputs.dir(rootProject.file("tools/frontend"))
    inputs.dir(rootProject.file("tool-sdk/host/src"))
    inputs.file(rootProject.file("tool-sdk/host/tsconfig.build.json"))
}
