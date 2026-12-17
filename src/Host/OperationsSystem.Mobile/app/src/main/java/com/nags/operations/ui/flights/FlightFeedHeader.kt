package com.nags.operations.ui.flights

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import com.nags.operations.ui.home.NavigationScrollState
import kotlin.math.abs
import kotlin.math.roundToInt

/** Move the header and sticky date together without taking motion from the list or refresh. */
internal class FlightFeedHeader(private val density: Float, private val enabled: Boolean) : NestedScrollConnection {
    private var heightDp = 0f
    private var motion by mutableStateOf(NavigationScrollState())

    override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
        if (enabled && abs(consumed.y) > abs(consumed.x)) {
            motion = motion.onConsumedScroll(consumed.y / density, heightDp)
        }
        return Offset.Zero
    }

    fun settle(atTop: Boolean, tabs: Boolean) {
        val stops = buildList {
            add(0f)
            if (heightDp > 48f) add(48f / heightDp)
            if (tabs && heightDp > 91f) add(91f / heightDp)
            add(1f)
        }
        motion = motion.settled(atTop, stops)
    }

    @Composable
    fun placement(scrolling: Boolean): Modifier {
        val hidden by animateFloatAsState(motion.collapseFraction,
            animationSpec = spring(dampingRatio = 1f, stiffness = if (scrolling) 1250f else 420f),
            visibilityThreshold = .001f, label = "Flight header offset")
        return Modifier.clipToBounds().layout { measurable, constraints ->
            val row = measurable.measure(constraints)
            heightDp = row.height / density
            val offset = (row.height * hidden).roundToInt().coerceIn(0, row.height)
            layout(row.width, row.height - offset) { row.placeRelative(0, -offset) }
        }
    }
}

@Composable
internal fun rememberFeedHeader(
    list: LazyListState, searching: Boolean, tabs: Boolean, active: Boolean, onTop: () -> Unit,
): FlightFeedHeader {
    val density = LocalDensity.current.density
    val header = remember(list, density, searching) { FlightFeedHeader(density, !searching) }
    val resetDock by rememberUpdatedState(onTop)
    LaunchedEffect(header, active) {
        if (active) snapshotFlow { list.isScrollInProgress to list.canScrollBackward }.collect { (scrolling, awayFromTop) ->
            if (!scrolling || !awayFromTop) header.settle(atTop = !awayFromTop, tabs = tabs)
            if (!awayFromTop) resetDock()
        }
    }
    return header
}
