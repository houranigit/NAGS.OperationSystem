package com.nags.operations.ui.flights

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.nags.operations.R
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightReturnToRampRecord
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.flow.Flow

/** A child edit belongs to this return's draft. Only saving the return writes the occurrence. */
@Composable
internal fun FlightRtrWorkEditor(
    draft: FlightRtrDraft, recorded: FlightReturnToRampRecord?, baseline: FlightReturnToRampRecord?,
    flight: FlightDetail, catalogs: FlightOperationsCatalogs, zone: ZoneId, bounds: FlightWorkTimeBounds,
    enabled: Boolean, errors: Map<String, Map<String, Int>>, onChange: (FlightRtrDraft) -> Unit,
    loadCustomerLogo: (String) -> Flow<ByteArray?>, initialWorkTarget: String?,
) {
    var editing by rememberSaveable(draft.id) { mutableStateOf(initialWorkTarget) }
    val metadata = recorded?.workMetadata(flight, baseline)
    val services = metadata?.first.orEmpty()
    val tasks = metadata?.second.orEmpty()
    FlightRtrWorkSections(draft.work, services, tasks, flight, catalogs, zone, bounds, enabled, errors,
        onChange = { onChange(draft.copy(work = it)) },
        onUpdate = if (enabled) ({ editing = it }) else null)

    editing?.let { target ->
        val service = target.startsWith("service:")
        val id = target.substringAfter(':')
        val metadata = (if (service) services else tasks)[id] ?: return@let
        key(draft.id, target) {
            FlightRtrWorkUpdateForm(draft, flight, catalogs, baseline, metadata, service, id, enabled,
                loadCustomerLogo, onApply = { onChange(it); editing = null }, onClose = { editing = null })
        }
    }
}

/** Saved items use the regular flight cards. New rows stay in the normal inline editors. */
@Composable
internal fun FlightRtrWorkSections(
    work: FlightWorkDrafts,
    services: Map<String, FlightWorkRecordMetadata>,
    tasks: Map<String, FlightWorkRecordMetadata>,
    flight: FlightDetail,
    catalogs: FlightOperationsCatalogs,
    zone: ZoneId,
    bounds: FlightWorkTimeBounds = FlightWorkTimeBounds(),
    enabled: Boolean = false,
    errors: Map<String, Map<String, Int>> = emptyMap(),
    onChange: ((FlightWorkDrafts) -> Unit)? = null,
    onUpdate: ((String) -> Unit)? = null,
) {
    val year = LocalDate.now(zone).year
    val savedServices = work.services.filter { it.id in services }
    val savedTasks = work.tasks.filter { it.id in tasks }
    val attachments = savedServices.flatMap { it.attachments } + savedTasks.flatMap { it.attachments }
    val media = if (attachments.isEmpty()) null else rememberFlightComposerMedia(attachments) { }
    media?.error?.let { InlineNotice(it, kind = InlineNoticeKind.Error) }
    if (onChange != null || savedServices.isNotEmpty()) Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
        FlightFormSectionTitle(stringResource(R.string.work_services_count, work.services.size))
        savedServices.forEach { service -> key(service.id) {
            FlightFormValidation(errors[service.id]?.values?.firstOrNull()?.let { stringResource(it) }) {
                FlightSubmittedServiceCard(service, services.getValue(service.id), zone,
                    onUpdate = onUpdate?.let { edit -> { edit("service:${service.id}") } },
                    staff = catalogs.stationStaff, currentStaffId = flight.currentStaffMemberId,
                    attachmentContent = { if (media != null) FlightReadOnlyAttachmentRow(it, media) })
            }
        } }
        if (onChange != null) FlightServiceSection(work.services.filterNot { it.id in services }, catalogs, year, zone,
            enabled = enabled, errors = errors, defaultEmployee = defaultServiceEmployee(flight, catalogs),
            timeBounds = bounds, showHeading = false, countOffset = savedServices.size,
            onChange = { edit -> onChange(work.copy(services = editLocalWorkDrafts(work.services, services.keys, { it.id }, edit))) })
    }
    if (onChange != null || savedTasks.isNotEmpty()) Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
        FlightFormSectionTitle(stringResource(R.string.work_tasks_count, work.tasks.size))
        savedTasks.forEachIndexed { index, task -> key(task.id) {
            FlightFormValidation(errors[task.id]?.values?.firstOrNull()?.let { stringResource(it) }) {
                FlightSubmittedTaskCard(task, index + 1, tasks.getValue(task.id), zone,
                    onUpdate = onUpdate?.let { edit -> { edit("task:${task.id}") } },
                    staff = catalogs.stationStaff, currentStaffId = flight.currentStaffMemberId,
                    attachmentContent = { if (media != null) FlightReadOnlyAttachmentRow(it, media) })
            }
        } }
        if (onChange != null) FlightTaskSection(work.tasks.filterNot { it.id in tasks }, catalogs, year, zone,
            enabled = enabled, errors = errors, defaultEmployee = defaultServiceEmployee(flight, catalogs),
            timeBounds = bounds, showHeading = false, countOffset = savedTasks.size,
            onChange = { edit -> onChange(work.copy(tasks = editLocalWorkDrafts(work.tasks, tasks.keys, { it.id }, edit))) })
    }
}
