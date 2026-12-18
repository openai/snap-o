plugins {
    id("snapo.android.library")
    id("snapo.maven.publish")
    id("snapo.detekt")
    alias(libs.plugins.kotlin.compose)
}

description = "Optional in-app Compose overlay for inspecting and adjusting Snap-O Tweaks."

android {
    namespace = "com.openai.snapo.tweaks.overlay"

    buildFeatures {
        compose = true
    }

    testOptions.unitTests.isIncludeAndroidResources = true
}

dependencies {
    implementation(project(":tweaks"))

    api(published.androidx.compose.runtime)
    api(published.androidx.compose.ui)

    implementation(published.androidx.compose.ui.graphics)
    implementation(published.androidx.compose.foundation)
    implementation(published.androidx.compose.material3)
    // Preserve the ripple version previously selected by the Compose BOM.
    implementation(published.androidx.compose.material.ripple)
    implementation(published.androidx.core.ktx)

    debugImplementation(published.androidx.compose.ui.tooling.preview)
    debugRuntimeOnly(published.androidx.compose.ui.tooling)

    testImplementation(libs.junit4)
    testImplementation(published.androidx.compose.ui.test.junit4)
    testImplementation(published.androidx.compose.ui.test.manifest)
    testImplementation(libs.robolectric)
}
