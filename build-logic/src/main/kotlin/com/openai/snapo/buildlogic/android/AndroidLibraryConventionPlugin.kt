package com.openai.snapo.buildlogic.android

import com.android.build.api.dsl.LibraryExtension
import org.gradle.api.JavaVersion
import org.gradle.api.Plugin
import org.gradle.api.Project
import org.gradle.kotlin.dsl.configure
import org.gradle.kotlin.dsl.getByType

class AndroidLibraryConventionPlugin : Plugin<Project> {
    override fun apply(target: Project) {
        target.pluginManager.apply("com.android.library")

        val extension = target.extensions.getByType<LibraryExtension>()
        extension.apply {
            compileSdk {
                version = release(37) { minorApiLevel = 2 }
            }

            defaultConfig {
                minSdk = 24
                aarMetadata.minCompileSdk = 36
            }

            buildTypes {
                maybeCreate("release").apply {
                    isMinifyEnabled = false
                }
            }

            compileOptions {
                sourceCompatibility = JavaVersion.VERSION_11
                targetCompatibility = JavaVersion.VERSION_11
            }

        }
    }
}
