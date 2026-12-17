package com.nags.operations.ui.flights

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.data.FlightDetail
import com.nags.operations.ui.components.customerDisplayName
import com.nags.operations.ui.components.durationText
import com.nags.operations.ui.theme.isDark
import com.nags.operations.ui.util.*
import java.time.Duration
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

internal val detailGreen: Color
    @Composable get() = if (MaterialTheme.colorScheme.isDark) Color(0xFF76DCB2) else Color(0xFF10724E)

internal fun shortStationDay(time: String?, zone: ZoneId): String? = time?.let {
    runCatching { parseInUserZone(it, zone).format(DateTimeFormatter.ofPattern("d MMM", Locale.getDefault())) }.getOrNull()
}

internal fun elapsedLabel(start: String?, end: String?): String? {
    if (start == null || end == null) return null
    val duration = runCatching { Duration.between(parseOffsetDateTime(start), parseOffsetDateTime(end)) }.getOrNull()
    return duration?.takeUnless { it.isNegative }?.let { durationText(it.toMinutes()) }
}

@Composable
internal fun FlightActualSummary(flight: FlightDetail, actuals: FlightActualDetails?, zone: ZoneId, expanded: Boolean) {
    var report by rememberSaveable(flight.id) { mutableStateOf(false) }
    LaunchedEffect(expanded) { report = expanded }
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    val scheduled = flight.aircraftTypeModel?.takeIf { it.isNotBlank() }
    val model = actuals?.aircraftModel?.takeIf { it.isNotBlank() }
    val tail = actuals?.tailNumber?.takeIf { it.isNotBlank() }
    val sta = flight.scheduledArrivalUtc
    val std = flight.scheduledDepartureUtc
    val ata = actuals?.ata
    val atd = actuals?.atd
    val dates = listOfNotNull(sta, std, ata, atd).mapNotNull { stamp ->
        runCatching { parseInUserZone(stamp, zone).toLocalDate() }.getOrNull()
    }.distinct().size > 1
    val panel = if (MaterialTheme.colorScheme.isDark) Color(0xFF262B34) else Color(0xFFF5F7FA)
    Column(Modifier.fillMaxWidth().revealFlightSection(report).background(panel, RoundedCornerShape(19.dp)).padding(horizontal = 15.dp)) {
        Row(Modifier.fillMaxWidth().padding(top = 13.dp, bottom = 12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            Icon(Icons.Outlined.LocationOn, null, Modifier.size(15.dp), tint = muted)
            Text(flight.stationIata, fontWeight = FontWeight.Bold, fontSize = 12.sp)
            Text("· " + customerDisplayName(flight.stationName), Modifier.weight(1f),
                style = MaterialTheme.typography.bodySmall, color = muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (sta != null || std != null || flight.scheduledLocalDate != null) {
                Row(Modifier.weight(1.25f), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp, Alignment.End)) {
                    Icon(Icons.Outlined.CalendarMonth, null, Modifier.size(15.dp), tint = muted)
                    Text(formatFlightScheduleForDisplay(sta, std, flight.scheduledLocalDate, zone),
                        style = MaterialTheme.typography.bodySmall, color = muted, textAlign = TextAlign.End)
                }
            }
        }
        if (flight.isFlight || sta != null || std != null) {
            Row(Modifier.fillMaxWidth().padding(bottom = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                MovementTime(true, flight.isFlight, sta, ata, zone, dates, Modifier.weight(1f))
                val actual = ata != null && atd != null
                Column(Modifier.weight(.86f), horizontalAlignment = Alignment.CenterHorizontally) {
                    if (flight.isFlight) {
                        Box(Modifier.fillMaxWidth().height(28.dp), contentAlignment = Alignment.TopCenter) {
                            Canvas(Modifier.fillMaxSize()) {
                                val radius = 3.dp.toPx()
                                val base = size.height - radius - 1.dp.toPx()
                                val left = Offset(radius + 2.dp.toPx(), base)
                                val right = Offset(size.width - left.x, base)
                                val line = muted.copy(alpha = .55f)
                                val path = Path().apply {
                                    moveTo(left.x, base)
                                    quadraticTo(size.width / 2, -4.dp.toPx(), right.x, base)
                                }
                                drawPath(path, line, style = Stroke(1.2.dp.toPx(), pathEffect = PathEffect.dashPathEffect(
                                    floatArrayOf(3.dp.toPx(), 4.dp.toPx()))))
                                for (point in listOf(left, right)) {
                                    drawCircle(panel, radius, point)
                                    drawCircle(line, radius, point, style = Stroke(1.5.dp.toPx()))
                                }
                            }
                            Icon(Icons.Outlined.Schedule, null, Modifier.size(21.dp).background(panel, CircleShape),
                                tint = MaterialTheme.colorScheme.primary)
                        }
                    }
                    val elapsed = if (actual) elapsedLabel(ata, atd) else elapsedLabel(sta, std)
                    if (elapsed != null) {
                        Text(elapsed, fontWeight = FontWeight.SemiBold, color = muted, fontSize = 12.sp, lineHeight = 16.sp)
                        Text(stringResource(if (actual) R.string.detail_ground_time else R.string.flights_scheduled),
                            color = muted, fontSize = 11.sp, lineHeight = 15.sp)
                    }
                }
                MovementTime(false, flight.isFlight, std, atd, zone, dates, Modifier.weight(1f))
            }
        }
        HorizontalDivider()
        Row(Modifier.fillMaxWidth().then(if (flight.isFlight) Modifier.clickable(role = Role.Button) { report = !report } else Modifier)
            .heightIn(min = 46.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            Icon(if (flight.isFlight) Icons.Outlined.Flight else Icons.Outlined.Build, null, Modifier.size(16.dp), tint = muted)
            val aircraft = listOfNotNull(model ?: scheduled, tail).joinToString(" · ")
            Text(if (!flight.isFlight) stringResource(R.string.flight_non_flight) else aircraft.ifBlank {
                stringResource(R.string.flights_card_aircraft_unavailable)
            }, Modifier.weight(1f), fontWeight = FontWeight.SemiBold, fontSize = 13.sp, lineHeight = 17.sp)
            flight.operationTypeName?.let { Text(customerDisplayName(it), fontSize = 12.sp, color = muted) }
            if (flight.isFlight) DetailChevron(report)
        }
        if (flight.isFlight && report) {
            DetailFact(R.string.detail_scheduled_aircraft, scheduled)
            DetailFact(R.string.detail_reported_aircraft, listOfNotNull(model, tail).joinToString(" · "))
            DetailFact(R.string.detail_received_by, actuals?.receivedBy)
            DetailFact(R.string.detail_departed_by, actuals?.departedBy)
            if (actuals == null || actuals.savedLocally) {
                Text(stringResource(if (actuals == null) R.string.flight_sheet_no_actuals else R.string.flight_actuals_saved_locally),
                    style = MaterialTheme.typography.bodySmall, color = muted)
            }
            Spacer(Modifier.height(11.dp))
        }
    }
}

@Composable
private fun DetailFact(title: Int, value: String?) {
    Row(Modifier.fillMaxWidth().padding(vertical = 3.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(stringResource(title), Modifier.weight(1f), style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(value.orEmpty().ifBlank { "—" }, Modifier.weight(1f), fontWeight = FontWeight.Medium,
            textAlign = TextAlign.End, style = MaterialTheme.typography.bodySmall)
    }
}

@Composable
internal fun DetailChevron(expanded: Boolean) {
    Icon(if (expanded) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore,
        stringResource(if (expanded) R.string.flights_section_expanded else R.string.flights_section_collapsed),
        Modifier.size(17.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
private fun MovementTime(arrival: Boolean, flight: Boolean, planned: String?, actual: String?,
    zone: ZoneId, dates: Boolean, modifier: Modifier) {
    val primary = actual ?: planned
    if (!flight && primary == null) {
        Spacer(modifier)
        return
    }
    val st = stringResource(if (arrival) R.string.flights_card_sta else R.string.flights_card_std)
    val at = stringResource(if (arrival) R.string.arrival_ata_short else R.string.operations_atd_short)
    val title = if (!flight) stringResource(if (arrival) R.string.detail_start else R.string.detail_end)
        else stringResource(if (arrival) R.string.operations_arrival else R.string.operations_departure) +
            " · " + if (actual != null) at else st
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    Column(modifier, horizontalAlignment = if (arrival) Alignment.Start else Alignment.End,
        verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Text(title, fontSize = 12.sp, lineHeight = 16.sp, color = muted, fontWeight = FontWeight.Medium,
            autoSize = TextAutoSize.StepBased(10.sp, 12.sp, .5.sp))
        Text(formatIsoTimeForDisplay(primary, zone), fontSize = 28.sp, lineHeight = 31.sp,
            autoSize = TextAutoSize.StepBased(17.sp, 28.sp, .5.sp), maxLines = 1,
            letterSpacing = (-.85).sp, fontWeight = FontWeight.Bold,
            color = if (actual != null) detailGreen else MaterialTheme.colorScheme.onSurface)
        if (dates) shortStationDay(primary, zone)?.let { Text(it, color = muted, fontSize = 11.sp, lineHeight = 14.sp) }
        if (flight) {
            Text(if (actual != null) st + " " + formatIsoTimeForDisplay(planned, zone) else "$at —",
                style = MaterialTheme.typography.bodySmall, color = muted)
            if (dates && actual != null && shortStationDay(actual, zone) != shortStationDay(planned, zone)) {
                shortStationDay(planned, zone)?.let { Text(it, color = muted, fontSize = 11.sp, lineHeight = 14.sp) }
            }
        }
    }
}
