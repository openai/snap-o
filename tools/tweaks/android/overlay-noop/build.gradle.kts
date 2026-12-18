plugins {
    id("snapo.android.library")
    id("snapo.maven.publish")
    id("snapo.detekt")
    alias(libs.plugins.kotlin.compose)
}

description = "No-op Compose tweak overlay for excluding the floating tool from release builds."

android {
    namespace = "com.openai.snapo.tweaks.overlay"

    buildFeatures {
        compose = true
    }
}

dependencies {
    api(published.androidx.compose.runtime)
    api(published.androidx.compose.ui)
}
