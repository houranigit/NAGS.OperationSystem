package com.nags.operations.ui.components

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Assignment
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalLocale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightListItem
import com.nags.operations.data.visibleArrival
import com.nags.operations.data.visibleDeparture
import com.nags.operations.ui.flights.FlightCardReportStatus
import com.nags.operations.ui.flights.cardReportStatus
import com.nags.operations.ui.util.formatIsoTimeForDisplay
import com.nags.operations.ui.util.parseInUserZone
import com.nags.operations.ui.util.parseOffsetDateTime
import com.nags.operations.ui.util.stationTimeZone
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf

@Composable
fun FlightListCard(
    flight: FlightListItem,
    onClick: (() -> Unit)?,
    modifier: Modifier = Modifier,
    loadCustomerLogo: (String) -> Flow<ByteArray?> = { flowOf(null) },
    now: Instant = Instant.now(),
    reportStatus: FlightCardReportStatus = flight.cardReportStatus(now = now),
    pendingSyncLabel: String? = null,
    hasSyncError: Boolean = false,
    onReviewClick: (() -> Unit)? = null,
    onPendingClick: (() -> Unit)? = null,
    compact: Boolean = false,
    detail: FlightDetail? = null,
    arrivalAtUtc: String? = null,
    arrivalAircraft: String? = null,
    onFlightNumberPositioned: ((Float, Int) -> Unit)? = null,
    formActions: (@Composable () -> Unit)? = null,
) {
    val scale = if (compact) 0.9f else 1f
    val cached = detail?.takeIf { it.id == flight.id }
    val arrival = cached?.visibleArrival()
    val ata = arrivalAtUtc ?: arrival?.ata
    val cycle = cached?.returnToRamps?.maxByOrNull { it.sequence }?.takeIf { it.sequence == flight.latestReturnToRampSequence }
    val atd = if (flight.latestReturnToRampSequence != null) cycle?.departedAtUtc ?: flight.latestReturnToRampDepartureAtUtc
        else cached?.visibleDeparture()?.atd ?: flight.latestDepartureAtUtc
    val duration = if (reportStatus == FlightCardReportStatus.OnGround && flight.isFlight)
        flightGroundDuration(ata, now) else null
    val regular = flight.isFlight && !flight.isAdHocFlight && !flight.isMyAdHocFlight && !flight.isPerLanding
    val team = if (regular) cached?.assignedEmployees?.takeIf { formActions == null || it.isNotEmpty() } else null
    val work = if (formActions != null) null else remember(flight, cached, reportStatus) { flight.cardWork(cached, reportStatus) }
    val inline = !regular && (work == null || work.isEmpty)
    var showTeam by rememberSaveable(flight.id) { mutableStateOf(false) }
    val palette = MaterialTheme.colorScheme
    val color = palette.onSurfaceVariant
    val number = flight.flightNumber.orEmpty().ifBlank {
        flight.customerIataCode?.takeIf { it.isNotBlank() } ?: if (!flight.isFlight) stringResource(R.string.flight_non_flight) else "—"
    }
    val borderColor = if (reportStatus == FlightCardReportStatus.Conflict) palette.error.copy(alpha = .45f)
        else palette.outlineVariant.copy(alpha = .7f)
    Surface(modifier.fillMaxWidth(), shape = RoundedCornerShape(if (compact) 13.dp else 16.dp),
        color = palette.surface, border = BorderStroke(1.dp, borderColor), shadowElevation = 1.dp) {
        Column(Modifier.fillMaxWidth().then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
            .padding(horizontal = if (formActions != null) 14.dp else if (compact) 10.dp else 12.dp,
                vertical = if (formActions != null) 13.dp else if (compact) 10.dp else 12.dp),
            verticalArrangement = Arrangement.spacedBy(if (formActions != null) 9.dp else if (compact) 7.dp else 10.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(9.dp), verticalAlignment = Alignment.CenterVertically) {
                CustomerLogo(flight.customerId, loadCustomerLogo, Modifier.size(if (compact) 32.dp else 38.dp), flight.customerName)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    BoxWithConstraints(Modifier.fillMaxWidth()) {
                        val badgeMax = maxWidth * 0.59f
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp),
                            verticalAlignment = Alignment.CenterVertically) {
                            FlightNumberWithTypeBadge(number, flight.isPerLanding, flight.isAdHocFlight || flight.isMyAdHocFlight,
                                MaterialTheme.typography.titleMedium.copy(fontSize = if (number.length > 8) 16.sp else 18.sp,
                                    fontWeight = FontWeight.Bold, letterSpacing = (-.35).sp, lineHeight = 22.sp).cardScale(scale),
                                modifier = Modifier.weight(1f), showApprovalLock = flight.isApprovalLocked,
                                onNumberPositioned = onFlightNumberPositioned, isFlight = flight.isFlight)
                            FlightStatusLabel(reportStatus, Modifier.widthIn(max = badgeMax), compact, duration, flight.latestReturnToRampSequence)
                        }
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        val customer = remember(flight.customerName) { customerDisplayName(flight.customerName) }
                        Box(Modifier.weight(1f)) {
                            FlightTooltip(customer) {
                                Text(customer, Modifier.fillMaxWidth(), fontSize = 13.sp, lineHeight = 17.sp, color = color,
                                    autoSize = TextAutoSize.StepBased(11.sp, 13.sp, 0.5.sp), maxLines = 1,
                                    softWrap = false, overflow = TextOverflow.Ellipsis)
                            }
                        }
                        CardTime(flight, reportStatus, ata, atd, cycle?.arrivedAtUtc)
                    }
                }
            }
            val aircraft = arrivalAircraft?.takeIf { it.isNotBlank() }
                ?: flight.arrivalAircraftTypeModel?.takeIf { it.isNotBlank() }
                ?: arrival?.aircraftTypeModel?.takeIf { it.isNotBlank() }
                ?: flight.displayAircraftTypeModel ?: stringResource(R.string.flights_card_aircraft_unavailable)
            val syncAction = if (hasSyncError) onReviewClick ?: onPendingClick else onPendingClick
            if (flight.isFlight || flight.operationTypeName != null || team != null || pendingSyncLabel != null || work != null) Row(
                Modifier.fillMaxWidth().heightIn(min = 24.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                if (flight.isFlight) Icon(Icons.Outlined.Flight, null, Modifier.size(15.dp), tint = color)
                Text(buildAnnotatedString {
                    if (flight.isFlight) {
                        withStyle(SpanStyle(color = palette.onSurface, fontWeight = FontWeight.Medium)) { append(aircraft) }
                        if (!flight.operationTypeName.isNullOrBlank()) append("  ·  ")
                    }
                    withStyle(SpanStyle(color = if (flight.isFlight) color else palette.onSurface)) {
                        append(customerDisplayName(flight.operationTypeName.orEmpty()))
                    }
                }, Modifier.weight(1f), style = MaterialTheme.typography.bodySmall, color = color, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (inline) CardFooter(work, pendingSyncLabel, hasSyncError, syncAction, inline = true)
                if (team != null) {
                    if (team.isEmpty()) {
                        val amber = flightStatusColors(FlightCardReportStatus.DueSoon).foreground
                        Icon(Icons.Outlined.Group, null, Modifier.size(15.dp), tint = amber)
                        Text(stringResource(R.string.card_unassigned), fontSize = 12.sp, color = amber)
                    } else Row(Modifier.clickable(role = Role.Button) { showTeam = !showTeam },
                        verticalAlignment = Alignment.CenterVertically) {
                        InitialsAvatarStack(team.map { it.fullName }, maxVisible = 3, flightPalette = true, avatarSize = 25.dp)
                        Icon(if (showTeam) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore,
                            stringResource(R.string.detail_crew), Modifier.size(17.dp), tint = color)
                    }
                }
            }
            if (showTeam && !team.isNullOrEmpty()) {
                HorizontalDivider()
                Text(stringResource(R.string.detail_crew) + " · " + team.size, fontSize = 12.sp, color = color)
                team.chunked(2).forEachIndexed { i, people ->
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        people.forEachIndexed { j, person ->
                            Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                                InitialsAvatarStack(listOf(person.fullName), flightPalette = true, avatarSize = 25.dp, colorOffset = i * 2 + j)
                                Text(person.fullName, fontSize = 12.sp, lineHeight = 16.sp)
                            }
                        }
                    }
                }
            }
            if (!inline) CardFooter(work, pendingSyncLabel, hasSyncError, syncAction)
            formActions?.invoke()
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun FlightTooltip(label: String, content: @Composable () -> Unit) {
    TooltipBox(positionProvider = TooltipDefaults.rememberTooltipPositionProvider(TooltipAnchorPosition.Above),
        tooltip = { PlainTooltip { Text(label) } }, state = rememberTooltipState(), content = content)
}

private data class CardWork(val done: Int, val total: Int, val servicesDone: Int?, val servicesTotal: Int?) {
    val isEmpty get() = total == 0
}

/** Split totals only if the cached cycle still agrees with the feed. Unknown work is never zero. */
private fun FlightListItem.cardWork(detail: FlightDetail?, status: FlightCardReportStatus): CardWork? {
    if (status != FlightCardReportStatus.OnGround && status != FlightCardReportStatus.Departed &&
        status != FlightCardReportStatus.ReturnedToRamp) return null
    val cycle = detail?.returnToRamps?.maxByOrNull { it.sequence }
    if (detail != null && cycle?.sequence == latestReturnToRampSequence) {
        val services = cycle?.services ?: detail.services
        val tasks = cycle?.tasks ?: detail.tasks
        val total = services.size + tasks.size
        val servicesDone = services.count { it.endUtc != null }
        val done = servicesDone + tasks.count { it.endUtc != null }
        if ((completedWorkCount == null || completedWorkCount == done) &&
            (activeWorkCount == null || activeWorkCount == total - done)) {
            return CardWork(done, total, servicesDone, services.size)
        }
    }
    val done = completedWorkCount?.takeIf { it >= 0 } ?: return null
    val active = activeWorkCount?.takeIf { it >= 0 } ?: return null
    return CardWork(done, active + done, null, null)
}

@Composable
private fun CardFooter(work: CardWork?, notice: String?, review: Boolean, onNotice: (() -> Unit)?, inline: Boolean = false) {
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    if (work != null && !work.isEmpty && work.servicesDone != null && work.servicesTotal != null) {
        FlightWorkMeters(work.servicesDone, work.servicesTotal, work.done - work.servicesDone, work.total - work.servicesTotal)
    } else if (work != null && (!work.isEmpty || notice == null)) {
        Row(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.AutoMirrored.Outlined.Assignment, null, Modifier.size(14.dp), tint = muted)
            val label = when {
                work.isEmpty -> stringResource(R.string.flight_card_no_work)
                work.done == 0 -> stringResource(R.string.flight_card_work_active, work.total)
                work.done == work.total -> stringResource(R.string.flight_card_work_done, work.done)
                else -> stringResource(R.string.flight_card_work_active_done, work.total - work.done, work.done)
            }
            Text(label, color = muted, fontSize = 12.sp, lineHeight = 17.sp)
        }
    }
    if (notice != null) {
        val tint = if (review) MaterialTheme.colorScheme.error else flightStatusColors(FlightCardReportStatus.DueSoon).foreground
        Row((if (inline) Modifier else Modifier.fillMaxWidth().wrapContentWidth(Alignment.End))
            .then(if (onNotice != null) Modifier.clickable(role = Role.Button, onClick = onNotice) else Modifier),
            horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(if (review) Icons.Outlined.WarningAmber else Icons.Outlined.Sync, null, Modifier.size(14.dp), tint = tint)
            Text(notice, fontSize = 12.sp, lineHeight = 17.sp, fontWeight = FontWeight.SemiBold, color = tint)
        }
    }
}

internal fun flightGroundDuration(ata: String?, now: Instant): String? {
    val arrival = ata?.let { runCatching { parseOffsetDateTime(it).toInstant() }.getOrNull() } ?: return null
    if (arrival > now) return null
    val minutes = Duration.between(arrival, now).toMinutes()
    return when {
        minutes >= 10080 -> (minutes / 10080).toString() + "w"
        minutes >= 1440 -> (minutes / 1440).toString() + "d"
        else -> durationText(minutes)
    }
}

internal fun durationText(minutes: Long): String = listOfNotNull(
    (minutes / 60).takeIf { it > 0 }?.let { it.toString() + "h" },
    (minutes % 60).takeIf { it > 0 || minutes == 0L }?.let { it.toString() + "m" },
).joinToString(" ")

@Composable
private fun CardTime(flight: FlightListItem, status: FlightCardReportStatus, ata: String?, atd: String?, rta: String?) {
    val zone = stationTimeZone(flight.stationTimeZoneId)
    val (label, time) = when {
        flight.isFlight && status == FlightCardReportStatus.OnGround -> R.string.flights_card_std to flight.scheduledDepartureUtc
        status == FlightCardReportStatus.ReturnedToRamp -> R.string.card_rta to rta
        status == FlightCardReportStatus.Departed -> R.string.operations_atd_short to atd
        status == FlightCardReportStatus.Conflict && atd != null -> R.string.operations_atd_short to atd
        (status == FlightCardReportStatus.Conflict || !flight.isFlight) && ata != null -> R.string.arrival_ata_short to ata
        else -> R.string.flights_card_sta to flight.scheduledArrivalUtc
    }
    val shortDate = DateTimeFormatter.ofPattern("d MMM", LocalLocale.current.platformLocale)
    if (time == null && !flight.isFlight) {
        flight.scheduledLocalDate?.let { runCatching { LocalDate.parse(it).format(shortDate) }.getOrNull() }?.let {
            Text(it, fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        return
    }
    Text(buildAnnotatedString {
        append(stringResource(label) + "  ")
        withStyle(SpanStyle(fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurface)) {
            append(formatIsoTimeForDisplay(time, zone))
        }
        if (label == R.string.operations_atd_short && atd != null) {
            runCatching { parseInUserZone(atd, zone).format(shortDate) }.getOrNull()?.let { append(" · $it") }
        }
    }, fontSize = 11.sp, fontWeight = FontWeight.Medium, color = MaterialTheme.colorScheme.onSurfaceVariant,
        maxLines = 1, overflow = TextOverflow.Ellipsis)
}

@Composable
internal fun FlightWorkMeters(servicesDone: Int, servicesTotal: Int, tasksDone: Int, tasksTotal: Int) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        WorkMeter(true, servicesDone, servicesTotal, Modifier.weight(1f))
        WorkMeter(false, tasksDone, tasksTotal, Modifier.weight(1f))
    }
}

@Composable
private fun WorkMeter(service: Boolean, done: Int, total: Int, modifier: Modifier) {
    val palette = MaterialTheme.colorScheme
    val dark = palette.surface.luminance() < .5f
    val complete = done == total && total > 0
    val fill = if (complete) {
        if (dark) Color(0xFF76DCB2) else Color(0xFF10724E)
    } else if (dark) Color(0xFF75AAFF) else Color(0xFF447FE2)
    val label = stringResource(when {
        total == 0 -> if (service) R.string.card_services_empty else R.string.card_tasks_empty
        else -> if (service) R.string.work_services else R.string.card_tasks
    })
    Column(modifier.clip(RoundedCornerShape(10.dp))
        .background(if (dark) Color(0xFF262B34) else Color(0xFFF5F7FA))
        .heightIn(min = 43.dp).padding(horizontal = 9.dp, vertical = 7.dp), verticalArrangement = Arrangement.Center) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp, if (total == 0) Alignment.CenterHorizontally else Alignment.Start)) {
            Icon(if (service) Icons.Outlined.Build else Icons.AutoMirrored.Outlined.Assignment, null,
                Modifier.size(13.dp), tint = palette.onSurfaceVariant)
            Text(label, Modifier.weight(1f, fill = total > 0), fontSize = 12.sp, lineHeight = 16.sp, color = palette.onSurfaceVariant,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (complete) Icon(Icons.Outlined.Check, null, Modifier.size(13.dp), tint = fill)
            if (total > 0) Text(buildAnnotatedString {
                append("$done/")
                withStyle(SpanStyle(fontSize = 11.sp)) { append(total.toString()) }
            }, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = if (complete) fill else palette.onSurface)
        }
        if (total > 0) {
            Spacer(Modifier.height(6.dp))
            Box(Modifier.fillMaxWidth().height(4.dp).clip(RoundedCornerShape(3.dp)).background(palette.outlineVariant)) {
                Box(Modifier.fillMaxWidth(done.toFloat() / total).height(4.dp).clip(RoundedCornerShape(3.dp)).background(fill))
            }
        }
    }
}
