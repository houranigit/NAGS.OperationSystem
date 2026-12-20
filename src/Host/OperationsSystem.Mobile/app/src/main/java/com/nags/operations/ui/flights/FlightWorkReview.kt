package com.nags.operations.ui.flights

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Assignment
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.Build
import androidx.compose.material.icons.outlined.CheckCircleOutline
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.PhoneAndroid
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalLocale
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource
import com.nags.operations.R
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind
import com.nags.operations.ui.components.customerDisplayName
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

internal enum class WorkReviewAction { Save, Delete, UndoDeletion, UseRecordedEnd, Back, Done }

/** A locked field can only adopt its recorded value by explicit user action. */
internal fun FlightWorkDrafts.withRecordedEnd(online: FlightWorkDrafts): FlightWorkDrafts {
    fun FlightWorkPeriod.withEnd(recorded: FlightWorkPeriod) =
        copy(end = recorded.end, originalEndUtc = recorded.originalEndUtc)

    fun periods(items: List<FlightEmployeeDraft>, saved: List<FlightEmployeeDraft>) = items.map { person ->
        val match = saved.firstOrNull { it.id == person.id && it.employeeId == person.employeeId }
        if (match == null || match.period.end.isBlank()) person
        else person.copy(period = person.period.withEnd(match.period))
    }

    return copy(services = services.map { item ->
        val record = online.services.single { it.id == item.id }
        item.copy(period = item.period.withEnd(record.period), employees = periods(item.employees, record.employees))
    }, tasks = tasks.map { item ->
        val record = online.tasks.single { it.id == item.id }
        item.copy(period = item.period.withEnd(record.period), employees = periods(item.employees, record.employees))
    })
}

private fun FlightTaskDraft.chapter() =
    listOf(ataChapterCode, customerDisplayName(ataChapterTitle)).filter(String::isNotBlank).joinToString(" · ")

@Composable
internal fun FlightWorkDrafts.reviewName(taskNumber: Int): String {
    val service = services.singleOrNull()
    return if (service != null) customerDisplayName(service.serviceName).ifBlank { stringResource(R.string.sheet_work_service) }
    else tasks.singleOrNull()?.chapter().orEmpty().ifBlank { stringResource(R.string.work_task_number, taskNumber) }
}

@Composable
internal fun workReviewDifferences(online: FlightWorkDrafts, yours: FlightWorkDrafts, currentStaffId: String?): List<ReviewDifference> {
    val resources = LocalResources.current
    val locale = LocalLocale.current.platformLocale
    return remember(online, yours, currentStaffId, locale, resources) {
        workReviewDifferences(online, yours, currentStaffId, locale, resources::getString)
    }
}

/** Draft dates already use the flight station's zone. Never compare private preview URIs or display-only names. */
internal fun workReviewDifferences(
    online: FlightWorkDrafts,
    yours: FlightWorkDrafts,
    currentStaffId: String?,
    locale: Locale,
    label: (Int) -> String,
): List<ReviewDifference> = buildList {
    val a = online.services.singleOrNull()
    val b = yours.services.singleOrNull()
    val first = online.tasks.singleOrNull()
    val second = yours.tasks.singleOrNull()
    fun field(name: String, before: String?, after: String?) {
        val left = before?.trim()?.takeIf(String::isNotEmpty)
        val right = after?.trim()?.takeIf(String::isNotEmpty)
        if (left != right) add(ReviewDifference(name, left, right))
    }
    val clock = DateTimeFormatter.ofPattern("HH:mm", locale)
    val stamp = DateTimeFormatter.ofPattern("d MMM · HH:mm", locale)
    fun local(time: String) = runCatching { LocalDateTime.parse(time) }.getOrNull()
    fun times(name: String, before: String, after: String) {
        if (before == after) return
        val start = local(before)
        val end = local(after)
        val dated = start != null && end != null && start.toLocalDate() != end.toLocalDate()
        val seconds = start != null && end != null && start.second != end.second
        val format = if (seconds) DateTimeFormatter.ofPattern(if (dated) "d MMM · HH:mm:ss" else "HH:mm:ss", locale)
            else if (dated) stamp else clock
        field(name, start?.format(format), end?.format(format))
    }
    fun taskType(task: FlightTaskDraft) = when (task.taskType) {
        "Major" -> label(R.string.sheet_work_major_task)
        "Minor" -> label(R.string.sheet_work_minor_task)
        else -> null
    }
    if (a != null && b != null) {
        if (a.serviceId != b.serviceId) field(label(R.string.sheet_work_service),
            customerDisplayName(a.serviceName), customerDisplayName(b.serviceName))
    } else if (first != null && second != null) {
        field(label(R.string.work_task_type), taskType(first), taskType(second))
        if (first.ataChapterId != second.ataChapterId) field(label(R.string.work_review_chapter), first.chapter(), second.chapter())
    } else return@buildList
    val before = a?.period ?: checkNotNull(first).period
    val after = b?.period ?: checkNotNull(second).period
    times(label(R.string.work_start), before.start, after.start)
    times(label(R.string.work_end), before.end, after.end)
    field(label(R.string.work_customer_reference), a?.reference ?: first?.reference, b?.reference ?: second?.reference)
    field(label(R.string.work_tlb), a?.tlb ?: first?.tlb, b?.tlb ?: second?.tlb)

    fun name(person: FlightEmployeeDraft) =
        if (person.employeeId.isNotBlank() && person.employeeId.equals(currentStaffId, true)) label(R.string.flight_actuals_you)
        else customerDisplayName(person.employeeName).ifBlank { label(R.string.work_review_staff) }
    val oldStaff = a?.employees ?: first?.employees.orEmpty()
    val newStaff = b?.employees ?: second?.employees.orEmpty()
    if (oldStaff.map { it.employeeId } != newStaff.map { it.employeeId }) {
        field(label(R.string.work_review_staff), oldStaff.joinToString { name(it) }, newStaff.joinToString { name(it) })
    }
    // The same employee can work multiple separate shifts. Match the period, not the first occurrence of a name.
    val oldById = oldStaff.associateBy { it.id }
    val shifts = newStaff.groupingBy { it.employeeId }.eachCount()
    val seen = mutableMapOf<String, Int>()
    for (person in newStaff) {
        val number = seen.getOrDefault(person.employeeId, 0) + 1
        seen[person.employeeId] = number
        val original = oldById[person.id]?.takeIf { it.employeeId == person.employeeId } ?: continue
        val who = if (shifts[person.employeeId] == 1) name(person) else "${name(person)} #$number"
        if (person.period.start != after.start || original.period.start != before.start)
            times("$who · ${label(R.string.work_start)}", original.period.start, person.period.start)
        if (person.period.end != after.end || original.period.end != before.end)
            times("$who · ${label(R.string.work_end)}", original.period.end, person.period.end)
        field("$who · ${label(R.string.work_review_note)}", original.remarks, person.remarks)
    }
    if (first != null && second != null) {
        fun usages(items: List<FlightResourceDraft>) = items.joinToString { resource ->
            val range = resource.quantity.ifBlank {
                val start = local(resource.period.start)
                val end = local(resource.period.end)
                val format = if (end != null && end.toLocalDate() != start?.toLocalDate()) stamp else clock
                "${start?.format(format) ?: "—"} – ${end?.format(format) ?: label(R.string.detail_active)}"
            }
            listOf(resource.resourceName, range, resource.remarks.trim()).filter(String::isNotBlank).joinToString(" · ")
        }
        field(label(R.string.catalog_tools), usages(first.tools), usages(second.tools))
        field(label(R.string.catalog_materials), usages(first.materials), usages(second.materials))
        field(label(R.string.catalog_general_supports), usages(first.generalSupports), usages(second.generalSupports))
    }
    fun files(value: List<FlightAttachmentDraft>) = value.joinToString { it.name }
    field(label(R.string.work_review_files), files(a?.attachments ?: first?.attachments.orEmpty()),
        files(b?.attachments ?: second?.attachments.orEmpty()))
    field(label(R.string.flight_form_remarks), a?.remarks ?: first?.remarks, b?.remarks ?: second?.remarks)
}

@Composable
internal fun FlightWorkReviewIntro(
    name: String, service: Boolean, active: Boolean, action: WorkReviewAction,
    metadata: FlightWorkRecordMetadata?, zone: ZoneId, missing: Boolean, completionOnly: Boolean,
    restored: Boolean, keptEnd: Boolean, rejectedReason: String?,
) {
    val badge: @Composable () -> Unit = { PeriodBadge(active) }
    when {
        action == WorkReviewAction.Back -> FlightReviewIntro(
            stringResource(if (missing) R.string.work_review_missing else R.string.review_no_edit),
            stringResource(R.string.review_no_edit_hint), Icons.Outlined.Lock, ReviewTone.Danger)
        action == WorkReviewAction.UndoDeletion -> FlightReviewIntro(stringResource(R.string.work_review_delete_blocked),
            stringResource(R.string.work_review_delete_blocked_hint), Icons.Outlined.Lock, ReviewTone.Danger)
        action == WorkReviewAction.Delete -> FlightReviewIntro(stringResource(R.string.work_review_delete_title, name),
            stringResource(if (service) R.string.work_review_delete_service_hint else R.string.work_review_delete_task_hint),
            Icons.Outlined.DeleteOutline)
        action == WorkReviewAction.UseRecordedEnd -> FlightReviewIntro(stringResource(R.string.work_review_changed_end),
            stringResource(R.string.work_review_changed_end_hint), Icons.Outlined.Schedule, badge = badge)
        keptEnd -> FlightReviewIntro(stringResource(R.string.work_review_kept_end),
            stringResource(R.string.work_review_kept_end_hint), Icons.Outlined.CheckCircleOutline, ReviewTone.Info, badge)
        completionOnly -> FlightReviewIntro(stringResource(R.string.work_review_end_only),
            stringResource(R.string.work_review_end_only_hint), Icons.Outlined.Schedule, badge = badge)
        restored -> FlightReviewIntro(stringResource(R.string.work_review_restored),
            stringResource(R.string.work_review_restored_hint), Icons.AutoMirrored.Outlined.Undo, ReviewTone.Info, badge)
        rejectedReason != null -> FlightReviewIntro(name, rejectedReason, Icons.Outlined.WarningAmber, badge = badge)
        metadata == null -> FlightReviewIntro(stringResource(R.string.review_no_online),
            stringResource(R.string.review_check_details), Icons.Outlined.PhoneAndroid, ReviewTone.Info, badge)
        else -> {
            val updated = !metadata.updatedAtUtc.isNullOrBlank()
            val actor = if (updated) metadata.updatedByDisplayName else metadata.createdByDisplayName
            val userId = if (updated) metadata.updatedByUserId else metadata.createdByUserId
            val at = if (updated) metadata.updatedAtUtc else metadata.createdAtUtc
            val attribution = reviewAttribution(actor?.let { flightAttributionName(it, userId) }, at, zone, updated)
            FlightReviewIntro(name, attribution, if (service) Icons.Outlined.Build else Icons.AutoMirrored.Outlined.Assignment,
                badge = badge)
        }
    }
}

/** Reuse the same day, employee, resource and attachment presentation without offering edit controls. */
@Composable
internal fun WorkReviewReadOnlyCard(
    draft: FlightWorkDrafts,
    metadata: FlightWorkRecordMetadata?,
    snapshot: FlightWorkUpdateSnapshot,
    catalogs: FlightOperationsCatalogs,
    zone: ZoneId,
) {
    val service = draft.services.singleOrNull()
    val task = draft.tasks.singleOrNull()
    val files = service?.attachments ?: task?.attachments.orEmpty()
    val media = rememberFlightComposerMedia(files) { }
    media.error?.let { InlineNotice(it, kind = InlineNoticeKind.Error) }
    val details = metadata ?: FlightWorkRecordMetadata(null, null, null, published = false, queued = false,
        pendingStatus = null, savedAtUtc = null)
    val staff = catalogs.stationStaff
    val current = snapshot.flight.currentStaffMemberId
    if (service != null) FlightSubmittedServiceCard(service, details, zone, initiallyExpanded = true,
        staff = staff, currentStaffId = current, attachmentContent = { FlightReadOnlyAttachmentRow(it, media) })
    if (task != null) FlightSubmittedTaskCard(task, snapshot.taskNumber, details, zone, initiallyExpanded = true,
        staff = staff, currentStaffId = current, attachmentContent = { FlightReadOnlyAttachmentRow(it, media) })
}
