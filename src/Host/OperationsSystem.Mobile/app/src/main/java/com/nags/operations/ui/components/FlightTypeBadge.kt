package com.nags.operations.ui.components

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R

internal fun flightTypeBadgeLabel(isPerLanding: Boolean, isAdHoc: Boolean): String = when {
    isAdHoc -> "AH"
    isPerLanding -> "PL"
    else -> "S"
}

@Composable
internal fun flightTypeBadgeTextStyle(): TextStyle = MaterialTheme.typography.labelSmall.copy(
    fontSize = 9.sp, lineHeight = 11.sp, letterSpacing = 0.sp,
    fontWeight = FontWeight.Black, textDirection = TextDirection.Ltr,
)

internal val FlightTypeBadgeOverlap = (-2).dp
internal val FlightApprovalLockWidth = 16.dp

@Composable
internal fun flightTypeBadgeDiameter(): Dp {
    val label = rememberTextMeasurer().measure("AH", flightTypeBadgeTextStyle(), maxLines = 1, softWrap = false)
    return with(LocalDensity.current) { maxOf(16.dp, maxOf(label.size.width, label.size.height).toDp() + 4.dp) }
}

/** Reserves the floating badge's bounds while anchoring it to the measured, possibly truncated number. */
@Composable
internal fun FlightNumberWithTypeBadge(number: String, isPerLanding: Boolean, isAdHoc: Boolean,
    style: TextStyle, modifier: Modifier = Modifier, showApprovalLock: Boolean = false,
    onNumberPositioned: ((Float, Int) -> Unit)? = null, isFlight: Boolean = true, floating: Boolean = false) {
    Layout(modifier = modifier, content = {
        Text(number, Modifier.onGloballyPositioned {
            onNumberPositioned?.invoke(it.positionInWindow().y, it.size.height)
        }, style = style, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis,
            autoSize = if (number.length > 8 && style.fontSize.value > 11) TextAutoSize.StepBased(11.sp, style.fontSize, 0.5.sp) else null)
        if (isFlight) FlightTypeBadge(isPerLanding, isAdHoc)
        if (showApprovalLock) Icon(Icons.Outlined.Lock, stringResource(R.string.flight_approval_locked),
            Modifier.size(12.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
    }) { measurables, constraints ->
        val badge = if (isFlight) measurables[1].measure(Constraints()) else null
        val lock = measurables.getOrNull(if (isFlight) 2 else 1)?.measure(Constraints())
        val overlap = if (floating) 1.dp.roundToPx() else FlightTypeBadgeOverlap.roundToPx()
        val badgeWidth = if (badge == null) 0 else badge.width - overlap
        val extraWidth = badgeWidth + if (lock != null) FlightApprovalLockWidth.roundToPx() else 0
        val numberPlaceable = measurables[0].measure(constraints.copy(minWidth = 0, minHeight = 0,
            maxWidth = (constraints.maxWidth - extraWidth).coerceAtLeast(0)))
        val topInset = if (floating) (badge?.height ?: 0) / 3 else 0
        val width = (numberPlaceable.width + extraWidth).coerceIn(constraints.minWidth, constraints.maxWidth)
        val height = maxOf(numberPlaceable.height + topInset, badge?.height ?: 0)
            .coerceIn(constraints.minHeight, constraints.maxHeight)
        layout(width, height) {
            numberPlaceable.place(0, topInset)
            badge?.place((numberPlaceable.width - overlap).coerceAtLeast(0), 0)
            lock?.place(numberPlaceable.width + extraWidth - lock.width,
                (topInset + (numberPlaceable.height - lock.height) / 2).coerceAtLeast(0))
        }
    }
}

/** Circular flight designation with its full name for accessibility. */
@Composable
internal fun FlightTypeBadge(isPerLanding: Boolean, isAdHoc: Boolean, modifier: Modifier = Modifier) {
    val description = stringResource(when {
        isAdHoc -> R.string.flights_tab_adhoc
        isPerLanding -> R.string.flights_per_landing
        else -> R.string.flights_scheduled
    })
    val dark = MaterialTheme.colorScheme.surface.luminance() < 0.5f
    val (background, foreground) = when {
        isAdHoc -> if (dark) Color(0xFF482A2B) to Color(0xFFFFB4AE)
            else Color(0xFFFDECEB) to Color(0xFFA12622)
        isPerLanding -> if (dark) Color(0xFF49361D) to Color(0xFFFFD18E)
            else Color(0xFFFFF1DE) to Color(0xFF9A4500)
        else -> if (dark) Color(0xFF21334B) to Color(0xFFA4CBFF)
            else Color(0xFFE8F2FF) to Color(0xFF155EAB)
    }
    Surface(modifier.size(flightTypeBadgeDiameter()).clearAndSetSemantics { contentDescription = description }, shape = CircleShape,
        color = background, contentColor = foreground) {
        Box(contentAlignment = Alignment.Center) {
            Text(flightTypeBadgeLabel(isPerLanding, isAdHoc), style = flightTypeBadgeTextStyle(), maxLines = 1, softWrap = false)
        }
    }
}
