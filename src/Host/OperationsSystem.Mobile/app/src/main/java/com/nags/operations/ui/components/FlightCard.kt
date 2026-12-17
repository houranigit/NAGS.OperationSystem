package com.nags.operations.ui.components

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Assignment
import androidx.compose.material.icons.outlined.CheckCircleOutline
import androidx.compose.material.icons.outlined.EventBusy
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.VerticalDivider
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.AbsoluteAlignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalLocale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf
import com.nags.operations.data.FlightListItem
import com.nags.operations.ui.flights.CardStaAge
import com.nags.operations.ui.flights.FlightCardReportStatus
import com.nags.operations.ui.flights.cardStaAge
import com.nags.operations.ui.flights.cardReportStatus
import com.nags.operations.ui.flights.cardStaMinutes
import com.nags.operations.ui.util.formatFlightScheduleForDisplay
import com.nags.operations.ui.util.stationTimeZone
import com.nags.operations.ui.util.formatIsoTimeForDisplay
import com.nags.operations.ui.util.parseOffsetDateTime
import java.time.Instant
import java.time.format.DateTimeFormatter

@Composable
fun FlightCard(
    flight: FlightListItem,
    onClick: (() -> Unit)?,
    modifier: Modifier = Modifier,
    loadCustomerLogo: (String) -> Flow<ByteArray?> = { flowOf(null) },
    now: Instant = Instant.now(),
    reportStatus: FlightCardReportStatus = flight.cardReportStatus(now = now),
    pendingSyncLabel: String? = null,
    hasSyncError: Boolean = false,
    cancellationAtUtc: String? = flight.latestCancellationAtUtc,
    onActiveWorkClick: (() -> Unit)? = null,
    onCompletedWorkClick: (() -> Unit)? = null,
    onFlightNumberPositioned: ((Float, Int) -> Unit)? = null,
    onReviewClick: (() -> Unit)? = null,
    onPendingClick: (() -> Unit)? = null,
    compact: Boolean = false,
) {
    val scale = if (compact) 0.85f else 1f
    val cardModifier = modifier.fillMaxWidth().then(if (compact) Modifier.heightIn(min = 48.dp) else Modifier)
    val statusColors = flightStatusColors(reportStatus)
    val content: @Composable ColumnScope.() -> Unit = {
        Column(
            modifier = Modifier.fillMaxWidth()
                .drawBehind {
                    val stripeWidth = (3.dp * scale).toPx()
                    drawRect(
                        color = statusColors.stripe,
                        topLeft = Offset(if (layoutDirection == LayoutDirection.Rtl) size.width - stripeWidth else 0f, 0f),
                        size = Size(stripeWidth, size.height),
                    )
                }
                .padding(horizontal = 12.dp * scale, vertical = 10.dp * scale),
            verticalArrangement = Arrangement.spacedBy(8.dp * scale),
        ) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(8.dp * scale),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                CustomerLogo(flight.customerId, loadCustomerLogo, Modifier.size(32.dp * scale))
                Column(Modifier.weight(1f)) {
                    BoxWithConstraints(Modifier.fillMaxWidth()) {
                        val badgeWidth = maxWidth * 0.64f
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp * scale),
                            verticalAlignment = Alignment.CenterVertically) {
                            FlightNumberWithTypeBadge(
                                number = flight.flightNumber.orEmpty().ifBlank {
                                    flight.customerIataCode?.takeIf { it.isNotBlank() } ?: if (!flight.isFlight) stringResource(R.string.flight_non_flight) else "—"
                                },
                                isPerLanding = flight.isPerLanding,
                                isAdHoc = flight.isAdHocFlight || flight.isMyAdHocFlight,
                                style = MaterialTheme.typography.titleMedium.copy(fontSize = 18.sp, fontWeight = FontWeight.Bold).cardScale(scale),
                                showApprovalLock = flight.isApprovalLocked,
                                isFlight = flight.isFlight, floating = true,
                                modifier = Modifier.weight(1f), onNumberPositioned = onFlightNumberPositioned,
                            )
                            FlightReportBadge(reportStatus, Modifier.widthIn(max = badgeWidth), compact = compact)
                        }
                    }
                    Text(
                        flight.customerName,
                        modifier = Modifier.fillMaxWidth(),
                        style = MaterialTheme.typography.bodySmall.cardScale(scale),
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            val aircraftModel = flight.displayAircraftTypeModel
            if (flight.isFlight || aircraftModel != null || flight.operationTypeName != null)
                FlightAircraftOperationRow(aircraftModel, flight.operationTypeName.orEmpty(),
                flight.latestReturnToRampSequence, flight.hasOpenReturnToRamp == true, scale = scale)
            FlightCardSummaryRow(flight, reportStatus, now, pendingSyncLabel, hasSyncError, cancellationAtUtc,
                onActiveWorkClick, onCompletedWorkClick, onReviewClick, onPendingClick, scale)
            if (flight.isFlight || flight.scheduledArrivalUtc != null || flight.scheduledDepartureUtc != null || flight.scheduledLocalDate != null) {
                HorizontalDivider(color = flightCardDividerColor())
                FlightCardScheduleFooter(flight, scale)
            }
        }
    }
    if (onClick == null) Card(
        modifier = cardModifier, shape = RoundedCornerShape(16.dp * scale),
        border = BorderStroke(1.dp, statusColors.border),
        elevation = CardDefaults.cardElevation(defaultElevation = 0.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface), content = content,
    ) else Card(
        onClick = onClick, modifier = cardModifier, shape = RoundedCornerShape(16.dp * scale),
        border = BorderStroke(1.dp, statusColors.border),
        elevation = CardDefaults.cardElevation(defaultElevation = 3.dp * scale, pressedElevation = 4.dp * scale),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface), content = content,
    )
}

@Composable
private fun FlightCardScheduleFooter(flight: FlightListItem, scale: Float) {
    val zone = stationTimeZone(flight.stationTimeZoneId)
    val date = formatFlightScheduleForDisplay(flight.scheduledArrivalUtc, flight.scheduledDepartureUtc, flight.scheduledLocalDate, zone)
    val sta = formatIsoTimeForDisplay(flight.scheduledArrivalUtc, zone)
    val std = formatIsoTimeForDisplay(flight.scheduledDepartureUtc, zone)
    val staLabel = stringResource(R.string.flights_card_sta)
    val stdLabel = stringResource(R.string.flights_card_std)
    val dateStyle = MaterialTheme.typography.bodySmall.copy(fontSize = 11.sp, fontWeight = FontWeight.Medium,
        textDirection = TextDirection.Content).cardScale(scale)
    val timeStyle = MaterialTheme.typography.bodySmall.copy(fontWeight = FontWeight.Bold).cardScale(scale)
    if (!flight.isFlight && flight.scheduledArrivalUtc == null && flight.scheduledDepartureUtc == null) {
        Text(date, style = dateStyle)
        return
    }
    val measurer = rememberTextMeasurer()
    val density = LocalDensity.current
    val requiredWidth = measurer.measure(date, dateStyle).size.width +
        measurer.measure("$staLabel $sta", timeStyle).size.width +
        measurer.measure("$stdLabel $std", timeStyle).size.width + with(density) { (25.dp * scale).toPx() }
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        if (requiredWidth > constraints.maxWidth) {
            Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp * scale)) {
                Text(date, style = dateStyle, maxLines = 2, overflow = TextOverflow.Ellipsis)
                FlightCardScheduledTimes(staLabel, sta, stdLabel, std, Modifier.fillMaxWidth(), scale)
            }
        } else Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp * scale),
            verticalAlignment = Alignment.CenterVertically) {
            Text(date, Modifier.weight(1f).wrapContentWidth(Alignment.Start), style = dateStyle, maxLines = 1, overflow = TextOverflow.Ellipsis)
            FlightCardScheduledTimes(staLabel, sta, stdLabel, std, scale = scale)
        }
    }
}

@Composable
private fun FlightCardScheduledTimes(staLabel: String, sta: String, stdLabel: String, std: String,
    modifier: Modifier = Modifier, scale: Float = 1f) {
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(8.dp * scale, Alignment.End), verticalAlignment = Alignment.CenterVertically) {
        FlightCardField(staLabel, sta, scale = scale)
        VerticalDivider(Modifier.height(14.dp * scale), color = flightCardDividerColor())
        FlightCardField(stdLabel, std, scale = scale)
    }
}

@Composable
internal fun FlightAircraftOperationRow(aircraftModel: String?, operationName: String,
    returnToRampSequence: Int? = null, openReturnToRamp: Boolean = false, scale: Float = 1f) {
    val labelColor = if (MaterialTheme.colorScheme.surface.luminance() < 0.5f) Color(0xFFB2B7C2) else Color(0xFF626873)
    val aircraftLabel = stringResource(R.string.flights_card_aircraft)
    val operationLabel = stringResource(R.string.flights_operation)
    val aircraft = aircraftModel?.takeIf { it.isNotBlank() } ?: stringResource(R.string.flights_card_aircraft_unavailable)
    val rtrLabel = returnToRampSequence?.let {
        stringResource(if (openReturnToRamp) R.string.flight_card_rtr_number else R.string.flight_card_after_rtr, it)
    }
    val measurer = rememberTextMeasurer()
    val density = LocalDensity.current
    val measureStyle = MaterialTheme.typography.bodySmall.copy(fontWeight = FontWeight.Bold).cardScale(scale)
    val itemCount = 3 + (if (rtrLabel != null) 2 else 0)
    val requiredWidth = measurer.measure("$aircraftLabel $aircraft", measureStyle).size.width +
        measurer.measure("$operationLabel $operationName", measureStyle).size.width +
        (rtrLabel?.let { measurer.measure(it, measureStyle).size.width } ?: 0) +
        with(density) { (1.dp + 8.dp * scale * (itemCount - 1)).toPx() }
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            if (requiredWidth > constraints.maxWidth) {
                Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp * scale)) {
                    FlightCardField(aircraftLabel, aircraft, Modifier.fillMaxWidth(), labelColor, scale)
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp * scale), verticalAlignment = Alignment.CenterVertically) {
                        FlightCardField(operationLabel, operationName, Modifier.weight(1f).wrapContentWidth(Alignment.Start), labelColor, scale)
                        if (rtrLabel != null) FlightCardRtrLabel(rtrLabel, scale)
                    }
                }
            } else Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp * scale), verticalAlignment = Alignment.CenterVertically) {
                FlightCardField(aircraftLabel, aircraft, labelColor = labelColor, scale = scale)
                VerticalDivider(Modifier.height(14.dp * scale), color = flightCardDividerColor())
                FlightCardField(operationLabel, operationName, labelColor = labelColor, scale = scale)
                if (rtrLabel != null) {
                    Spacer(Modifier.weight(1f))
                    FlightCardRtrLabel(rtrLabel, scale)
                }
            }
        }
    }
}

@Composable
private fun FlightCardRtrLabel(label: String, scale: Float) {
    Text(label, style = MaterialTheme.typography.bodySmall.copy(textDirection = TextDirection.Content).cardScale(scale),
        fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
}

@Composable
private fun flightCardDividerColor(): Color =
    if (MaterialTheme.colorScheme.surface.luminance() < 0.5f) Color(0xFF494949) else Color(0xFFE0E0E0)

@Composable
private fun FlightCardField(label: String, value: String, modifier: Modifier = Modifier, labelColor: Color = Color.Unspecified, scale: Float = 1f) {
    Text(
        buildAnnotatedString {
            if (label.isNotBlank()) withStyle(SpanStyle(color = labelColor)) { append(label); append(" ") }
            withStyle(SpanStyle(fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.onSurface)) {
                append(value)
            }
        },
        modifier = modifier,
        style = MaterialTheme.typography.bodySmall.copy(textDirection = TextDirection.Content).cardScale(scale),
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
    )
}

@Composable
private fun FlightCardSummaryRow(flight: FlightListItem, status: FlightCardReportStatus, now: Instant,
    pendingSyncLabel: String?, hasSyncError: Boolean, cancellationAtUtc: String?,
    onActiveWorkClick: (() -> Unit)?, onCompletedWorkClick: (() -> Unit)?, onReviewClick: (() -> Unit)?, onPendingClick: (() -> Unit)?, scale: Float) {
    val active = flight.activeWorkCount?.takeIf { it >= 0 }
    val done = flight.completedWorkCount?.takeIf { it >= 0 }
    val workVisible = status == FlightCardReportStatus.OnGround || status == FlightCardReportStatus.ReturnedToRamp ||
        status == FlightCardReportStatus.Departed
    val text = when (status) {
        FlightCardReportStatus.DueSoon -> flight.cardStaMinutes(now)?.let {
            stringResource(R.string.flight_card_sta_in, stringResource(R.string.flight_card_duration_minutes, it.coerceAtLeast(1)))
        }
        FlightCardReportStatus.ArrivalNotRecorded -> flight.cardStaAge(now)?.let { cardStaSummary(it) }
        FlightCardReportStatus.Canceled -> cancellationAtUtc?.takeIf {
            runCatching { parseOffsetDateTime(it) }.isSuccess
        }?.let { stringResource(R.string.flight_card_canceled_at, formatIsoTimeForDisplay(it, stationTimeZone(flight.stationTimeZoneId))) }
        FlightCardReportStatus.Conflict -> stringResource(R.string.flight_card_conflicting_reports)
        else -> if (workVisible && active != null && done != null) when {
            active > 0 && done > 0 -> stringResource(R.string.flight_card_work_active_done, active, done)
            active > 0 -> stringResource(R.string.flight_card_work_active, active)
            done > 0 && status != FlightCardReportStatus.Departed -> stringResource(R.string.flight_card_work_done_no_active, done)
            done > 0 -> stringResource(R.string.flight_card_work_done, done)
            else -> if (pendingSyncLabel == null) stringResource(R.string.flight_card_no_work) else null
        } else null
    }
    if (text == null && pendingSyncLabel == null) return
    val staTiming = status == FlightCardReportStatus.DueSoon || status == FlightCardReportStatus.ArrivalNotRecorded
    val summaryStyle = if (staTiming) MaterialTheme.typography.bodySmall.copy(
        fontSize = 11.sp, lineHeight = 14.sp, fontWeight = FontWeight.Bold, textDirection = TextDirection.Content).cardScale(scale)
    else MaterialTheme.typography.bodySmall.copy(textDirection = TextDirection.Content).cardScale(scale)
    val color = when {
        status == FlightCardReportStatus.Canceled || status == FlightCardReportStatus.DueSoon ||
            status == FlightCardReportStatus.ArrivalNotRecorded || status == FlightCardReportStatus.Conflict -> flightStatusColors(status).foreground
        workVisible && (active ?: 0) > 0 -> flightStatusColors(FlightCardReportStatus.OnGround).foreground
        else -> MaterialTheme.colorScheme.onSurfaceVariant
    }
    val icon = when {
        status == FlightCardReportStatus.Canceled -> Icons.Outlined.EventBusy
        status == FlightCardReportStatus.Conflict -> Icons.Outlined.WarningAmber
        workVisible && (active ?: 0) == 0 && (done ?: 0) == 0 -> Icons.AutoMirrored.Outlined.Assignment
        workVisible && (active ?: 0) == 0 -> Icons.Outlined.CheckCircleOutline
        else -> Icons.Outlined.Schedule
    }
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val noticeWidth = if (text != null) maxWidth * 0.5f else maxWidth
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp * scale), verticalAlignment = Alignment.CenterVertically) {
            if (text != null) Row(Modifier.weight(1f),
                horizontalArrangement = Arrangement.spacedBy(4.dp * scale, if (staTiming) AbsoluteAlignment.Left else Alignment.Start),
                verticalAlignment = Alignment.CenterVertically) {
                Icon(icon, null, Modifier.size((if (staTiming) 12.dp else 13.dp) * scale), tint = color)
                if (workVisible && (onActiveWorkClick != null || onCompletedWorkClick != null) &&
                    ((active ?: 0) > 0 || (done ?: 0) > 0)) {
                    Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(4.dp * scale), verticalAlignment = Alignment.CenterVertically) {
                        if ((active ?: 0) > 0) Text(stringResource(R.string.flight_card_work_active, active!!),
                            Modifier.weight(1f, fill = false).then(if (onActiveWorkClick != null) Modifier.clickable(role = Role.Button, onClick = onActiveWorkClick) else Modifier),
                            style = summaryStyle, color = color, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if ((active ?: 0) > 0 && (done ?: 0) > 0) Text("·", style = summaryStyle, color = color)
                        if ((done ?: 0) > 0) Text(stringResource(R.string.flight_card_work_done, done!!),
                            Modifier.weight(1f, fill = false).then(if (onCompletedWorkClick != null) Modifier.clickable(role = Role.Button, onClick = onCompletedWorkClick) else Modifier),
                            style = summaryStyle, color = color, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                } else Text(text, style = summaryStyle, color = color, maxLines = 1, overflow = TextOverflow.Ellipsis)
            } else Spacer(Modifier.weight(1f))
            if (pendingSyncLabel != null) {
                val syncColor = if (hasSyncError) MaterialTheme.colorScheme.error
                    else flightStatusColors(FlightCardReportStatus.DueSoon).foreground
                val syncAction = if (hasSyncError) onReviewClick ?: onPendingClick else onPendingClick
                // Clickable expands its touch bounds without forcing a tall visual summary row.
                Row(Modifier.widthIn(max = noticeWidth).then(if (syncAction != null) Modifier.clickable(role = Role.Button, onClick = syncAction) else Modifier),
                    horizontalArrangement = Arrangement.spacedBy(4.dp * scale), verticalAlignment = Alignment.CenterVertically) {
                    Icon(if (hasSyncError) Icons.Outlined.WarningAmber else Icons.Outlined.Sync, null, Modifier.size(13.dp * scale), tint = syncColor)
                    Text(pendingSyncLabel, style = MaterialTheme.typography.bodySmall.copy(textDirection = TextDirection.Content).cardScale(scale), color = syncColor,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

@Composable
private fun cardStaSummary(age: CardStaAge): String = when (age) {
    CardStaAge.Now -> stringResource(R.string.flight_card_sta_now)
    is CardStaAge.HoursAndMinutes -> stringResource(R.string.flight_card_sta_ago, when {
        age.hours == 0L -> stringResource(R.string.flight_card_duration_minutes, age.minutes)
        age.minutes == 0L -> stringResource(R.string.flight_card_duration_hours, age.hours)
        else -> stringResource(R.string.flight_card_duration_hours_minutes, age.hours, age.minutes)
    })
    is CardStaAge.DaysAndHours -> stringResource(R.string.flight_card_sta_ago,
        if (age.hours == 0L) stringResource(R.string.flight_card_duration_days, age.days)
        else stringResource(R.string.flight_card_duration_days_hours, age.days, age.hours))
    is CardStaAge.Date -> stringResource(R.string.flight_card_sta_on,
        age.date.format(DateTimeFormatter.ofPattern("MMM d, yyyy", LocalLocale.current.platformLocale)))
}

/** Scale layout typography in sp, retaining the current font family and device accessibility scaling. */
internal fun TextStyle.cardScale(scale: Float): TextStyle = if (scale == 1f) this else copy(
    fontSize = fontSize * scale,
    lineHeight = lineHeight * scale,
)
