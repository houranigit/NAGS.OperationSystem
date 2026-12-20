package com.nags.operations.ui.flights

import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.tween
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.InsertDriveFile
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.ExpandLess
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material.icons.outlined.Videocam
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalLocale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.data.StaffCatalogItem
import com.nags.operations.ui.components.customerDisplayName
import com.nags.operations.ui.theme.AccentBlue
import com.nags.operations.ui.util.parseInUserZone
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

/** Published or durably queued work; new and unstarted drafts retain their inline editor. */
@Composable
internal fun FlightSubmittedServiceCard(
    service: FlightServiceDraft,
    metadata: FlightWorkRecordMetadata,
    zone: ZoneId,
    modifier: Modifier = Modifier,
    onUpdate: (() -> Unit)? = null,
    onAttachment: ((FlightAttachmentDraft) -> Unit)? = null,
    attachmentContent: @Composable ((FlightAttachmentDraft) -> Unit)? = null,
    staff: List<StaffCatalogItem> = emptyList(),
    currentStaffId: String? = null,
    readOnlyReview: Boolean = false,
    initiallyExpanded: Boolean = false,
) {
    SubmittedWorkCard("service:${service.id}", customerDisplayName(service.serviceName).ifBlank { "—" },
        stringResource(R.string.sheet_work_service), service.period, service.reference, service.tlb, metadata, zone,
        isTask = false, onUpdate = onUpdate, modifier = modifier,
        readOnlyReview = readOnlyReview, initiallyExpanded = initiallyExpanded) {
        SubmittedWorkDetails(service.employees, staff, currentStaffId, service.period,
            service.remarks, service.attachments, onAttachment, attachmentContent)
    }
}

@Composable
internal fun FlightSubmittedTaskCard(
    task: FlightTaskDraft,
    taskNumber: Int,
    metadata: FlightWorkRecordMetadata,
    zone: ZoneId,
    modifier: Modifier = Modifier,
    onUpdate: (() -> Unit)? = null,
    onAttachment: ((FlightAttachmentDraft) -> Unit)? = null,
    attachmentContent: @Composable ((FlightAttachmentDraft) -> Unit)? = null,
    staff: List<StaffCatalogItem> = emptyList(),
    currentStaffId: String? = null,
    readOnlyReview: Boolean = false,
    initiallyExpanded: Boolean = false,
) {
    val type = stringResource(when (task.taskType) {
        "Major" -> R.string.sheet_work_major_task
        "Minor" -> R.string.sheet_work_minor_task
        else -> R.string.work_task
    })
    val taskLabel = stringResource(R.string.work_task_number, taskNumber)
    val name = listOf(task.ataChapterCode, customerDisplayName(task.ataChapterTitle))
        .filter { it.isNotBlank() }.joinToString(" · ").ifBlank { taskLabel }
    SubmittedWorkCard("task:${task.id}", name, type, task.period, task.reference, task.tlb, metadata, zone,
        isTask = true, onUpdate = onUpdate, modifier = modifier,
        readOnlyReview = readOnlyReview, initiallyExpanded = initiallyExpanded) {
        SubmittedWorkDetails(task.employees, staff, currentStaffId, task.period,
            task.remarks, task.attachments, onAttachment, attachmentContent)
        // Resources in saved tasks sync with their parent and are edited through Update task.
        @Composable
        fun resources(kind: FlightWorkResourceKind, items: List<FlightResourceDraft>) {
            items.forEach { item ->
                FlightFormDivider()
                FlightSubmittedResourceCard(kind, item, metadata.syncStatus, onUpdate = null)
            }
        }
        resources(FlightWorkResourceKind.Tool, task.tools)
        resources(FlightWorkResourceKind.Material, task.materials)
        resources(FlightWorkResourceKind.GeneralSupport, task.generalSupports)
    }
}

@Composable
private fun SubmittedWorkCard(
    navigationKey: String,
    name: String,
    type: String,
    period: FlightWorkPeriod,
    reference: String,
    tlb: String,
    metadata: FlightWorkRecordMetadata,
    zone: ZoneId,
    isTask: Boolean,
    onUpdate: (() -> Unit)?,
    modifier: Modifier,
    readOnlyReview: Boolean,
    initiallyExpanded: Boolean,
    details: @Composable () -> Unit,
) {
    val failed = metadata.pendingStatus?.let { it != "pending" } == true
    val deleting = metadata.pendingOperation == "delete"
    val reviewLabel = if (failed && onUpdate != null) stringResource(when {
        deleting -> R.string.work_review_deletion_pending
        readOnlyReview -> R.string.work_review_read_only
        else -> R.string.flight_card_needs_review
    }) else null
    val update = stringResource(when {
        metadata.canCloseOnly && isTask -> R.string.flight_complete_task
        metadata.canCloseOnly -> R.string.flight_complete_service
        isTask -> R.string.work_form_update_task
        else -> R.string.work_form_update_service
    })
    SubmittedEntryCard(navigationKey, name, periodCaption(type, period), period.end.isBlank(),
        metadata.syncStatus, update.takeUnless { failed || deleting }, onUpdate, modifier,
        initiallyExpanded = initiallyExpanded, reviewLabel = reviewLabel, footer = { expanded ->
            if (failed && onUpdate != null) {
                // The card already owns the Review action. Keep the original attribution or the local save time.
                SubmittedWorkNote(metadata.copy(pendingStatus = null, pendingOperation = null), zone, isTask, null)
            } else if (expanded || deleting || failed) SubmittedWorkNote(metadata, zone, isTask, onUpdate.takeIf { deleting })
        }) {
        if (reference.isNotBlank()) {
            FlightFormDivider()
            ActualValueRow(stringResource(R.string.work_customer_reference), reference)
        }
        if (tlb.isNotBlank()) {
            FlightFormDivider()
            ActualValueRow(stringResource(R.string.work_tlb), tlb)
        }
        SubmittedPeriod(period)
        details()
    }
}

private val FlightWorkRecordMetadata.syncStatus: String?
    get() = if (queued) pendingStatus ?: "pending" else null

@Composable
internal fun periodCaption(type: String, period: FlightWorkPeriod): String {
    val locale = LocalLocale.current.platformLocale
    return "$type · ${submittedClock(period.start, locale)} → ${submittedClock(period.end, locale)}"
}

@Composable
private fun SubmittedPeriod(period: FlightWorkPeriod) {
    val stamp = DateTimeFormatter.ofPattern("d MMM yyyy · HH:mm", LocalLocale.current.platformLocale)
    FlightFormDivider()
    ActualValueRow(stringResource(R.string.work_start), submittedLocal(period.start)?.format(stamp) ?: "—")
    FlightFormDivider()
    ActualValueRow(stringResource(R.string.work_end), submittedLocal(period.end)?.format(stamp)
        ?: stringResource(if (period.start.isBlank()) R.string.work_form_set_time else R.string.work_submitted_active))
}

@Composable
internal fun FlightSubmittedResourceCard(kind: FlightWorkResourceKind, item: FlightResourceDraft,
    status: String?, onUpdate: (() -> Unit)?) {
    val type = stringResource(when (kind) {
        FlightWorkResourceKind.Tool -> R.string.work_resource_tool
        FlightWorkResourceKind.Material -> R.string.work_resource_material
        FlightWorkResourceKind.GeneralSupport -> R.string.catalog_general_supports
    })
    val quantity = item.quantity.ifBlank { "—" }
    val byQuantity = item.calculationType == 0 || item.calculationType == null && item.quantity.isNotBlank()
    val subtitle = if (byQuantity) "$type · ${stringResource(R.string.detail_quantity, quantity)}"
        else periodCaption(type, item.period)
    SubmittedEntryCard("resource:${kind.fieldKey}:${item.id}", item.resourceName.ifBlank { type },
        subtitle, item.activePeriod, status, kind.updateLabel(), onUpdate) {
        if (byQuantity) {
            FlightFormDivider()
            ActualValueRow(stringResource(R.string.work_quantity), quantity)
        }
        if (!byQuantity || taskResourceQuantityReviewRequired(item, item.calculationType)) SubmittedPeriod(item.period)
        ActualRemarksRow(item.remarks)
    }
}

@Composable
private fun SubmittedEntryCard(
    navigationKey: String, name: String, subtitle: String, active: Boolean?, syncStatus: String?,
    updateLabel: String?, onUpdate: (() -> Unit)?, modifier: Modifier = Modifier,
    initiallyExpanded: Boolean = false, reviewLabel: String? = null,
    footer: @Composable (Boolean) -> Unit = {},
    details: @Composable () -> Unit,
) {
    var expanded by rememberSaveable(navigationKey) { mutableStateOf(initiallyExpanded) }
    val caption = MaterialTheme.colorScheme.onSurfaceVariant
    val detailsLabel = stringResource(R.string.work_submitted_view_details)
    val disclosureState = stringResource(if (expanded) R.string.flights_section_expanded else R.string.flights_section_collapsed)
    Column(modifier.fillMaxWidth().animateContentSize(tween(200)), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        FlightWorkEntryGroup(Modifier.flightFormNavigationTarget(navigationKey, highlight = true)) {
            Row(Modifier.fillMaxWidth()
                .clickable(role = Role.Button, onClickLabel = "$detailsLabel: $name") { expanded = !expanded }
                .semantics { stateDescription = disclosureState }
                .padding(horizontal = 14.dp, vertical = 10.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(name, Modifier.semantics { heading() }, fontWeight = FontWeight.SemiBold, fontSize = 14.5.sp, lineHeight = 19.sp)
                    Text(subtitle, color = caption, fontSize = 12.sp, lineHeight = 17.sp)
                }
                if (active != null) PeriodBadge(active)
                Icon(if (expanded) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore, null, Modifier.size(18.dp), tint = caption)
            }
            if (reviewLabel != null && onUpdate != null) {
                FlightReviewRow(reviewLabel, onUpdate)
            } else if (syncStatus != null) {
                FlightFormDivider()
                SubmittedWorkPending(syncStatus, onUpdate)
            }
            if (expanded) {
                details()
                if (onUpdate != null && updateLabel != null) {
                    FlightFormDivider()
                    Row(Modifier.fillMaxWidth().heightIn(min = 46.dp)
                        .clickable(role = Role.Button, onClick = onUpdate).padding(horizontal = 14.dp),
                        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Outlined.Edit, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.primary)
                        Text(updateLabel, color = MaterialTheme.colorScheme.primary, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                    }
                }
            }
        }
        footer(expanded)
    }
}

@Composable
internal fun SubmittedWorkPending(status: String?, onClick: (() -> Unit)?) {
    val review = status != null && status != "pending"
    val dark = MaterialTheme.colorScheme.surface.luminance() < 0.5f
    val color = if (review) MaterialTheme.colorScheme.error else if (dark) Color(0xFFFFD18E) else Color(0xFF8B4B00)
    Row(Modifier.fillMaxWidth()
        .then(if (onClick != null) Modifier.heightIn(min = 48.dp).clickable(role = Role.Button, onClick = onClick) else Modifier)
        .padding(horizontal = 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        Icon(if (review) Icons.Outlined.WarningAmber else Icons.Outlined.Sync, null, Modifier.size(14.dp), tint = color)
        Text(stringResource(if (review) R.string.flight_card_needs_review else R.string.flight_card_pending_sync),
            style = MaterialTheme.typography.bodySmall.copy(fontSize = 11.sp, lineHeight = 15.sp), color = color)
    }
}

@Composable
private fun SubmittedWorkDetails(
    employees: List<FlightEmployeeDraft>,
    staff: List<StaffCatalogItem>,
    currentStaffId: String?,
    parentPeriod: FlightWorkPeriod,
    remarks: String,
    attachments: List<FlightAttachmentDraft>,
    onAttachment: ((FlightAttachmentDraft) -> Unit)?,
    attachmentContent: @Composable ((FlightAttachmentDraft) -> Unit)?,
) {
    employees.forEachIndexed { index, employee ->
        FlightFormDivider()
        Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            FlightWorkPerson(employee, staff, currentStaffId, index, Modifier.weight(1f))
            Text(submittedRange(employee.period, parentPeriod), Modifier.weight(0.85f), textAlign = TextAlign.End,
                fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.Medium)
        }
        ActualRemarksRow(employee.remarks)
    }
    ActualRemarksRow(remarks)
    attachments.forEach { attachment ->
        FlightFormDivider()
        Column(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 6.dp)) {
            if (attachmentContent != null) attachmentContent(attachment)
            else SubmittedWorkAttachment(attachment, onAttachment)
        }
    }
}

/** Short times suffice unless the employee worked on a different day. */
@Composable
private fun submittedRange(period: FlightWorkPeriod, parentPeriod: FlightWorkPeriod?): String {
    val locale = LocalLocale.current.platformLocale
    val start = submittedLocal(period.start)?.toLocalDate()
    val end = submittedLocal(period.end)?.toLocalDate()
    val dated = (parentPeriod != null && start != submittedLocal(parentPeriod.start)?.toLocalDate()) || (end != null && start != end)
    val dates = if (dated) submittedDates(period, locale) else ""
    val finish = if (period.end.isBlank()) stringResource(R.string.work_submitted_active) else submittedClock(period.end, locale)
    val times = "${submittedClock(period.start, locale)} → $finish"
    return if (dates.isBlank()) times else "$times\n$dates"
}

@Composable
private fun SubmittedWorkAttachment(item: FlightAttachmentDraft, onAttachment: ((FlightAttachmentDraft) -> Unit)?) {
    val icon = when {
        item.mimeType.startsWith("image/") -> Icons.Outlined.Image
        item.mimeType.startsWith("audio/") -> Icons.Outlined.Mic
        item.mimeType.startsWith("video/") -> Icons.Outlined.Videocam
        else -> Icons.AutoMirrored.Outlined.InsertDriveFile
    }
    Row(Modifier.fillMaxWidth().heightIn(min = if (onAttachment == null) 20.dp else 48.dp)
        .then(if (onAttachment == null) Modifier else Modifier.clickable(enabled = item.uri.isNotBlank(), role = Role.Button) { onAttachment(item) }),
        horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, Modifier.size(14.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(item.name.ifBlank { stringResource(R.string.work_attachment_name) }, style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
internal fun SubmittedWorkNote(metadata: FlightWorkRecordMetadata, zone: ZoneId, isTask: Boolean, onUpdate: (() -> Unit)?) {
    val locale = LocalLocale.current.platformLocale
    val template = stringResource(R.string.flight_submission_timestamp)
    val createdAt = if (metadata.published) metadata.createdAtUtc else metadata.savedAtUtc.takeIf { metadata.queued }
    val timestamp = remember(createdAt, zone, locale, template) {
        createdAt?.let { raw -> runCatching {
            val value = parseInUserZone(raw, zone)
            String.format(locale, template, value.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale)),
                value.format(DateTimeFormatter.ofPattern("HH:mm", locale)))
        }.getOrNull() }
    }
    val updateTimestamp = remember(metadata.updatedAtUtc, zone, locale, template) {
        metadata.updatedAtUtc?.let { raw -> runCatching {
            val value = parseInUserZone(raw, zone)
            String.format(locale, template, value.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale)),
                value.format(DateTimeFormatter.ofPattern("HH:mm", locale)))
        }.getOrNull() }
    }
    val prefix = when {
        metadata.published -> stringResource(if (isTask) R.string.work_submitted_note_task else R.string.work_submitted_note_service)
        metadata.queued -> stringResource(R.string.flight_actuals_saved_locally)
        else -> ""
    }
    val author = metadata.createdByDisplayName?.takeIf { metadata.published && it.isNotBlank() }
        ?.let { flightAttributionName(it, metadata.createdByUserId) }
    val updater = metadata.updatedByDisplayName?.let { flightAttributionName(it, metadata.updatedByUserId) }
    val by = stringResource(R.string.work_submitted_note_by)
    val on = stringResource(R.string.flight_submission_note_on)
    val needsReview = metadata.pendingStatus != null && metadata.pendingStatus != "pending"
    if (metadata.pendingOperation == "delete") {
        if (metadata.published) SubmittedWorkNote(metadata.copy(pendingStatus = null, pendingOperation = null, queued = false), zone, isTask, onUpdate = null)
        val message = stringResource(if (needsReview) R.string.flight_work_failed_delete_note else R.string.flight_work_pending_delete_note)
        val review = stringResource(R.string.flight_review_action)
        val linkColor = if (needsReview) MaterialTheme.colorScheme.error else if (MaterialTheme.colorScheme.surface.luminance() < 0.5f) Color(0xFF70B7FF) else AccentBlue
        Text(buildAnnotatedString {
            append(message)
            if (onUpdate != null) {
                append(" ")
                withLink(LinkAnnotation.Clickable("review-deletion", TextLinkStyles(style = SpanStyle(color = linkColor))) { onUpdate() }) { append(review) }
            }
        }, Modifier.fillMaxWidth().padding(horizontal = 14.dp),
            style = MaterialTheme.typography.bodySmall.copy(fontSize = 12.sp, lineHeight = 18.sp),
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        return
    }
    if (needsReview) {
        if (metadata.published) SubmittedWorkNote(metadata.copy(pendingStatus = null), zone, isTask, onUpdate = null)
        if (onUpdate != null) FlightFailedSubmissionNote(onUpdate)
        return
    }
    val updatedBy = stringResource(R.string.flight_submission_note_updated_by)
    if (prefix.isNotBlank()) Text(buildAnnotatedString {
        append(prefix)
        if (author != null) { append(by); withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { append(author) } }
        if (timestamp != null) { append(on); withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { append(timestamp) } }
        if (metadata.published && !updater.isNullOrBlank() && updateTimestamp != null) {
            append(updatedBy)
            withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { append(updater) }
            append(on)
            withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { append(updateTimestamp) }
        }
        append(".")
    }, Modifier.fillMaxWidth().padding(horizontal = 14.dp),
        style = MaterialTheme.typography.bodySmall.copy(fontSize = 12.sp, lineHeight = 18.sp),
        color = MaterialTheme.colorScheme.onSurfaceVariant)
}

private fun submittedLocal(value: String): LocalDateTime? = runCatching { LocalDateTime.parse(value) }.getOrNull()

private fun submittedClock(value: String, locale: Locale): String = submittedLocal(value)
    ?.format(DateTimeFormatter.ofPattern("HH:mm", locale)) ?: "—"

private fun submittedDates(period: FlightWorkPeriod, locale: Locale): String {
    val start = submittedLocal(period.start)?.toLocalDate()
    val end = submittedLocal(period.end)?.toLocalDate()
    val formatter = DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale)
    return when {
        start != null && end != null && start != end -> "${start.format(formatter)} – ${end.format(formatter)}"
        start != null -> start.format(formatter)
        end != null -> end.format(formatter)
        else -> ""
    }
}
