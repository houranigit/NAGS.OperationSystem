package com.nags.operations.ui.flights

import androidx.annotation.StringRes
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.CheckCircleOutline
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.scale
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.ui.components.flightStatusColors
import com.nags.operations.ui.theme.isDark

internal enum class FlightSequenceStatus(@StringRes val label: Int, val icon: ImageVector) {
    Draft(R.string.flight_progress_draft, Icons.Outlined.Edit),
    Syncing(R.string.sequence_syncing, Icons.Outlined.Sync),
    Recorded(R.string.sequence_recorded, Icons.Outlined.CheckCircleOutline),
    Open(R.string.sequence_open, Icons.Outlined.Schedule),
    Closed(R.string.sequence_closed, Icons.Outlined.CheckCircleOutline),
}

@Composable
internal fun FlightSequenceTitle(title: String, status: FlightSequenceStatus? = null, returnTitle: Boolean = false) {
    if (returnTitle) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(title, Modifier.weight(1f).semantics { heading() }, color = MaterialTheme.colorScheme.onSurface,
                fontSize = 14.sp, lineHeight = 19.sp, fontWeight = FontWeight.SemiBold)
            if (status != null) SequenceStatusLabel(status)
        }
    } else FlightFormSectionTitle(title) {
        if (status != null) SequenceStatusLabel(status)
    }
}

@Composable
internal fun SequenceStatusLabel(status: FlightSequenceStatus) {
    val dark = MaterialTheme.colorScheme.isDark
    val tint = when (status) {
        FlightSequenceStatus.Draft -> if (dark) Color(0xFFFFC777) else Color(0xFF9A5707)
        FlightSequenceStatus.Syncing -> flightStatusColors(FlightCardReportStatus.DueSoon).foreground
        FlightSequenceStatus.Open -> if (dark) Color(0xFF8CBBFF) else Color(0xFF235EBD)
        FlightSequenceStatus.Recorded, FlightSequenceStatus.Closed -> detailGreen
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        Icon(status.icon, null, Modifier.size(14.dp), tint = tint)
        Text(stringResource(status.label), color = tint, fontSize = 12.sp, lineHeight = 16.sp,
            letterSpacing = 0.sp, fontWeight = FontWeight.Medium)
    }
}

@Composable
internal fun FlightSequenceSave(label: String, enabled: Boolean, onClick: () -> Unit) {
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val reveal = remember { BringIntoViewRequester() }
    val density = LocalDensity.current
    // Wait for the actuals card to expand, then reveal the action and its next-step hints only if clipped.
    LaunchedEffect(reveal) {
        kotlinx.coroutines.delay(ActualExpansionMillis.toLong())
        reveal.bringIntoView(Rect(0f, 0f, 1f, with(density) { 198.dp.toPx() }))
    }
    val dark = MaterialTheme.colorScheme.isDark
    val interactions = remember { MutableInteractionSource() }
    val pressed by interactions.collectIsPressedAsState()
    val scale by animateFloatAsState(if (pressed) .984f else 1f, tween(150), label = "Flight sequence save")
    Button(onClick = { focus.clearFocus(); keyboard?.hide(); onClick() }, enabled = enabled,
        modifier = Modifier.fillMaxWidth().bringIntoViewRequester(reveal).scale(scale), interactionSource = interactions,
        shape = RoundedCornerShape(14.dp), contentPadding = PaddingValues(10.dp),
        colors = ButtonDefaults.buttonColors(
            containerColor = if (dark) Color(0xFF5ACD99) else Color(0xFF137F51),
            contentColor = if (dark) Color(0xFF0A3524) else Color.White,
            disabledContainerColor = FlightFormPillColor,
            disabledContentColor = MaterialTheme.colorScheme.onSurfaceVariant,
        )) {
        Row(Modifier.heightIn(min = 25.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            Icon(Icons.Outlined.Check, null, Modifier.size(17.dp))
            Text(label, fontSize = 14.sp, lineHeight = 19.sp, letterSpacing = (-0.1).sp,
                fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
        }
    }
}

@Composable
internal fun FlightSequenceLocks(steps: List<Pair<String, String>>) {
    if (steps.isEmpty()) return
    val colors = MaterialTheme.colorScheme
    val line = if (colors.isDark) Color(0xFF404650) else Color(0xFFDCDFE4)
    val hint = if (colors.isDark) Color(0xFFC0C6D1) else Color(0xFF586272)
    val narrow = LocalWindowInfo.current.containerSize.width <= with(LocalDensity.current) { 354.dp.roundToPx() }
    Box(Modifier.padding(top = if (steps.size > 1) 5.dp else 0.dp)) {
        FlightFormFieldGroup {
            Column(Modifier.padding(horizontal = if (narrow) 11.dp else 14.dp, vertical = 3.dp)) {
                steps.forEachIndexed { index, (title, description) ->
                    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}.drawBehind {
                        if (steps.size > 1) {
                            val x = 15.dp.toPx()
                            drawLine(line, Offset(x, if (index == 0) center.y else 0f),
                                Offset(x, if (index == steps.lastIndex) center.y else size.height), 1.dp.toPx())
                        }
                    }.padding(vertical = 10.dp), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(if (narrow) 8.dp else 11.dp)) {
                        Box(Modifier.size(30.dp).background(colors.surface, CircleShape), contentAlignment = Alignment.Center) {
                            Icon(Icons.Outlined.Lock, null, Modifier.size(15.dp), tint = colors.onSurfaceVariant)
                        }
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                            Text(title, fontSize = 13.5.sp, lineHeight = 19.sp,
                                fontWeight = FontWeight.Medium, color = colors.onSurface)
                            Text(description, fontSize = if (narrow) 12.sp else 12.5.sp, lineHeight = 17.sp, color = hint)
                        }
                    }
                }
            }
        }
    }
}
