package com.nags.operations.ui.flights

import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.AddCircle
import androidx.compose.material.icons.filled.Circle
import androidx.compose.material.icons.filled.RemoveCircle
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.VerticalDivider
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.ui.components.CompactDeleteButton
import com.nags.operations.ui.theme.AccentRed
import java.time.LocalDateTime
import java.time.ZoneId
import java.util.Locale

@Composable
private fun workAddGreen() = if (MaterialTheme.colorScheme.surface.luminance() < 0.5f) Color(0xFF5ACD99) else Color(0xFF16965E)

/** Published entries expose removal only when their existing capability permits it. */
@Composable
internal fun FlightWorkOptionalRemoval(show: Boolean, id: String, removeDescription: String,
    onRemove: () -> Unit, compactDelete: Boolean, enabled: Boolean, content: @Composable ColumnScope.() -> Unit) {
    if (show) FlightWorkRemovableEntry(id, removeDescription, onRemove, compactDelete, enabled, content)
    else Column(Modifier.fillMaxWidth().padding(start = 14.dp), content = content)
}

@Composable
internal fun FlightWorkEntryGroup(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    Box(modifier.fillMaxWidth()) { FlightFormFieldGroup(content) }
}

@Composable
internal fun FlightWorkNestedEntry(content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().padding(start = 9.dp, end = 9.dp, bottom = 8.dp)
        .clip(RoundedCornerShape(12.dp)).background(MaterialTheme.colorScheme.surface), content = content)
}

/** Selection row for a named service or employee. The identity stays legible in read-only mode. */
@Composable
internal fun FlightWorkSelection(description: String, enabled: Boolean, errorMessage: String?,
    onClick: () -> Unit, content: @Composable RowScope.() -> Unit) {
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    FlightFormValidation(errorMessage, registerError = enabled) {
        FlightFormFieldSurface(onClick = { focus.clearFocus(); keyboard?.hide(); onClick() }, enabled = enabled,
            modifier = Modifier.fillMaxWidth().heightIn(min = 46.dp).flightFormValidationFocus(enabled)
                .semantics { contentDescription = description }) {
            Row(Modifier.fillMaxWidth().padding(end = 14.dp, top = 7.dp, bottom = 7.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                content()
                if (enabled) Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(18.dp),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

@Composable
internal fun FlightWorkAddRow(label: String, enabled: Boolean = true, onClick: () -> Unit) {
    Surface(onClick = onClick, enabled = enabled, color = Color.Transparent,
        modifier = Modifier.fillMaxWidth().heightIn(min = 46.dp).alpha(if (enabled) 1f else 0.53f)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp), horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Filled.AddCircle, null, Modifier.size(22.dp), tint = workAddGreen())
            Text(label, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium, fontSize = 14.sp,
                fontWeight = FontWeight.Medium, color = detailGreen,
                maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** Recorded actuals retain the Add row's circular visual and leading alignment. */
@Composable
internal fun FlightActualTimeIcon(icon: ImageVector) {
    Box(Modifier.size(48.dp), contentAlignment = Alignment.Center) {
        Icon(Icons.Filled.Circle, null, Modifier.size(20.dp), tint = workAddGreen())
        Icon(icon, null, Modifier.size(12.dp), tint = Color.White)
    }
}

/** The minus reveals Delete first, keeping temporary removal deliberate and reversible. */
@Composable
internal fun FlightWorkRemovableEntry(
    id: String,
    removeDescription: String,
    onRemove: () -> Unit,
    compactDelete: Boolean = false,
    enabled: Boolean = true,
    content: @Composable ColumnScope.() -> Unit,
) {
    var removeOpen by rememberSaveable(id) { mutableStateOf(false) }
    val shift by animateDpAsState(if (removeOpen) (-80).dp else 0.dp, animationSpec = tween(180), label = "workDeleteReveal")
    Row(Modifier.fillMaxWidth().animateContentSize(), verticalAlignment = Alignment.Top) {
        IconButton(onClick = { removeOpen = !removeOpen }, enabled = enabled, modifier = Modifier.size(48.dp)) {
            Icon(Icons.Filled.RemoveCircle, removeDescription, Modifier.size(22.dp),
                tint = if (!enabled) MaterialTheme.colorScheme.onSurface.copy(alpha = 0.3f)
                    else if (MaterialTheme.colorScheme.surface.luminance() < 0.5f) Color(0xFFFB767B) else Color(0xFFE54547))
        }
        Box(Modifier.weight(1f).clipToBounds()) {
            Column(Modifier.fillMaxWidth().offset { IntOffset(shift.roundToPx(), 0) }, content = content)
            if (removeOpen) Box(Modifier.align(Alignment.TopEnd).width(80.dp).heightIn(min = 48.dp), contentAlignment = Alignment.TopEnd) {
                if (compactDelete) CompactDeleteButton(stringResource(R.string.work_delete), onRemove,
                    modifier = Modifier.align(Alignment.Center).width(64.dp), enabled = enabled)
                else Button(onClick = onRemove, enabled = enabled,
                    modifier = Modifier.width(80.dp).heightIn(min = 48.dp),
                    shape = RoundedCornerShape(12.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = AccentRed, contentColor = Color.White),
                    contentPadding = androidx.compose.foundation.layout.PaddingValues(
                        horizontal = 10.dp, vertical = 8.dp)) {
                    Text(stringResource(R.string.work_delete),
                        style = MaterialTheme.typography.bodyMedium,
                        fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

internal enum class FlightPeriodOwner { Work, Employee, Resource }

@Composable
internal fun FlightWorkPeriodFields(
    period: FlightWorkPeriod,
    referenceYear: Int,
    zone: ZoneId,
    context: String,
    startEnabled: Boolean = true,
    endEnabled: Boolean = true,
    startError: String? = null,
    endError: String? = null,
    owner: FlightPeriodOwner = FlightPeriodOwner.Resource,
    timeBounds: FlightWorkTimeBounds? = null,
    startRequired: Boolean = true,
    endRequired: Boolean = false,
    onChange: (FlightWorkPeriod) -> Unit,
) {
    var picker by rememberSaveable { mutableStateOf<String?>(null) }
    val startLabel = stringResource(R.string.work_start)
    val endLabel = stringResource(R.string.work_end)
    val required = stringResource(R.string.flight_form_required_field)
    val startTitle = stringResource(R.string.work_form_start_time, context)
    val endTitle = stringResource(R.string.work_form_end_time, context)
    FlightFormDateTimeField(period.start, startLabel, if (startRequired) "$startTitle · $required" else startTitle,
        enabled = startEnabled, errorMessage = startError,
        onClick = { picker = "start" })
    FlightFormDivider()
    val endBeforeStart = runCatching {
        period.end.isNotBlank() && LocalDateTime.parse(period.end).isBefore(LocalDateTime.parse(period.start))
    }.getOrDefault(false)
    FlightFormValidation(endError ?: if (endBeforeStart) stringResource(R.string.work_end_before_start) else null) {
        FlightFormDateTimeField(period.end, endLabel, if (endRequired) "$endTitle · $required" else endTitle,
            enabled = endEnabled,
            onClick = { picker = "end" })
    }
    if (picker != null && (if (picker == "end") endEnabled else startEnabled)) {
        val editingEnd = picker == "end"
        // Keep the bounded instant and its UTC offset local until the user confirms a time.
        val seeded = remember(picker, period, zone, timeBounds, owner) {
            if (timeBounds == null) return@remember period
            val started = when (owner) {
                FlightPeriodOwner.Work -> seedWorkStart(period, zone, timeBounds)
                FlightPeriodOwner.Employee -> if (editingEnd) period else seedWorkStart(period, zone, timeBounds)
                FlightPeriodOwner.Resource -> if (editingEnd) period else seedBlankWorkStart(period, zone, timeBounds)
            }
            if (editingEnd) seedBlankWorkEnd(started, zone, timeBounds, preferNow = owner == FlightPeriodOwner.Work)
            else started
        }
        val value = remember(seeded, editingEnd, zone, owner) {
            val now = LocalDateTime.now(zone).withSecond(0).withNano(0)
            val from = runCatching { LocalDateTime.parse(seeded.start) }.getOrNull() ?: now
            if (!editingEnd) from else runCatching { LocalDateTime.parse(seeded.end) }
                .getOrElse { if (owner == FlightPeriodOwner.Work) maxOf(from, now) else from }
        }
        FlightFormDateTimeSheet(value, referenceYear, zone,
            onValueChange = { onChange(if (editingEnd) seeded.copy(end = it.toString()) else seeded.copy(start = it.toString())) },
            onDismiss = { picker = null }, title = if (editingEnd) endTitle else startTitle,
            onClear = if (editingEnd && period.end.isNotBlank()) ({ onChange(period.copy(end = "", originalEndUtc = null)) }) else null)
    }
}

@Composable
internal fun FlightWorkNotes(
    remarks: String,
    onRemarksChange: (String) -> Unit,
    description: String,
    nested: Boolean = true,
    enabled: Boolean = true,
    errorMessage: String? = null,
    required: Boolean = false,
) {
    FlightFormDivider()
    FlightFormValidation(errorMessage) {
        FlightNoteBox(remarks, onRemarksChange, description, enabled, required,
            modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 11.dp),
            nested = nested, limited = true)
    }
}

@Composable
internal fun FlightWorkReferenceFields(reference: String, tlb: String, enabled: Boolean, errors: Map<String, Int>,
    onReferenceChange: (String) -> Unit, onTlbChange: (String) -> Unit) {
    Row(Modifier.fillMaxWidth()) {
        WorkReferenceField(stringResource(R.string.work_customer_reference), reference, onReferenceChange,
            enabled, errors["customerReferenceNumber"], Modifier.weight(0.6f))
        VerticalDivider(Modifier.padding(top = 12.dp).height(48.dp))
        WorkReferenceField(stringResource(R.string.work_tlb), tlb, onTlbChange,
            enabled, errors["tlb"], Modifier.weight(0.4f))
    }
}

@Composable
private fun WorkReferenceField(label: String, value: String, onChange: (String) -> Unit,
    enabled: Boolean, error: Int?, modifier: Modifier) {
    FlightFormValidation(error?.let { stringResource(it) }, modifier, registerError = enabled) {
        Column(Modifier.alpha(if (enabled) 1f else 0.45f).padding(start = 14.dp, end = 14.dp, top = 8.dp)) {
            Text(label, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            FlightFormTextInput(value.uppercase(Locale.ROOT), { onChange(it.uppercase(Locale.ROOT)) },
                stringResource(R.string.arrival_optional), label, enabled = enabled)
        }
    }
}
