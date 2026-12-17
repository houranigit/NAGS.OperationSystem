package com.nags.operations.ui.components

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.pager.PagerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import kotlin.math.abs

internal class PagerTapTransition(val select: (Int) -> Unit, val modifier: Modifier)

/** Jump directly to the tapped page and animate its content, leaving swipe motion to the pager. */
@Composable
internal fun rememberPagerTapTransition(pager: PagerState): PagerTapTransition {
    val motionScale = rememberCoroutineScope().coroutineContext[MotionDurationScale]
    val forward = if (LocalLayoutDirection.current == LayoutDirection.Rtl) -1f else 1f
    var entrance by remember(pager) { mutableStateOf(Animatable(0f)) }
    LaunchedEffect(entrance) {
        if (entrance.value != 0f) entrance.animateTo(0f, tween(220, easing = LinearOutSlowInEasing))
    }
    return remember(pager, forward, motionScale) {
        PagerTapTransition(
            select = { next ->
                if (next != pager.currentPage && motionScale?.scaleFactor != 0f) {
                    entrance = Animatable(if (next > pager.currentPage) forward else -forward)
                }
                pager.requestScrollToPage(next)
            },
            modifier = Modifier.graphicsLayer {
                val offset = entrance.value
                alpha = 1f - .75f * abs(offset)
                translationX = 12.dp.toPx() * offset
            },
        )
    }
}
