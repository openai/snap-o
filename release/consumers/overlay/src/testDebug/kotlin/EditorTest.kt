package com.example.consumer

import androidx.compose.runtime.MutableState
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assertRangeInfoEquals
import androidx.compose.ui.test.click
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
import androidx.compose.ui.unit.dp
import com.openai.snapo.tweaks.overlay.SnapOTweakOverlay
import com.openai.snapo.tweaks.overlay.SnapOTweakOverlaySettings
import com.openai.snapo.tweaks.tweak
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowProcess

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w400dp-h700dp")
class EditorTest {
    @Suppress("DEPRECATION") // The baseline uses the original Compose test API.
    @get:Rule
    val compose = createComposeRule()

    @Before
    fun enableOverlay() {
        val app = RuntimeEnvironment.getApplication()
        // The provider uses the app's process ID to name its socket.
        ShadowProcess.setPid(1234)
        checkNotNull(app.contentResolver.acquireContentProviderClient("${app.packageName}.snapo-tweaks-init")).close()
        SnapOTweakOverlaySettings.isEnabled = true
    }

    @Test
    fun editsNumericAndColorTweaks() {
        lateinit var radius: MutableState<Int>
        lateinit var color: MutableState<Color>
        compose.setContent {
            Editor { radiusState, colorState ->
                SideEffect {
                    radius = radiusState
                    color = colorState
                }
            }
        }
        compose.onNodeWithContentDescription("Open tweaks").performClick()
        val slider = compose.onNodeWithContentDescription("Radius")
        slider.assertRangeInfoEquals(ProgressBarRangeInfo(2f, 0f..10f, steps = 4))
        compose.runOnIdle { radius.value = 6 }
        slider.assertRangeInfoEquals(ProgressBarRangeInfo(6f, 0f..10f, steps = 4))
        slider.performTouchInput { click(Offset(right * 0.75f, centerY)) }
        compose.runOnIdle { assertEquals(8, radius.value) }

        compose.onNodeWithContentDescription("Choose color for Accent.", substring = true).performClick()
        val hue = compose.onNodeWithContentDescription("Hue color channel")
        compose.runOnIdle { color.value = Color.Blue }
        hue.assertRangeInfoEquals(ProgressBarRangeInfo(240f, 0f..360f))
        hue.performSemanticsAction(SemanticsActions.SetProgress) { set -> assertTrue(set(120f)) }
        compose.runOnIdle { assertEquals(Color.Green, color.value) }
    }

    @Test
    fun draggingTheThumbAllowsFineAdjustments() {
        lateinit var count: MutableState<Int>
        compose.setContent {
            val state = tweak(500, "Count", 0..1000, step = 1)
            SideEffect { count = state }
            SnapOTweakOverlay()
        }
        compose.onNodeWithContentDescription("Open tweaks").performClick()
        val slider = compose.onNodeWithContentDescription("Count")
        slider.performTouchInput { swipe(center, center + Offset(40.dp.toPx(), 0f)) }
        compose.runOnIdle { assertTrue("After a 40 dp drag: ${count.value}", count.value in 501..540) }
        slider.performTouchInput { click(Offset(right * 0.25f, centerY)) }
        compose.runOnIdle { assertTrue("After tapping the track: ${count.value}", count.value in 150..300) }
    }
}
