package com.example.consumer

import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import com.openai.snapo.tweaks.overlay.SnapOTweakOverlaySettings
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class NoopTest {
    @Suppress("DEPRECATION") // The baseline uses the original Compose test API.
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun releaseHasNoProviderOrOverlay() {
        val app = RuntimeEnvironment.getApplication()
        assertNull(app.packageManager.resolveContentProvider("${app.packageName}.snapo-tweaks-init", 0))
        SnapOTweakOverlaySettings.isEnabled = true
        assertFalse(SnapOTweakOverlaySettings.isEnabled)
        compose.setContent { Editor { _, _ -> } }
        compose.onNodeWithContentDescription("Open tweaks").assertDoesNotExist()
    }
}
