package com.nags.operations.ui.flights

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Assignment
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightTaskResourceRecord
import com.nags.operations.data.PendingFlightResources
import com.nags.operations.data.db.entities.FlightServicePendingEntity
import com.nags.operations.data.db.entities.FlightTaskPendingEntity
import com.nags.operations.ui.components.*
import com.nags.operations.ui.util.formatFlightDateRangeForDisplay
import com.nags.operations.ui.util.formatIsoTimeForDisplay
import com.nags.operations.ui.util.parseInUserZone
import com.nags.operations.ui.util.parseOffsetDateTime
import com.nags.operations.ui.util.stationTimeZone
import java.time.Instant
import java.time.ZoneId

internal enum class FlightSheetWorkKind { Service, MajorTask, MinorTask, Task }
internal enum class FlightSheetWorkSync { Pending, NeedsReview }

internal data class FlightSheetWorkItem(
    val key: String,
    val kind: FlightSheetWorkKind,
    val name: String,
    val startUtc: String,
    val endUtc: String?,
    val performerCount: Int,
    val sync: FlightSheetWorkSync? = null,
    val ataCode: String = "",
    val ataTitle: String = "",
    val performers: List<WorkPerformer> = emptyList(),
)

internal data class WorkPerformer(val id: String, val name: String, val start: String?, val end: String?)

private fun FlightEmployeeDraft.performer() = WorkPerformer(employeeId, employeeName,
    period.originalStartUtc, period.originalEndUtc)

/** Uses the same published/desired records as the form, without adding any local or planned drafts. */
internal fun flightSheetWorkItems(
    flight: FlightDetail,
    pendingServices: List<FlightServicePendingEntity>,
    pendingTasks: List<FlightTaskPendingEntity>,
    catalogs: FlightOperationsCatalogs,
): List<FlightSheetWorkItem> {
    val zone = stationTimeZone(flight.stationTimeZoneId)
    val services = pendingServices.filter { it.flightId == flight.id }
    val tasks = pendingTasks.filter { it.flightId == flight.id }
    fun sync(status: String?) = status?.let {
        if (it == "pending") FlightSheetWorkSync.Pending else FlightSheetWorkSync.NeedsReview
    }
    val serviceItems = initialServiceEditorDraft(flight, catalogs, services, null, zone).services
        .filter { it.period.start.isNotBlank() }.map { item ->
            FlightSheetWorkItem("service:${item.id}", FlightSheetWorkKind.Service,
                item.serviceName.ifBlank { flight.plannedServices.firstOrNull { it.serviceId.equals(item.serviceId, true) }?.name.orEmpty() },
                item.period.originalStartUtc.orEmpty(), item.period.originalEndUtc,
                item.employees.map { it.employeeId.lowercase() }.distinct().size,
                sync(services.firstOrNull { it.serviceRecordId == item.id }?.status),
                performers = item.employees.map { it.performer() })
        }
    val taskItems = initialTaskEditorDraft(flight, catalogs, tasks, null, zone)
        .filter { it.period.start.isNotBlank() }.map { item ->
            FlightSheetWorkItem("task:${item.id}", when (item.taskType) {
                "Major" -> FlightSheetWorkKind.MajorTask
                "Minor" -> FlightSheetWorkKind.MinorTask
                else -> FlightSheetWorkKind.Task
            }, "", item.period.originalStartUtc.orEmpty(), item.period.originalEndUtc,
                item.employees.map { it.employeeId.lowercase() }.distinct().size,
                sync(tasks.firstOrNull { it.taskRecordId == item.id }?.status), item.ataChapterCode, item.ataChapterTitle,
                item.employees.map { it.performer() })
        }
    return (serviceItems + taskItems).sortedWith(compareBy<FlightSheetWorkItem> {
        runCatching { parseOffsetDateTime(it.startUtc).toInstant() }.getOrDefault(Instant.MAX)
    }.thenBy { it.key })
}

@Composable
internal fun FlightSheetWork(
    flightId: String,
    items: List<FlightSheetWorkItem>,
    zone: ZoneId,
    modifier: Modifier = Modifier,
    title: String = stringResource(R.string.sheet_work_title),
    summaryHeader: @Composable (() -> Unit)? = null,
) {
    val (active, closed) = items.partition { it.endUtc.isNullOrBlank() }
    val services = items.filter { it.kind == FlightSheetWorkKind.Service }
    val serviceDone = services.count { !it.endUtc.isNullOrBlank() }
    val label = listOfNotNull(
        if (active.isNotEmpty()) stringResource(R.string.flight_card_work_active, active.size) else null,
        if (closed.isNotEmpty()) stringResource(R.string.detail_closed, closed.size) else null,
    ).joinToString(" · ").ifEmpty { stringResource(R.string.flight_card_no_work) }
    Column(modifier.fillMaxWidth()) {
        SheetSection(flightId, title, label, items.isNotEmpty(), summaryHeader, meters = {
            FlightWorkMeters(serviceDone, services.size, closed.size - serviceDone, items.size - services.size)
        }) {
            (active + closed).forEachIndexed { index, item ->
                key(item.key) {
                    if (index > 0) EntryDivider()
                    WorkSummaryRow(item, zone)
                }
            }
        }
    }
}

@Composable
private fun SheetSection(id: String, title: String, summary: String, expandable: Boolean,
    summaryHeader: @Composable (() -> Unit)? = null,
    meters: @Composable () -> Unit, entries: @Composable () -> Unit) {
    var expanded by rememberSaveable(id, expandable) { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().revealFlightSection(expanded)) {
        Column(Modifier.fillMaxWidth().then(if (expandable) Modifier.clickable(role = Role.Button) { expanded = !expanded } else Modifier)
            .padding(bottom = 10.dp)) {
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                SheetHeading(title, Modifier.weight(1f))
                Text(summary, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
                if (expandable) DetailChevron(expanded)
            }
            if (expandable) meters()
        }
        summaryHeader?.invoke()
        if (expandable && expanded) entries()
    }
    HorizontalDivider()
}

@Composable
private fun EntryDivider() {
    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = .65f))
}

@Composable
internal fun SheetHeading(label: String, modifier: Modifier = Modifier) {
    Text(label, modifier.semantics { heading() }, fontSize = 16.sp, lineHeight = 21.sp,
        fontWeight = FontWeight.Bold, letterSpacing = (-.28).sp)
}

@Composable
private fun workType(kind: FlightSheetWorkKind) = stringResource(when (kind) {
    FlightSheetWorkKind.Service -> R.string.sheet_work_service
    FlightSheetWorkKind.MajorTask -> R.string.sheet_work_major_task
    FlightSheetWorkKind.MinorTask -> R.string.sheet_work_minor_task
    FlightSheetWorkKind.Task -> R.string.work_task
})

@Composable
internal fun workName(item: FlightSheetWorkItem): String = if (item.kind == FlightSheetWorkKind.Service)
    customerDisplayName(item.name).ifBlank { workType(item.kind) }
else listOf(item.ataCode, customerDisplayName(item.ataTitle)).filter { it.isNotBlank() }.joinToString(" · ")
    .ifBlank { stringResource(R.string.work_task) }

private fun spansDates(start: String?, end: String?, zone: ZoneId): Boolean =
    start != null && end != null && runCatching {
        parseInUserZone(start, zone).toLocalDate() != parseInUserZone(end, zone).toLocalDate()
    }.getOrDefault(false)

private fun stationStamp(iso: String?, zone: ZoneId, dated: Boolean): String {
    if (iso.isNullOrBlank()) return "—"
    val day = shortStationDay(iso, zone).takeIf { dated }
    return listOfNotNull(day, formatIsoTimeForDisplay(iso, zone)).joinToString(" · ")
}

@Composable
private fun WorkSummaryRow(item: FlightSheetWorkItem, zone: ZoneId) {
    val people = item.performers.distinctBy { it.id.lowercase() }
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    var expanded by rememberSaveable(item.key) { mutableStateOf(false) }
    val overnight = spansDates(item.startUtc, item.endUtc, zone)
    val end = item.endUtc?.let { formatIsoTimeForDisplay(it, zone) } ?: stringResource(R.string.sheet_work_ongoing)
    Column(Modifier.fillMaxWidth().revealFlightSection(expanded)) {
        Row(Modifier.fillMaxWidth().then(if (people.isEmpty()) Modifier else Modifier.clickable(role = Role.Button) {
            expanded = !expanded
        }).padding(vertical = 10.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(9.dp)) {
            Icon(if (item.kind == FlightSheetWorkKind.Service) Icons.Outlined.Build else Icons.AutoMirrored.Outlined.Assignment,
                null, Modifier.size(16.dp), tint = muted)
            Column(Modifier.weight(1f)) {
                Text(workName(item), fontSize = 14.sp, lineHeight = 19.sp, fontWeight = FontWeight.SemiBold)
                Text(workType(item.kind) + " · " + formatIsoTimeForDisplay(item.startUtc, zone) + " → " + end,
                    style = MaterialTheme.typography.bodySmall, color = muted)
                if (overnight) Text(formatFlightDateRangeForDisplay(item.startUtc, item.endUtc, zone),
                    style = MaterialTheme.typography.bodySmall, color = muted)
                item.sync?.let { SheetSyncLabel(it) }
            }
            if (people.isNotEmpty()) {
                InitialsAvatarStack(people.map { it.name }, maxVisible = 3, flightPalette = true, avatarSize = 25.dp)
                DetailChevron(expanded)
            }
        }
        if (expanded) Column(Modifier.fillMaxWidth().padding(bottom = 10.dp)
            .background(FlightFormGround, RoundedCornerShape(12.dp)).padding(horizontal = 10.dp, vertical = 4.dp)) {
            item.performers.forEach { worker ->
                val differentDays = spansDates(worker.start, worker.end, zone)
                val date = overnight || differentDays || spansDates(item.startUtc, worker.start, zone)
                Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                    InitialsAvatarStack(listOf(worker.name), flightPalette = true, avatarSize = 29.dp, colorOffset = people.indexOfFirst { it.id.equals(worker.id, true) })
                    Column(Modifier.weight(1f)) {
                        Text(worker.name, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, lineHeight = 18.sp)
                        Text(stationStamp(worker.start, zone, date) + " → " + stationStamp(worker.end, zone, differentDays),
                            style = MaterialTheme.typography.bodySmall, color = muted)
                    }
                    PeriodBadge(worker.end == null)
                }
            }
        }
    }
}

@Composable
internal fun PeriodBadge(active: Boolean) {
    val tint = if (active) flightStatusColors(FlightCardReportStatus.OnGround).foreground else detailGreen
    Row(Modifier.background(tint.copy(alpha = .10f), RoundedCornerShape(18.dp)).padding(horizontal = 8.dp, vertical = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(3.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(if (active) Icons.Outlined.Schedule else Icons.Outlined.Check, null, Modifier.size(12.dp), tint = tint)
        Text(stringResource(if (active) R.string.detail_active else R.string.detail_done), color = tint,
            fontWeight = FontWeight.SemiBold, fontSize = 11.sp, lineHeight = 15.sp)
    }
}

@Composable
internal fun SheetSyncLabel(status: FlightSheetWorkSync) {
    val review = status == FlightSheetWorkSync.NeedsReview
    val tint = flightStatusColors(if (review) FlightCardReportStatus.Canceled else FlightCardReportStatus.DueSoon).foreground
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        Icon(if (review) Icons.Outlined.WarningAmber else Icons.Outlined.Sync, null, Modifier.size(13.dp), tint = tint)
        Text(stringResource(if (review) R.string.flight_card_needs_review else R.string.flight_card_pending_sync),
            style = MaterialTheme.typography.bodySmall, color = tint)
    }
}

@Composable
internal fun FlightSheetResources(flight: FlightDetail, zone: ZoneId, pending: PendingFlightResources?) {
    val groups = listOf(Triple(R.string.detail_tools, flight.tools, FlightWorkResourceKind.Tool),
        Triple(R.string.detail_materials, flight.materials, FlightWorkResourceKind.Material),
        Triple(R.string.detail_support, flight.generalSupports, FlightWorkResourceKind.GeneralSupport))
    val sync = when (pending?.status) {
        null -> null
        "pending", "waiting-creation" -> FlightSheetWorkSync.Pending
        else -> FlightSheetWorkSync.NeedsReview
    }
    val entries = groups.flatMap { (label, resources, kind) ->
        val changed = pending?.change?.changedResourceIds(kind).orEmpty()
        resources.map { Triple(label, it, if (it.id in changed) sync else null) }
    }
    val (active, rest) = entries.partition {
        it.second.calculationType == 1 && !it.second.startUtc.isNullOrBlank() && it.second.endUtc.isNullOrBlank()
    }
    val count = when {
        active.isNotEmpty() -> stringResource(R.string.detail_resources_active, active.size, entries.size)
        entries.isEmpty() -> stringResource(R.string.detail_no_resources)
        entries.size == 1 -> stringResource(R.string.detail_one_item)
        else -> stringResource(R.string.detail_items, entries.size)
    }
    SheetSection(flight.id, stringResource(R.string.detail_resources), count, entries.isNotEmpty(), meters = {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            groups.forEach { (label, resources) ->
                Row(Modifier.weight(1f).background(FlightFormGround, RoundedCornerShape(10.dp)).padding(9.dp),
                    horizontalArrangement = Arrangement.spacedBy(3.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(label), Modifier.weight(1f), style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Text(resources.size.toString(), fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }) {
        (active + rest).forEachIndexed { index, (label, entry, status) ->
            if (index > 0) EntryDivider()
            ResourceLine(entry, label, zone, flight.scheduledArrivalUtc, status)
        }
    }
}

@Composable
private fun ResourceLine(resource: FlightTaskResourceRecord, group: Int, zone: ZoneId, scheduled: String?, sync: FlightSheetWorkSync?) {
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    val start = resource.startUtc
    val end = resource.endUtc
    val dated = scheduled == null || spansDates(start, scheduled, zone) || spansDates(start, end, zone)
    val timed = resource.calculationType == 1 && !start.isNullOrBlank()
    val time = if (start.isNullOrBlank()) "" else " · " + stationStamp(start, zone, dated) +
        if (end.isNullOrBlank()) "" else " → " + stationStamp(end, zone, dated) +
            (if (timed) elapsedLabel(start, end)?.let { " · $it" }.orEmpty() else "")
    Row(Modifier.fillMaxWidth().padding(vertical = 10.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(9.dp)) {
        Icon(when (group) {
            R.string.detail_tools -> Icons.Outlined.Handyman
            R.string.detail_materials -> Icons.Outlined.Inventory2
            else -> Icons.Outlined.Layers
        }, null, Modifier.size(16.dp), tint = muted)
        Column(Modifier.weight(1f)) {
            Text(resource.name, fontSize = 14.sp, lineHeight = 19.sp, fontWeight = FontWeight.SemiBold)
            Text(stringResource(group) + time, style = MaterialTheme.typography.bodySmall, color = muted)
            resource.notes?.takeIf { it.isNotBlank() }?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = muted) }
            sync?.let { SheetSyncLabel(it) }
        }
        if (timed) PeriodBadge(end.isNullOrBlank())
        else resource.quantity?.let {
            Text(stringResource(R.string.detail_quantity, it),
                Modifier.background(FlightFormGround, RoundedCornerShape(12.dp)).padding(horizontal = 9.dp, vertical = 5.dp),
                fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
        }
    }
}
