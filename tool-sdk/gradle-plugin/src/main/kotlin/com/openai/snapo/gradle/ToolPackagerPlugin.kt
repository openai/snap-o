package com.openai.snapo.gradle

import com.android.build.api.dsl.CommonExtension
import com.android.build.api.variant.AndroidComponentsExtension
import com.github.gradle.node.NodeExtension
import com.github.gradle.node.NodePlugin
import com.github.gradle.node.npm.task.NpmInstallTask
import com.github.gradle.node.npm.task.NpmTask
import com.github.gradle.node.task.NodeSetupTask
import org.gradle.api.Action
import org.gradle.api.Plugin
import org.gradle.api.Project
import org.gradle.api.file.DirectoryProperty
import org.gradle.api.tasks.OutputDirectory
import org.gradle.api.tasks.PathSensitivity
import org.gradle.api.tasks.bundling.Zip
import org.gradle.kotlin.dsl.create
import org.gradle.kotlin.dsl.getByType
import org.gradle.kotlin.dsl.named
import org.gradle.kotlin.dsl.register
import org.gradle.kotlin.dsl.withType
import org.gradle.process.ExecSpec
import org.gradle.work.DisableCachingByDefault

@DisableCachingByDefault(because = "Frontend build scripts can read files and environment variables outside the declared inputs")
abstract class ToolBuildTask : NpmTask() {
    @get:OutputDirectory abstract val outputDirectory: DirectoryProperty
}

class ToolPackagerPlugin : Plugin<Project> {
    override fun apply(project: Project) = with(project) {
        val tool = extensions.create<ToolExtension>("snapoTool")
        tool.frontendDirectory.convention(layout.projectDirectory.dir("frontend"))

        pluginManager.apply(NodePlugin::class.java)
        val node = extensions.getByType<NodeExtension>().apply {
            version.set("26.14.0")
            download.set(true)
            npmVersion.convention(download.map { managed -> if (managed) "12.2.3" else "" })
            nodeProjectDir.set(tool.frontendDirectory)
            npmInstallCommand.set("ci")
            enableTaskRules.set(false)
        }
        val prepareNode = tasks.register<PrepareNodeInstallationTask>("prepareSnapoNodeInstallation") {
            description = "Removes damaged managed Node installations before setup."
            download.set(node.download)
            workDirectory.set(node.workDir)
        }
        tasks.named<NodeSetupTask>(NodeSetupTask.NAME) {
            dependsOn(prepareNode)
        }
        val downloadNode = node.download
        val installedPath = providers.environmentVariable("Path").orElse(providers.environmentVariable("PATH"))
        tasks.withType<NpmTask>().configureEach {
            // node-gradle 7.1.0 prepends its cached runtime even when download is false.
            execOverrides.convention(downloadNode.zip(installedPath) { download, path ->
                Action<ExecSpec> {
                    if (!download) {
                        val key = if (environment.containsKey("Path")) "Path" else "PATH"
                        environment(key, path)
                    }
                }
            })
        }
        val starter = tasks.register<ToolFrontendInitTask>("writeSnapoToolFrontend") {
            frontendDirectory.set(tool.frontendDirectory)
        }
        val sdk = tasks.register<ToolHostSdkTask>("prepareSnapoToolHost") {
            description = "Restores the bundled host SDK for the frontend."
            outputDirectory.set(tool.frontendDirectory.dir(".gradle/tool-host"))
            mustRunAfter(starter)
        }
        val install = tasks.named<NpmInstallTask>(NpmInstallTask.NAME) {
            dependsOn(sdk)
        }
        tasks.register<NpmTask>("installSnapoToolDependencies") {
            group = "snapo"
            description = "Installs frontend dependencies and updates the lockfile."
            dependsOn(sdk)
            npmCommand.set(listOf("install"))
        }
        tasks.register<NpmTask>("initSnapoToolFrontend") {
            group = "snapo"
            description = "Creates a Preact frontend and installs its dependencies."
            dependsOn(starter, sdk)
            npmCommand.set(listOf("install"))
        }
        val build = tasks.register<ToolBuildTask>("buildSnapoToolFrontend") {
            group = "snapo"
            description = "Builds the tool frontend."
            inputs.files(install).withPropertyName("frontendDependencies").withPathSensitivity(PathSensitivity.RELATIVE)
            inputs.files(sdk).withPropertyName("hostSdk").withPathSensitivity(PathSensitivity.RELATIVE)
            npmCommand.set(listOf("run", "build"))
            inputs.files(tool.frontendDirectory.map {
                it.asFileTree.matching { exclude("node_modules/**", "dist/**", ".gradle/**") }
            }).withPropertyName("frontendSources").withPathSensitivity(PathSensitivity.RELATIVE)
            outputDirectory.convention(tool.frontendDirectory.dir("dist"))
        }
        tool.frontendAssets.convention(build.flatMap { it.outputDirectory })
        val archive = tasks.register<Zip>("zipSnapoToolFrontend") {
            description = "Packages the tool frontend."
            from(tool.frontendAssets)
            archiveFileName.set("frontend.zip")
            destinationDirectory.set(layout.buildDirectory.dir("intermediates/snapo/frontend"))
            isPreserveFileTimestamps = false
            isReproducibleFileOrder = true
        }
        tasks.register<NpmTask>("devSnapoToolFrontend") {
            group = "snapo"
            description = "Runs the tool development server until stopped."
            dependsOn(install)
            npmCommand.set(listOf("run", "dev"))
        }

        listOf("com.android.application", "com.android.library").forEach { androidPlugin ->
            pluginManager.withPlugin(androidPlugin) {
                val androidComponents = extensions.getByType(AndroidComponentsExtension::class.java)
                androidComponents.finalizeDsl {
                    // Lint must read the generated descriptor to find the icon reference.
                    extensions.getByType(CommonExtension::class.java).lint.checkGeneratedSources = true
                }
                androidComponents.onVariants { variant ->
                    val suffix = variant.name.replaceFirstChar { it.uppercaseChar() }
                    val assets = tasks.register<ToolAssetsTask>("package${suffix}SnapoToolAssets") {
                        toolId.set(tool.id)
                        frontendArchive.set(archive.flatMap { it.archiveFile })
                    }
                    val metadata = tasks.register<ToolMetadataTask>("generate${suffix}SnapoToolMetadata") {
                        namespace.set(variant.namespace)
                        toolId.set(tool.id)
                        displayName.set(tool.displayName)
                        icon.set(tool.icon)
                    }
                    variant.sources.assets?.addGeneratedSourceDirectory(assets, ToolAssetsTask::outputDirectory)
                    variant.sources.res?.addGeneratedSourceDirectory(metadata, ToolMetadataTask::resourceDirectory)
                    variant.sources.java?.addGeneratedSourceDirectory(metadata, ToolMetadataTask::sourceDirectory)
                    variant.sources.manifests.addGeneratedManifestFile(metadata, ToolMetadataTask::manifestFile)
                }
            }
        }
    }
}
