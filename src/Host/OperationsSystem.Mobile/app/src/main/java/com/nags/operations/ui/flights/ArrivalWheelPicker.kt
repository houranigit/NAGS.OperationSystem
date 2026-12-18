package com.nags.operations.ui.flights

import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.snapping.SnapPosition
import androidx.compose.foundation.gestures.snapping.rememberSnapFlingBehavior
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredHeight
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalLocale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextMotion
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import java.text.NumberFormat
import java.time.LocalDateTime
import java.time.Month
import java.time.YearMonth
import java.time.format.TextStyle
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sin
import androidx.compose.ui.text.TextStyle as ComposeTextStyle

private val wheelWidths = floatArrayOf(0.24f, 0.21f, 0.17f, 0.19f, 0.19f)

/** Localized date and 24-hour time on a single shared selection band. */
@Composable
internal fun ArrivalWheelPicker(
    value: LocalDateTime,
    referenceYear: Int,
    onValueChange: (LocalDateTime) -> Unit,
) {
    val locale = LocalLocale.current.platformLocale
    val density = LocalDensity.current
    val numbers = remember(locale) { NumberFormat.getIntegerInstance(locale).apply { isGroupingUsed = false } }
    val timeNumbers = remember(locale) { NumberFormat.getIntegerInstance(locale).apply {
        isGroupingUsed = false
        minimumIntegerDigits = 2
    } }
    val years = remember(referenceYear, locale) { (referenceYear - 1..referenceYear + 1).map(numbers::format) }
    val months = remember(locale) { Month.values().map { it.getDisplayName(TextStyle.SHORT, locale) } }
    val days = remember(value.toLocalDate().lengthOfMonth(), locale) {
        (1..value.toLocalDate().lengthOfMonth()).map(numbers::format)
    }
    val hours = remember(locale) { (0..23).map(timeNumbers::format) }
    val minutes = remember(locale) { (0..59).map(timeNumbers::format) }
    val textStyle = MaterialTheme.typography.bodyLarge.copy(fontSize = 19.sp, lineHeight = 26.sp,
        letterSpacing = (-0.38).sp, fontWeight = FontWeight.Medium, fontFeatureSettings = "tnum",
        textMotion = TextMotion.Animated)
    val rowHeight = maxOf(36.dp, with(density) { 26.sp.toDp() } + 4.dp)
    val minimumWheelWidth = listOf(years, months, days, hours, minutes).mapIndexed { i, values ->
        arrivalWheelMinimumWidth(values, textStyle) / wheelWidths[i]
    }.max()
    // Keep the same date and time ordering in RTL while localizing numbers and month names.
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            // Only scroll horizontally if localized text or accessibility sizing requires more space.
            val wheelWidth = maxOf(maxWidth, minimumWheelWidth)
            Box(Modifier.horizontalScroll(rememberScrollState()).width(wheelWidth), contentAlignment = Alignment.Center) {
                Box(Modifier.fillMaxWidth().height(rowHeight)
                    .background(MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.58f), RoundedCornerShape(10.dp)))
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    ArrivalNumberWheel(stringResource(R.string.arrival_year), years,
                        (value.year - referenceYear + 1).coerceIn(years.indices), rowHeight, textStyle,
                        onSelect = { onValueChange(arrivalDateInMonth(value, referenceYear - 1 + it, value.monthValue)) },
                        modifier = Modifier.weight(wheelWidths[0]))
                    ArrivalNumberWheel(stringResource(R.string.arrival_month), months, value.monthValue - 1,
                        rowHeight, textStyle,
                        onSelect = { onValueChange(arrivalDateInMonth(value, value.year, it + 1)) },
                        modifier = Modifier.weight(wheelWidths[1]))
                    ArrivalNumberWheel(stringResource(R.string.arrival_day), days, value.dayOfMonth - 1,
                        rowHeight, textStyle, onSelect = { onValueChange(value.withDayOfMonth(it + 1)) },
                        modifier = Modifier.weight(wheelWidths[2]))
                    ArrivalNumberWheel(stringResource(R.string.arrival_hour), hours, value.hour,
                        rowHeight, textStyle, onSelect = { onValueChange(value.withHour(it)) },
                        modifier = Modifier.weight(wheelWidths[3]))
                    ArrivalNumberWheel(stringResource(R.string.arrival_minute), minutes, value.minute,
                        rowHeight, textStyle, onSelect = { onValueChange(value.withMinute(it)) },
                        modifier = Modifier.weight(wheelWidths[4]))
                }
                Box(Modifier.align(Alignment.CenterEnd).fillMaxWidth(wheelWidths[3] + wheelWidths[4]),
                    contentAlignment = Alignment.Center) {
                    Text(":", Modifier.clearAndSetSemantics {}, style = textStyle, fontWeight = FontWeight.SemiBold,
                        fontSize = 18.sp, color = MaterialTheme.colorScheme.onSurface)
                }
            }
        }
    }
}

@Composable
private fun arrivalWheelMinimumWidth(values: List<String>, textStyle: ComposeTextStyle): Dp {
    val measurer = rememberTextMeasurer()
    val density = LocalDensity.current
    val textWidth = remember(values, textStyle, measurer) {
        values.maxOf { measurer.measure(it, style = textStyle).size.width }
    }
    return maxOf(48.dp, with(density) { textWidth.toDp() } + 8.dp)
}

@Composable
private fun ArrivalNumberWheel(
    label: String,
    values: List<String>,
    selectedIndex: Int,
    rowHeight: Dp,
    textStyle: ComposeTextStyle,
    onSelect: (Int) -> Unit,
    modifier: Modifier,
) {
    val motionDurationScale = rememberCoroutineScope().coroutineContext[MotionDurationScale]
    val rowPixels = with(LocalDensity.current) { rowHeight.toPx() }
    val currentOnSelect by rememberUpdatedState(onSelect)
    val currentSelectedIndex by rememberUpdatedState(selectedIndex)
    val listState = rememberLazyListState(initialFirstVisibleItemIndex = selectedIndex)
    val centeredIndex by remember(listState, values.size) {
        derivedStateOf {
            val layout = listState.layoutInfo
            val center = (layout.viewportStartOffset + layout.viewportEndOffset) / 2
            (layout.visibleItemsInfo.minByOrNull { abs(it.offset + it.size / 2 - center) }?.index
                ?: listState.firstVisibleItemIndex).coerceIn(values.indices)
        }
    }
    var aligningExternalValue by remember { mutableStateOf(false) }
    LaunchedEffect(selectedIndex, values.size) {
        if (!listState.isScrollInProgress && centeredIndex != selectedIndex) {
            aligningExternalValue = true
            try {
                listState.scrollToItem(selectedIndex)
            } finally {
                aligningExternalValue = false
            }
        }
    }
    LaunchedEffect(listState, values.size) {
        var trackingUserMotion = false
        snapshotFlow { Triple(listState.isScrollInProgress, centeredIndex, aligningExternalValue) }
            .collect { (scrolling, index, aligning) ->
                if (aligning) {
                    trackingUserMotion = false
                } else {
                    if (scrolling) trackingUserMotion = true
                    // Feed the form while dragging and flinging, without fighting its external updates.
                    if (trackingUserMotion && index != currentSelectedIndex) currentOnSelect(index)
                    if (!scrolling) trackingUserMotion = false
                }
            }
    }
    val keepWheelGesture = remember {
        object : NestedScrollConnection {
            // A wheel at its limit should stop there rather than pull the surrounding modal down.
            override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset =
                Offset(0f, available.y)

            override suspend fun onPostFling(consumed: Velocity, available: Velocity): Velocity =
                Velocity(0f, available.y)
        }
    }
    LazyColumn(state = listState,
        modifier = modifier.widthIn(min = 48.dp).height(rowHeight * 5).nestedScroll(keepWheelGesture)
            .semantics {
                contentDescription = label
                stateDescription = values[centeredIndex]
                progressBarRangeInfo = ProgressBarRangeInfo(centeredIndex.toFloat(), 0f..values.lastIndex.toFloat(),
                    steps = (values.size - 2).coerceAtLeast(0))
                setProgress { requested ->
                    val index = requested.roundToInt().coerceIn(values.indices)
                    if (index != currentSelectedIndex) currentOnSelect(index)
                    true
                }
            }
            // Keep one extra row on each side for the curved, fading edges of the wheel.
            .clipToBounds().requiredHeight(rowHeight * 7),
        contentPadding = PaddingValues(vertical = rowHeight * 3),
        flingBehavior = rememberSnapFlingBehavior(listState, SnapPosition.Center),
        horizontalAlignment = Alignment.CenterHorizontally) {
        itemsIndexed(values) { index, text ->
            Box(Modifier.fillMaxWidth().height(rowHeight).clearAndSetSemantics {}
                .graphicsLayer {
                    // Read scroll position in the layer: transforms follow the finger each frame
                    // without recomposing or laying out the text for every fractional movement.
                    val layout = listState.layoutInfo
                    val item = layout.visibleItemsInfo.firstOrNull { it.index == index }
                    val center = (layout.viewportStartOffset + layout.viewportEndOffset) / 2f
                    val distance = if (item == null) (index - centeredIndex).toFloat()
                        else (item.offset + item.size / 2f - center) / rowPixels
                    val radiansPerRow = 0.41f
                    val angle = distance * radiansPerRow
                    val depth = cos(angle).coerceIn(0f, 1f)
                    alpha = depth * depth * depth
                    compositingStrategy = CompositingStrategy.ModulateAlpha
                    if (motionDurationScale?.scaleFactor == 0f) {
                        // Remove animations keeps direct scrolling and readable emphasis, without 3D.
                        translationY = 0f
                        scaleX = 1f
                        scaleY = 1f
                    } else {
                        translationY = sin(angle) * (rowPixels / radiansPerRow) - distance * rowPixels
                        scaleX = 0.88f + 0.12f * depth
                        scaleY = depth
                    }
                }, contentAlignment = Alignment.Center) {
                Text(text, Modifier.padding(horizontal = 4.dp), style = textStyle,
                    maxLines = 1, softWrap = false, overflow = TextOverflow.Clip,
                    color = MaterialTheme.colorScheme.onSurface)
            }
        }
    }
}

/** Retain time and the chosen day when possible; clamp to the target month's final day. */
internal fun arrivalDateInMonth(value: LocalDateTime, year: Int, month: Int): LocalDateTime {
    val target = YearMonth.of(year, month)
    return target.atDay(value.dayOfMonth.coerceAtMost(target.lengthOfMonth())).atTime(value.toLocalTime())
}
