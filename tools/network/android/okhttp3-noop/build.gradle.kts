plugins {
    id("snapo.android.library")
    id("snapo.maven.publish")
    id("snapo.detekt")
}

description = "No-op OkHttp integration for disabling Snap-O network interception in release builds."

android {
    namespace = "com.openai.snapo.network.okhttp3"
}

dependencies {
    api(published.okhttp3.okhttp)
    api(published.kotlinx.coroutines.core)
}
