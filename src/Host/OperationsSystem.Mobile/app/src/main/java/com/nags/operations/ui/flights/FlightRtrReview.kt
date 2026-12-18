package com.nags.operations.ui.flights

import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.PhoneAndroid
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.platform.LocalLocale
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightReturnToRampRecord
import com.nags.operations.data.db.entities.FlightReturnToRampPendingEntity
import com.nags.operations.ui.components.customerDisplayName
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

@Composable
internal fun FlightRtrReviewLoading(sequence: Int, failure: String?) {
    if (failure == null) {
        Column(Modifier.fillMaxWidth().padding(vertical = 35.dp), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp)) {
            CircularProgressIndicator(Modifier.size(26.dp), strokeWidth = 2.dp)
            Text(stringResource(R.string.rtr_review_loading, sequence), fontSize = 13.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    } else {
        FlightReviewIntro(stringResource(R.string.rtr_review_failed, sequence),
            stringResource(R.string.rtr_review_retry), Icons.Outlined.Sync, ReviewTone.Danger)
        Text(failure, Modifier.padding(horizontal = 6.dp), color = MaterialTheme.colorScheme.onSurfaceVariant,
            style = MaterialTheme.typography.bodySmall)
    }
}

@Composable
internal fun FlightRtrReviewSummary(
    flight: FlightDetail, online: FlightReturnToRampRecord?, draft: FlightRtrDraft,
    catalogs: FlightOperationsCatalogs, zone: ZoneId, cached: Boolean, readOnly: Boolean,
    pending: FlightReturnToRampPendingEntity, onlineSignature: ByteArray?, savedSignature: ByteArray?,
    onlineContent: @Composable (FlightReturnToRampRecord) -> Unit,
) {
    if (cached) FlightReviewOffline(online != null)
    val status = if (draft.departure.start.isBlank()) FlightSequenceStatus.Open else FlightSequenceStatus.Closed
    when {
        pending.attemptInputJson != null -> FlightReviewIntro(stringResource(R.string.review_unconfirmed),
            stringResource(R.string.review_rtr_locked), Icons.Outlined.Lock, ReviewTone.Danger) { SequenceStatusLabel(status) }
        readOnly -> FlightReviewIntro(stringResource(R.string.rtr_review_locked, draft.sequence),
            stringResource(R.string.review_no_edit_hint), Icons.Outlined.Lock, ReviewTone.Danger) { SequenceStatusLabel(status) }
        online == null -> FlightReviewIntro(stringResource(R.string.review_no_online),
            stringResource(R.string.review_check_details), Icons.Outlined.PhoneAndroid, ReviewTone.Info) { SequenceStatusLabel(status) }
        else -> {
            val updated = online.updatedAtUtc != null
            val actor = if (updated) online.updatedByDisplayName else online.createdByDisplayName ?: online.receivedByFullName
            val by = actor?.let { flightAttributionName(it, if (updated) online.updatedByUserId else online.createdByUserId) }
            FlightReviewIntro(stringResource(if (pending.status == "conflict") R.string.rtr_review_changed
                else R.string.rtr_review_not_synced, draft.sequence),
                reviewAttribution(by, online.updatedAtUtc ?: online.createdAtUtc, zone, updated),
                Icons.AutoMirrored.Outlined.Undo) { SequenceStatusLabel(status) }
        }
    }
    val reason = pending.error?.takeIf { it.isNotBlank() }
    val showReason = online == null || pending.status != "conflict"
    if (showReason) reason?.let {
        Text(it, Modifier.padding(horizontal = 6.dp), color = MaterialTheme.colorScheme.onSurfaceVariant,
            style = MaterialTheme.typography.bodySmall)
    }
    if (online != null) {
        val before = remember(online, catalogs, zone) { online.rtrDraft(catalogs, zone) }
        val locale = LocalLocale.current.platformLocale
        val resources = LocalResources.current
        val changes = remember(before, draft, flight.currentStaffMemberId, online.hasSignature,
            onlineSignature, savedSignature, locale, resources) {
            rtrReviewDifferences(before, draft, flight.currentStaffMemberId, online.hasSignature,
                onlineSignature, savedSignature, locale, resources::getString)
        }
        FlightReviewComparison(changes, cached) {
            if (!showReason && reason != null) Text(reason, Modifier.padding(horizontal = 6.dp),
                color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
            onlineContent(online)
        }
    }
}

/** Compare the staged, merged return. Unchanged online values and downloaded media are not local edits. */
internal fun rtrReviewDifferences(
    before: FlightRtrDraft, draft: FlightRtrDraft, currentStaffId: String?,
    signed: Boolean, onlineSignature: ByteArray?, savedSignature: ByteArray?,
    locale: Locale, label: (Int) -> String,
): List<ReviewDifference> {
    val changes = mutableListOf<ReviewDifference>()
    // Drafts already hold station-local time, including the original precision when a picker was untouched.
    fun local(time: String) = runCatching { LocalDateTime.parse(time) }.getOrNull()
    fun actual(name: Int, published: FlightWorkPeriod, edited: FlightWorkPeriod) {
        if (published.start == edited.start) return
        val original = local(published.start)
        val yours = local(edited.start)
        val dated = original != null && yours != null && original.toLocalDate() != yours.toLocalDate()
        val seconds = original != null && yours != null && original.second != yours.second
        val format = DateTimeFormatter.ofPattern((if (dated) "d MMM · " else "") + if (seconds) "HH:mm:ss" else "HH:mm", locale)
        changes += ReviewDifference(label(name), original?.format(format), yours?.format(format))
    }
    actual(R.string.operations_arrival, before.arrival, draft.arrival)
    actual(R.string.operations_departure, before.departure, draft.departure)
    val original = before.work
    val edited = draft.work
    changes += ReviewDifference(label(R.string.work_services), original.services.size.toString(), edited.services.size.toString())
    changes += ReviewDifference(label(R.string.card_tasks), original.tasks.size.toString(), edited.tasks.size.toString())

    val signatureRemoved = draft.removeSignature || draft.departure.start.isBlank()
    val redrawn = !signatureRemoved && draft.signature.isNotBlank()
    val replacement = savedSignature?.takeIf { !signatureRemoved && !redrawn }
    if (signed && signatureRemoved || redrawn || replacement != null && !replacement.contentEquals(onlineSignature)) {
        changes += ReviewDifference(label(R.string.review_signature),
            label(R.string.actual_signed).takeIf { signed },
            label(R.string.rtr_review_new_signature).takeUnless { signatureRemoved },
            onlineSignature, replacement, yourInk = draft.signature.takeIf { redrawn })
    }
    changes += ReviewDifference(label(R.string.rtr_review_arrival_note), before.arrivalRemarks, draft.arrivalRemarks)
    changes += ReviewDifference(label(R.string.rtr_review_departure_note), before.departureRemarks, draft.departureRemarks)
    fun taskNumber(index: Int) = label(R.string.work_task_number).format(locale, index + 1)
    if (original.services.size + original.tasks.size == edited.services.size + edited.tasks.size) {
        val clock = DateTimeFormatter.ofPattern("HH:mm", locale)
        fun range(period: FlightWorkPeriod) = (local(period.start)?.format(clock) ?: "—") +
            " – " + (local(period.end)?.format(clock) ?: label(R.string.work_submitted_active))
        fun workList(work: FlightWorkDrafts): String = buildList {
            work.services.sortedBy { it.id }.forEach { add(customerDisplayName(it.serviceName) + " · " + range(it.period)) }
            work.tasks.sortedBy { it.id }.forEachIndexed { index, item ->
                add(reviewTaskName(item, taskNumber(index)) + " · " + range(item.period))
            }
        }.joinToString(", ")
        changes += ReviewDifference(label(R.string.sheet_work_title), workList(original), workList(edited))
    }
    // A staff reassignment, changed attachment or resource can leave the work summary identical.
    edited.services.forEach { item ->
        original.services.firstOrNull { it.id == item.id && it.period.sameTimes(item.period) && it.serviceId == item.serviceId }?.let { saved ->
            val details = workReviewDifferences(FlightWorkDrafts(services = listOf(saved)),
                FlightWorkDrafts(services = listOf(item)), currentStaffId, locale, label)
            changes += details.map { ReviewDifference(customerDisplayName(item.serviceName) + " · " + it.label, it.online, it.yours) }
        }
    }
    edited.tasks.forEachIndexed { index, item ->
        original.tasks.firstOrNull { it.id == item.id && it.period.sameTimes(item.period) && it.ataChapterId == item.ataChapterId }?.let { saved ->
            val details = workReviewDifferences(FlightWorkDrafts(tasks = listOf(saved)),
                FlightWorkDrafts(tasks = listOf(item)), currentStaffId, locale, label)
            changes += details.map { ReviewDifference(taskNumber(index) + " · " + it.label, it.online, it.yours) }
        }
    }
    return changes.filter { it.changed }
}

private fun FlightWorkPeriod.sameTimes(other: FlightWorkPeriod) = start == other.start && end == other.end

private fun reviewTaskName(item: FlightTaskDraft, fallback: String): String {
    val name = listOf(item.ataChapterCode, customerDisplayName(item.ataChapterTitle))
        .filter(String::isNotBlank).joinToString(" · ")
    return name.ifBlank { fallback }
}

/** Keep normal item editors and add pickers, but let each row unfold inside this return's review. */
@Composable
internal fun FlightRtrReviewWork(
    work: FlightWorkDrafts, flight: FlightDetail, catalogs: FlightOperationsCatalogs,
    zone: ZoneId, bounds: FlightWorkTimeBounds, enabled: Boolean, errors: Map<String, Map<String, Int>>,
    onChange: (FlightWorkDrafts) -> Unit,
) {
    val year = LocalDate.now(zone).year
    val employee = defaultServiceEmployee(flight, catalogs)
    var added by rememberSaveable { mutableStateOf<String?>(null) }
    fun changeServices(edit: (List<FlightServiceDraft>) -> List<FlightServiceDraft>) {
        val next = edit(work.services)
        if (next.size > work.services.size) added = next.last().id
        onChange(work.copy(services = next))
    }
    fun changeTasks(edit: (List<FlightTaskDraft>) -> List<FlightTaskDraft>) {
        val next = edit(work.tasks)
        if (next.size > work.tasks.size) added = next.last().id
        onChange(work.copy(tasks = next))
    }
    Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
        FlightFormSectionTitle(stringResource(R.string.work_services_count, work.services.size))
        work.services.forEach { item -> key(item.id) {
            RtrReviewEntry(customerDisplayName(item.serviceName), stringResource(R.string.sheet_work_service),
                item.period, added == item.id, item.id in errors) {
                FlightServiceSection(listOf(item), catalogs, year, zone, ::changeServices, enabled = enabled,
                    defaultEmployee = employee, errors = errors, timeBounds = bounds, showHeading = false, showAdd = false)
            }
        } }
        FlightServiceSection(emptyList(), catalogs, year, zone, ::changeServices, enabled = enabled,
            defaultEmployee = employee, timeBounds = bounds, showHeading = false, countOffset = work.services.size)
    }
    Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
        FlightFormSectionTitle(stringResource(R.string.work_tasks_count, work.tasks.size))
        work.tasks.forEachIndexed { index, item -> key(item.id) {
            val type = stringResource(when (item.taskType) {
                "Major" -> R.string.sheet_work_major_task
                "Minor" -> R.string.sheet_work_minor_task
                else -> R.string.work_task
            })
            val name = reviewTaskName(item, stringResource(R.string.work_task_number, index + 1))
            RtrReviewEntry(name, type, item.period, added == item.id, item.id in errors) {
                FlightTaskSection(listOf(item), catalogs, year, zone, ::changeTasks, enabled = enabled,
                    defaultEmployee = employee, errors = errors, timeBounds = bounds, showHeading = false,
                    showAdd = false, countOffset = index)
            }
        } }
        FlightTaskSection(emptyList(), catalogs, year, zone, ::changeTasks, enabled = enabled,
            defaultEmployee = employee, timeBounds = bounds, showHeading = false, countOffset = work.tasks.size)
    }
}

@Composable
private fun RtrReviewEntry(name: String, type: String, period: FlightWorkPeriod, initiallyOpen: Boolean,
    invalid: Boolean, editor: @Composable () -> Unit) {
    var expanded by rememberSaveable { mutableStateOf(initiallyOpen) }
    // Place the invalid field in the validation registry before revealFirstError runs.
    val open = expanded || invalid
    if (invalid && !expanded) SideEffect { expanded = true }
    val rotation by animateFloatAsState(if (open) 180f else 0f, tween(200), label = "Return work disclosure")
    val state = stringResource(if (open) R.string.flights_section_expanded else R.string.flights_section_collapsed)
    val session = LocalFlightMediaSession.current
    Column(Modifier.animateContentSize(tween(200))) {
        FlightFormFieldGroup {
            FlightFormFieldSurface(onClick = { if (!open || !session.hasActiveRecording) expanded = !open },
                enabled = !invalid, modifier = Modifier.fillMaxWidth().semantics { stateDescription = state }) {
                Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 11.dp),
                    horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                        Text(name.ifBlank { type }, fontSize = 14.sp, lineHeight = 19.sp, fontWeight = FontWeight.SemiBold)
                        Text(periodCaption(type, period), fontSize = 12.sp, lineHeight = 17.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    PeriodBadge(active = period.end.isBlank())
                    Icon(Icons.Outlined.ExpandMore, null, Modifier.size(17.dp).rotate(rotation),
                        tint = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            if (open) {
                FlightFormDivider()
                editor()
            }
        }
    }
}
