package com.nags.operations.ui.flights

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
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

/** Move the header and sticky date together. Never consume a drag needed by the list or refresh. */
internal class FlightFeedHeader(private val density: Float, private val enabled: Boolean) : NestedScrollConnection {
    private var direction = NavigationScrollState()
    private var fullHeight = 0f
    private var retreat by mutableFloatStateOf(0f)

    override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
        if (!enabled || abs(consumed.y) <= abs(consumed.x)) return Offset.Zero
        direction = direction.onConsumedScroll(consumed.y / density)
        if (!direction.isCompact) retreat = 0f
        else if (consumed.y < 0f) retreat = (retreat - consumed.y).coerceAtMost(fullHeight)
        return Offset.Zero
    }

    fun settle(atTop: Boolean, tabs: Boolean) {
        if (atTop) {
            retreat = 0f
            direction = NavigationScrollState()
        } else {
            // Rest at a whole row, including the optional type tabs.
            val stops = listOfNotNull(0f, 48f * density, (91f * density).takeIf { tabs }, fullHeight)
            retreat = stops.minBy { abs(it - retreat) }.coerceAtMost(fullHeight)
        }
    }

    @Composable
    fun placement(scrolling: Boolean): Modifier {
        val hidden by animateFloatAsState(retreat,
            animationSpec = if (scrolling && retreat > 0) snap() else tween(170),
            label = "Flight header offset")
        return Modifier.clipToBounds().layout { measurable, constraints ->
            val row = measurable.measure(constraints)
            fullHeight = row.height.toFloat()
            val offset = hidden.roundToInt().coerceIn(0, row.height)
            layout(row.width, row.height - offset) { row.placeRelative(0, -offset) }
        }
    }
}

@Composable
internal fun rememberFeedHeader(list: LazyListState, searching: Boolean, tabs: Boolean): FlightFeedHeader {
    val density = LocalDensity.current.density
    val header = remember(list, density, searching) { FlightFeedHeader(density, !searching) }
    LaunchedEffect(header) {
        snapshotFlow { list.isScrollInProgress to list.canScrollBackward }.collect { (scrolling, awayFromTop) ->
            if (!scrolling || !awayFromTop) header.settle(atTop = !awayFromTop, tabs = tabs)
        }
    }
    return header
}
