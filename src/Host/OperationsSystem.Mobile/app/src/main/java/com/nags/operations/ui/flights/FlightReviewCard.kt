package com.nags.operations.ui.flights

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.data.arrivalInputTime
import com.nags.operations.data.arrivalScheduleTolerance
import com.nags.operations.data.parseFlightInstant
import com.nags.operations.ui.components.ConnectionNotice
import com.nags.operations.ui.theme.isDark
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

internal enum class ReviewTone { Warning, Danger, Info, Success, Neutral }

@Composable
internal fun ReviewTone.tint(): Color {
    val dark = MaterialTheme.colorScheme.isDark
    return when (this) {
        ReviewTone.Warning -> if (dark) Color(0xFFFFC777) else Color(0xFF9A5707)
        ReviewTone.Danger -> if (dark) Color(0xFFFF9DA2) else Color(0xFFBA3338)
        ReviewTone.Success -> if (dark) Color(0xFF72DBB0) else Color(0xFF11784F)
        ReviewTone.Info -> if (dark) Color(0xFF87B6FF) else Color(0xFF1E5BB8)
        ReviewTone.Neutral -> MaterialTheme.colorScheme.primary
    }
}

@Composable
internal fun ReviewTone.fill(): Color {
    val dark = MaterialTheme.colorScheme.isDark
    return when (this) {
        ReviewTone.Warning -> if (dark) Color(0xFF453421) else Color(0xFFFFF6E7)
        ReviewTone.Danger -> if (dark) Color(0xFF492A2F) else Color(0xFFFFEAEA)
        ReviewTone.Success -> if (dark) Color(0xFF193C30) else Color(0xFFEAF6F0)
        ReviewTone.Info -> if (dark) Color(0xFF25344D) else Color(0xFFEDF3FC)
        ReviewTone.Neutral -> FlightFormGroupColor
    }
}

internal fun reviewTime(value: String?, zone: ZoneId, includeDate: Boolean = false): String? =
    value?.takeIf { it.isNotBlank() }?.let {
        runCatching {
            parseFlightInstant(it).atZone(zone).format(DateTimeFormatter.ofPattern(if (includeDate) "d MMM · HH:mm" else "HH:mm"))
        }.getOrNull()
    }

/** Display the station schedule and retained times without treating any of them as the actual arrival. */
internal data class ArrivalReviewTimes(val scheduled: Instant?, val firstWork: Instant?, val departure: Instant?) {
    val earliest = scheduled?.minus(arrivalScheduleTolerance)
    val latest = listOfNotNull(scheduled?.plus(arrivalScheduleTolerance), firstWork, departure).minOrNull()
}

internal fun arrivalReviewTimes(scheduled: String?, work: FlightWorkDrafts, departure: String?, zone: ZoneId): ArrivalReviewTimes {
    fun instant(raw: String?) = raw?.let { runCatching { parseFlightInstant(it) }.getOrNull() }
    val periods = work.services.flatMap { row -> listOf(row.period) + row.employees.map { it.period } } +
        work.tasks.flatMap { row -> listOf(row.period) + row.employees.map { it.period } }
    val firstWork = periods.filter { it.start.isNotBlank() }
        .mapNotNull { instant(arrivalInputTime(it.start, it.originalStartUtc, zone)) }.minOrNull()
    return ArrivalReviewTimes(instant(scheduled), firstWork, instant(departure))
}

@Composable
internal fun ArrivalReviewContext(times: ArrivalReviewTimes, zone: ZoneId, missing: Boolean) {
    val formatter = DateTimeFormatter.ofPattern("d MMM · HH:mm", androidx.compose.ui.platform.LocalLocale.current.platformLocale)
        .withZone(zone)
    if (missing) FlightReviewIntro(stringResource(R.string.review_missing_arrival),
        stringResource(R.string.review_missing_arrival_hint), Icons.Outlined.FlightLand)
    val rows = listOfNotNull(
        times.scheduled?.let { R.string.adhoc_scheduled_arrival to it },
        times.firstWork?.let { R.string.review_first_work to it },
        times.departure?.let { R.string.operations_actual_departure to it },
    )
    if (rows.isNotEmpty()) FlightFormFieldGroup {
        rows.forEachIndexed { index, (label, time) ->
            if (index > 0) FlightFormDivider()
            ActualValueRow(stringResource(label), formatter.format(time))
        }
    }
    val from = times.earliest
    val until = times.latest
    if (from != null && until != null) {
        Text(if (until < from) stringResource(R.string.review_work_outside_arrival)
            else stringResource(R.string.review_ata_range, formatter.format(from), formatter.format(until)),
            Modifier.padding(horizontal = 5.dp), fontSize = 12.sp, lineHeight = 17.sp,
            color = if (until < from) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

internal fun reviewActualTime(label: String, online: String?, yours: String?, zone: ZoneId): ReviewDifference {
    fun local(value: String?) = value?.let { runCatching { parseFlightInstant(it).atZone(zone) }.getOrNull() }
    val before = local(online)
    val after = local(yours)
    val pattern = buildString {
        if (before != null && after != null && before.toLocalDate() != after.toLocalDate()) {
            append(if (before.year == after.year) "d MMM · " else "d MMM yyyy · ")
        }
        append(if (before?.second != after?.second && before != null && after != null) "HH:mm:ss" else "HH:mm")
        if (before != null && after != null && before.offset != after.offset) append(" XXX")
    }
    val format = DateTimeFormatter.ofPattern(pattern)
    return ReviewDifference(label, before?.format(format), after?.format(format))
}

@Composable
internal fun reviewAttribution(name: String?, at: String?, zone: ZoneId, updated: Boolean): String {
    if (name.isNullOrBlank()) return stringResource(R.string.review_compare)
    return listOfNotNull(stringResource(if (updated) R.string.review_updated_by else R.string.review_created_by, name),
        reviewTime(at, zone, true)).joinToString(" · ")
}

@Composable
internal fun FlightReviewIntro(title: String, description: String, icon: ImageVector,
    tone: ReviewTone = ReviewTone.Warning, badge: @Composable () -> Unit = {}) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 2.dp, vertical = 5.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(11.dp)) {
        Box(Modifier.size(38.dp).background(tone.fill(), RoundedCornerShape(13.dp)), contentAlignment = Alignment.Center) {
            Icon(icon, null, Modifier.size(21.dp), tint = tone.tint())
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, Modifier.semantics { heading() }, fontSize = 15.sp, lineHeight = 20.sp,
                fontWeight = FontWeight.SemiBold, letterSpacing = (-0.24).sp)
            if (description.isNotBlank()) Text(description, fontSize = 12.sp, lineHeight = 17.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        badge()
    }
}

@Composable
internal fun FlightReviewStrip(title: String, description: String, tone: ReviewTone = ReviewTone.Warning,
    icon: ImageVector? = null, onDismiss: (() -> Unit)? = null, action: (@Composable () -> Unit)? = null) {
    val symbol = icon ?: when (tone) {
        ReviewTone.Success -> Icons.Outlined.CheckCircleOutline
        ReviewTone.Info -> Icons.Outlined.Info
        ReviewTone.Neutral -> Icons.Outlined.Layers
        ReviewTone.Warning -> Icons.Outlined.CloudOff
        ReviewTone.Danger -> Icons.Outlined.WarningAmber
    }
    Row(Modifier.fillMaxWidth().background(tone.fill(), RoundedCornerShape(14.dp))
        .padding(start = 12.dp, top = 12.dp, end = if (onDismiss == null) 12.dp else 4.dp, bottom = 12.dp)
        .semantics { liveRegion = LiveRegionMode.Polite },
        horizontalArrangement = Arrangement.spacedBy(9.dp),
        verticalAlignment = if (action == null) Alignment.CenterVertically else Alignment.Top) {
        Icon(symbol, null, Modifier.size(18.dp), tint = tone.tint())
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, color = if (tone == ReviewTone.Neutral) MaterialTheme.colorScheme.onSurface else tone.tint(),
                fontSize = 14.sp, lineHeight = 19.sp, fontWeight = FontWeight.SemiBold)
            if (description.isNotBlank()) Text(description, color = if (tone == ReviewTone.Neutral)
                MaterialTheme.colorScheme.onSurfaceVariant else tone.tint(), fontSize = 12.sp, lineHeight = 17.sp)
            action?.invoke()
        }
        if (onDismiss != null) IconButton(onClick = onDismiss, modifier = Modifier.size(48.dp)) {
            Box(Modifier.size(28.dp).background(tone.tint().copy(alpha = .1f), CircleShape),
                contentAlignment = Alignment.Center) {
                Icon(Icons.Outlined.Close, stringResource(R.string.notice_dismiss), Modifier.size(18.dp), tint = tone.tint())
            }
        }
    }
}

@Composable
internal fun FlightReviewConnection(connected: Boolean, cached: Boolean, hasPublishedTarget: Boolean, editable: Boolean) {
    // Reconnecting does not replace the record being compared while the editor is open.
    if (connected && !cached) return
    val message = when {
        !connected && editable -> R.string.review_offline_save_hint
        hasPublishedTarget -> R.string.review_offline_cached
        else -> R.string.review_offline_missing
    }
    ConnectionNotice(stringResource(message), offline = !connected)
}

@Composable
internal fun FlightReviewDiscarded(hasOnline: Boolean) = FlightReviewStrip(stringResource(R.string.review_discarded),
    stringResource(if (hasOnline) R.string.review_discard_restored else R.string.review_discard_empty), ReviewTone.Success)

@Composable
internal fun FlightReviewLocalHeading(savedAt: String?, zone: ZoneId, changed: Boolean,
    readOnly: Boolean = false, discarded: Boolean = false) {
    val caption = when {
        discarded -> null
        readOnly -> stringResource(R.string.review_read_only)
        changed -> stringResource(R.string.review_unsaved)
        else -> reviewTime(savedAt, zone)?.let { stringResource(R.string.review_saved_time, it) }
    }
    Row(Modifier.fillMaxWidth().padding(start = 5.dp, end = 5.dp, top = 5.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(when {
            discarded -> R.string.review_record_details
            readOnly -> R.string.review_saved_details
            else -> R.string.review_your_version
        }), Modifier.weight(1f).semantics { heading() }, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, lineHeight = 21.sp)
        if (caption != null) Text(caption, color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp, lineHeight = 17.sp)
    }
}

/** Compare what is actually staged in the editor. Nothing here modifies the stored review sources. */
internal class ReviewDifference(
    val label: String, val online: String?, val yours: String?,
    val onlineSignature: ByteArray? = null, val yourSignature: ByteArray? = null, val yourInk: String? = null,
) {
    val changed: Boolean get() = online.orEmpty() != yours.orEmpty() || !yourInk.isNullOrBlank() ||
        !onlineSignature.contentEquals(yourSignature)
}

@Composable
internal fun FlightReviewComparison(changes: List<ReviewDifference>, cached: Boolean, onlineContent: @Composable () -> Unit) {
    val differences = changes.filter { it.changed }
    var expanded by rememberSaveable { mutableStateOf(false) }
    val rotation by animateFloatAsState(if (expanded) 180f else 0f, tween(200), label = "Online record")
    Column(Modifier.fillMaxWidth()) {
        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(FlightFormGroupColor)
            .animateContentSize(tween(180))) {
            if (differences.isEmpty()) FlightReviewStrip(stringResource(R.string.review_same), "", ReviewTone.Success)
            else {
                ReviewComparisonRow(if (differences.size == 1) stringResource(R.string.review_change)
                    else stringResource(R.string.review_changes, differences.size),
                    stringResource(if (cached) R.string.review_last_sync else R.string.review_online),
                    stringResource(R.string.review_yours))
                for (item in differences) {
                    HorizontalDivider(thickness = 0.6.dp, color = MaterialTheme.colorScheme.outlineVariant)
                    ReviewComparisonRow(item.label, item.online, item.yours, item)
                }
            }
        }
        val action = stringResource(if (cached) R.string.review_full_cached else R.string.review_full_online)
        Row(Modifier.fillMaxWidth().heightIn(min = 46.dp).clip(RoundedCornerShape(12.dp))
            .clickable(onClickLabel = action) { expanded = !expanded }.padding(horizontal = 9.dp),
            horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
            val tint = MaterialTheme.colorScheme.primary
            Icon(Icons.Outlined.Cloud, null, Modifier.size(16.dp), tint = tint)
            Text(action, Modifier.weight(1f), fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.Medium, color = tint)
            Icon(Icons.Outlined.ExpandMore, null, Modifier.size(18.dp).rotate(rotation), tint = tint)
        }
        AnimatedVisibility(expanded) {
            Column(Modifier.fillMaxWidth().padding(bottom = 8.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) { onlineContent() }
        }
    }
}

@Composable
private fun ReviewComparisonRow(label: String, online: String?, yours: String?, entry: ReviewDifference? = null) {
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    val header = entry == null
    Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(0.96f).padding(start = 11.dp, end = 5.dp, top = 10.dp, bottom = 10.dp),
            fontSize = 12.sp, lineHeight = 17.sp, color = muted,
            fontWeight = if (header) FontWeight.SemiBold else FontWeight.Normal)
        for (local in listOf(false, true)) {
            val value = if (local) yours else online
            val ink = if (local) entry?.yourInk else null
            val bytes = if (local) entry?.yourSignature else entry?.onlineSignature
            val bitmap = rememberSignatureBitmap(bytes)
            val color = if (header) { if (local) ReviewTone.Info.tint() else muted } else MaterialTheme.colorScheme.onSurface
            Row(Modifier.weight(if (local) 1.12f else 1f).fillMaxHeight()
                .then(if (local) Modifier.background(ReviewTone.Info.fill()) else Modifier)
                .padding(horizontal = 6.dp, vertical = 9.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                if (header) Icon(if (local) Icons.Outlined.PhoneAndroid else Icons.Outlined.Cloud, null, Modifier.size(14.dp), tint = color)
                when {
                    !ink.isNullOrBlank() -> ReviewSignatureInk(ink, Modifier.fillMaxWidth().height(35.dp))
                    bitmap != null -> Image(bitmap, value, Modifier.fillMaxWidth().height(35.dp).background(Color.White, RoundedCornerShape(5.dp)))
                    else -> Text(value?.takeIf { it.isNotBlank() } ?: "—", fontSize = if (header) 12.sp else 13.sp,
                        lineHeight = 17.sp, color = color, maxLines = if (header) 2 else 3, overflow = TextOverflow.Ellipsis,
                        fontWeight = if (header || local) FontWeight.SemiBold else FontWeight.Normal)
                }
            }
        }
    }
}

@Composable
internal fun FlightReviewRow(title: String, onReview: () -> Unit, modifier: Modifier = Modifier) {
    val tint = ReviewTone.Danger.tint()
    Row(modifier.fillMaxWidth().heightIn(min = 48.dp).clip(RoundedCornerShape(13.dp))
        .background(ReviewTone.Danger.fill()).clickable(onClick = onReview).padding(horizontal = 12.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(Icons.Outlined.WarningAmber, null, Modifier.size(16.dp), tint = tint)
        Text(title, Modifier.weight(1f), fontSize = 13.sp, lineHeight = 17.sp, color = tint)
        Text(stringResource(R.string.review_action), fontSize = 13.sp, lineHeight = 17.sp, color = tint, fontWeight = FontWeight.SemiBold)
        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(17.dp), tint = tint)
    }
}

@Composable
internal fun FlightFailedSubmissionNote(onReview: () -> Unit, modifier: Modifier = Modifier) =
    FlightReviewRow(stringResource(R.string.flight_card_needs_review), onReview, modifier)
