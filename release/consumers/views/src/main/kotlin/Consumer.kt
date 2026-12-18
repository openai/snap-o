package com.example.consumer

import android.view.View
import com.openai.snapo.tweaks.TweakScope
import com.openai.snapo.tweaks.views.bindTweak
import java.io.Closeable

fun View.bindOpacity(scope: TweakScope): Closeable =
    bindTweak(scope.tweak(1f, "Opacity", 0f..1f)) { alpha = it }
