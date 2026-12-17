package com.nags.operations.ui.home

import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.roundToInt

/** Finger travel controls the visible fraction. Only the release chooses a resting position. */
internal data class NavigationScrollState(
    val collapseFraction: Float = 0f,
    private val directionDistanceDp: Float = 0f,
) {
    fun onConsumedScroll(consumedYDp: Float, travelDp: Float = 82f): NavigationScrollState {
        if (!consumedYDp.isFinite() || consumedYDp == 0f || !travelDp.isFinite() || travelDp <= 0f) return this
        val sameDirection = (consumedYDp > 0f) == (directionDistanceDp > 0f)
        val distance = (if (sameDirection) directionDistanceDp else 0f) + consumedYDp
        return NavigationScrollState(
            (collapseFraction - consumedYDp / travelDp).coerceIn(0f, 1f),
            distance.coerceIn(-travelDp, travelDp),
        )
    }

    fun settled(atTop: Boolean = false, stops: List<Float> = listOf(0f, 1f)): NavigationScrollState {
        if (atTop || directionDistanceDp >= 12f) return NavigationScrollState()
        val nearest = stops.minBy { abs(it - collapseFraction) }
        return NavigationScrollState(nearest.coerceIn(0f, 1f))
    }
}

/** A flick chooses the adjoining page in its direction. A slow release takes the nearest page. */
internal fun dockSnapPage(position: Float, velocityDp: Float): Int = when {
    velocityDp > 400f -> ceil(position).toInt()
    velocityDp < -400f -> floor(position).toInt()
    else -> position.roundToInt()
}.coerceIn(MePage, ProfilePage)
