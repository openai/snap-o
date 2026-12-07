package com.example.consumer

import androidx.compose.runtime.Composable
import com.openai.snapo.tweaks.tweak

@Composable
fun radius(): Int = tweak(2, "Radius", 0..10, step = 2).value
