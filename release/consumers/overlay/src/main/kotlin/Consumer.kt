package com.example.consumer

import androidx.compose.runtime.Composable
import androidx.compose.runtime.MutableState
import androidx.compose.ui.graphics.Color
import com.openai.snapo.tweaks.overlay.SnapOTweakOverlay
import com.openai.snapo.tweaks.tweak

@Composable
fun Editor(content: @Composable (MutableState<Int>, MutableState<Color>) -> Unit) {
    val radius = tweak(2, "Radius", 0..10, step = 2)
    val color = tweak(Color.Red, "Accent")
    content(radius, color)
    SnapOTweakOverlay()
}
