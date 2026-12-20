package com.nags.operations.ui.flights

import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.EventNote
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.data.PlannedService
import com.nags.operations.ui.components.customerDisplayName
import java.time.ZoneId
import java.util.UUID

@Composable
internal fun ScheduledServicesNotice(flightId: String, missing: List<PlannedService>, enabled: Boolean, onAdd: () -> Unit) {
    if (missing.isEmpty()) return
    val ids = missing.map { it.serviceId.lowercase() }.sorted()
    var dismissed by rememberSaveable(flightId, ids) { mutableStateOf(false) }
    if (dismissed) return
    val single = missing.size == 1
    val tone = ReviewTone.Info
    FlightReviewStrip(
        title = stringResource(if (single) R.string.work_scheduled_service else R.string.flights_planned_services),
        description = missing.joinToString(" · ") { customerDisplayName(it.name) },
        tone = tone, icon = Icons.AutoMirrored.Outlined.EventNote, onDismiss = { dismissed = true },
    ) {
        TextButton(onClick = onAdd, enabled = enabled, contentPadding = PaddingValues(horizontal = 12.dp, vertical = 6.dp),
            colors = ButtonDefaults.textButtonColors(containerColor = tone.tint().copy(alpha = .1f), contentColor = tone.tint())) {
            Icon(Icons.Outlined.Add, null, Modifier.padding(end = 5.dp).size(16.dp))
            Text(stringResource(if (single) R.string.work_add_scheduled_service else R.string.work_add_scheduled_services),
                fontWeight = FontWeight.SemiBold, fontSize = 13.sp, lineHeight = 17.sp)
        }
    }
}

/** Scheduled rows stay drafts until started. Only authorized fields can change saved work. */
@Composable
internal fun FlightServiceSection(
    items: List<FlightServiceDraft>,
    catalogs: FlightOperationsCatalogs,
    referenceYear: Int,
    zone: ZoneId,
    onChange: ((List<FlightServiceDraft>) -> List<FlightServiceDraft>) -> Unit,
    enabled: Boolean = true,
    canEdit: (String) -> Boolean = { true },
    canSetEnd: (String) -> Boolean = { true },
    canDelete: (String) -> Boolean = { true },
    canChangeService: (String) -> Boolean = { true },
    errors: Map<String, Map<String, Int>> = emptyMap(),
    defaultEmployee: FlightEmployeeDraft? = null,
    timeBounds: FlightWorkTimeBounds = FlightWorkTimeBounds(),
    showHeading: Boolean = true,
    showAdd: Boolean = true,
    scheduledServices: List<PlannedService> = emptyList(),
    countOffset: Int = 0,
    showRemoveControls: Boolean = true,
    completionOnly: (String) -> Boolean = { false },
    canCompletePerformerEnd: (String, String) -> Boolean = { _, _ -> false },
) {
    var selectingService by rememberSaveable { mutableStateOf<String?>(null) }
    var addingService by rememberSaveable { mutableStateOf(false) }
    var selectionHandled by rememberSaveable { mutableStateOf(false) }
    val title = stringResource(R.string.work_services)
    Column(Modifier.animateContentSize(animationSpec = tween(200)), verticalArrangement = Arrangement.spacedBy(9.dp)) {
        if (showHeading) FlightFormSectionTitle(stringResource(R.string.work_services_count, items.size + countOffset))
        items.forEach { item -> key(item.id) {
            val fields = errors[item.id].orEmpty()
            val scheduled = scheduledServices.any { it.serviceId.equals(item.serviceId, true) && !it.isAircraftPerLanding }
            val defaultStaffReady = !scheduled || item.period.start.isNotBlank() ||
                item.employees.isNotEmpty() || defaultEmployee != null
            val editable = enabled && defaultStaffReady && canEdit(item.id)
            val endEditable = enabled && defaultStaffReady && canSetEnd(item.id)
            FlightWorkEntryGroup(Modifier.flightFormNavigationTarget("service:${item.id}", highlight = true)) {
                val description = customerDisplayName(item.serviceName).ifBlank { title }
                fun update(change: (FlightServiceDraft) -> FlightServiceDraft) =
                    onChange { current -> current.map { if (it.id == item.id) change(it) else it } }
                FlightWorkOptionalRemoval(showRemoveControls, item.id, stringResource(R.string.work_remove_item, description),
                    onRemove = { onChange { current -> current.filterNot { it.id == item.id } } }, compactDelete = true, enabled = enabled && canDelete(item.id)) {
                    FlightWorkSelection(stringResource(R.string.work_select_service), enabled = editable && canChangeService(item.id),
                        errorMessage = fields["serviceId"]?.let { stringResource(it) },
                        onClick = { selectingService = item.id; addingService = false; selectionHandled = false }) {
                        Text(if (item.serviceName.isBlank()) stringResource(R.string.flight_form_required_field) else description, Modifier.weight(1f),
                            style = MaterialTheme.typography.bodyMedium, fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold,
                            maxLines = 2, overflow = TextOverflow.Ellipsis)
                        if (scheduled) {
                            Text(stringResource(R.string.flights_scheduled),
                                Modifier.background(FlightFormPillColor, RoundedCornerShape(6.dp))
                                    .padding(horizontal = 7.dp, vertical = 3.dp),
                                fontSize = 11.sp, lineHeight = 14.sp, fontWeight = FontWeight.SemiBold,
                                color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
                FlightFormDivider()
                FlightWorkReferenceFields(item.reference, item.tlb, editable, fields,
                    onReferenceChange = { value -> update { it.copy(reference = value) } },
                    onTlbChange = { value -> update { it.copy(tlb = value) } })
                FlightFormDivider()
                FlightWorkPeriodFields(item.period, referenceYear, zone, context = description, onChange = { period ->
                    update { previous -> previous.copy(period = period,
                        employees = previous.employees.adjustedToWorkPeriod(period, zone, editable) {
                            canCompletePerformerEnd(item.id, it)
                        }) }
                }, startEnabled = editable, endEnabled = endEditable,
                    startError = fields["startUtc"]?.let { stringResource(it) },
                    endError = fields["endUtc"]?.let { stringResource(it) }, owner = FlightPeriodOwner.Work, timeBounds = timeBounds,
                    endRequired = completionOnly(item.id) || timeBounds.upperUtc != null)
                FlightFormDivider()
                FlightWorkEmployeeList(item.employees, catalogs.stationStaff, currentStaffId = defaultEmployee?.employeeId,
                    showRemarks = false, referenceYear = referenceYear, zone = zone,
                    onChange = { employees, period -> update { it.copy(employees = employees, period = period) } },
                    enabled = editable, canEditParentEnd = endEditable && !completionOnly(item.id),
                    errorMessage = fields["performers"]?.let { stringResource(it) }, fieldErrors = fields,
                    actualBounds = timeBounds, parentPeriod = item.period,
                    canCompleteEnd = { performerId -> enabled && canCompletePerformerEnd(item.id, performerId) },
                    showEditingControls = !completionOnly(item.id))
                FlightFormDivider()
                FlightRemarksComposer(item.remarks, onRemarksChange = { remarks -> update { it.copy(remarks = remarks) } },
                    attachments = item.attachments,
                    onAttachmentsChange = { attachments -> update { it.copy(attachments = attachments) } },
                    description = stringResource(R.string.work_service_remarks), enabled = editable,
                    required = item.serviceId.equals("40000000-0000-0000-0000-000000000003", ignoreCase = true),
                    errorMessage = (fields["notes"] ?: fields["attachments"])?.let { stringResource(it) })
            }
        } }
        if (showAdd) FlightFormFieldGroup {
            FlightWorkAddRow(stringResource(R.string.work_add_service, items.size + countOffset + 1),
                enabled = enabled && defaultEmployee != null && catalogs.services.any { !it.isAircraftPerLanding }, onClick = {
                selectingService = null
                addingService = true
                selectionHandled = false
            })
        }
    }
    val editing = items.firstOrNull { it.id == selectingService }
    if (enabled && (addingService && defaultEmployee != null || editing != null && canEdit(editing.id) && canChangeService(editing.id))) {
        FlightWorkPicker(title = stringResource(R.string.work_select_service), searchLabel = stringResource(R.string.work_search_services),
            emptyLabel = stringResource(R.string.work_no_services),
            options = catalogs.services.filterNot { it.isAircraftPerLanding }.map { FlightWorkChoice(it.id, customerDisplayName(it.name)) }, selectedId = editing?.serviceId,
            onSelect = { id ->
                if (!selectionHandled) catalogs.services.firstOrNull { it.id == id && !it.isAircraftPerLanding }?.let { choice ->
                    selectionHandled = true
                    if (addingService) {
                        val period = seedWorkStart(FlightWorkPeriod(), zone, timeBounds)
                        val added = FlightServiceDraft(serviceId = choice.id, serviceName = choice.name, period = period,
                            employees = listOfNotNull(defaultEmployee?.copy(id = UUID.randomUUID().toString(), period = period)))
                        onChange { current -> current + added }
                    } else if (editing != null) {
                        onChange { current -> current.map { if (it.id == editing.id) it.copy(serviceId = choice.id, serviceName = choice.name) else it } }
                    }
                }
            }, onDismiss = { selectingService = null; addingService = false })
    }
}
