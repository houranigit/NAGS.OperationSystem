package com.nags.operations.ui.flights

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalLocale
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.data.ResourceCatalogItem
import com.nags.operations.data.StaffCatalogItem
import com.nags.operations.data.taskCalculationType
import com.nags.operations.ui.components.InitialsAvatarStack
import com.nags.operations.ui.components.customerDisplayName
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter

@Composable
internal fun FlightWorkPerson(
    item: FlightEmployeeDraft,
    staff: List<StaffCatalogItem>,
    currentStaffId: String?,
    index: Int,
    modifier: Modifier = Modifier,
) {
    val person = staff.firstOrNull { it.id.equals(item.employeeId, ignoreCase = true) }
    val fullName = item.employeeName.ifBlank { person?.fullName.orEmpty() }
    val mine = item.employeeId.isNotBlank() && item.employeeId.equals(currentStaffId, ignoreCase = true)
    val name = if (mine) stringResource(R.string.flight_actuals_you)
        else customerDisplayName(fullName).ifBlank { stringResource(R.string.flight_form_required_field) }
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(9.dp), verticalAlignment = Alignment.CenterVertically) {
        InitialsAvatarStack(listOf(fullName), flightPalette = true, avatarSize = 31.dp, colorOffset = index)
        Column(Modifier.weight(1f)) {
            Text(name, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium,
                fontSize = 14.sp, lineHeight = 18.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (person != null && person.manpowerTypeName.isNotBlank()) Text(customerDisplayName(person.manpowerTypeName),
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                fontSize = 11.5.sp, lineHeight = 15.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun EmployeePeriodResetNotice(previous: FlightWorkPeriod, current: FlightWorkPeriod, onDismiss: () -> Unit) {
    val days = listOf(previous.start, previous.end, current.start, current.end)
        .filter { it.isNotBlank() }.map { it.substringBefore('T') }.distinct()
    val format = DateTimeFormatter.ofPattern(if (days.size > 1) "d MMM HH:mm" else "HH:mm", LocalLocale.current.platformLocale)
    val active = stringResource(R.string.work_submitted_active)
    fun time(raw: String) = runCatching { LocalDateTime.parse(raw).format(format) }.getOrDefault("—")
    fun range(period: FlightWorkPeriod) = time(period.start) + " – " + if (period.end.isBlank()) active else time(period.end)
    FlightReviewStrip(stringResource(R.string.work_shift_reset),
        stringResource(R.string.work_shift_changed_times, range(previous), range(current)),
        icon = Icons.Outlined.WarningAmber, onDismiss = onDismiss)
}

/** Repeated employees retain independent working-period occurrences within the parent entry. */
@Composable
internal fun FlightWorkEmployeeList(
    items: List<FlightEmployeeDraft>,
    options: List<StaffCatalogItem>,
    currentStaffId: String?,
    showRemarks: Boolean,
    referenceYear: Int,
    zone: ZoneId,
    onChange: (List<FlightEmployeeDraft>, FlightWorkPeriod) -> Unit,
    enabled: Boolean = true,
    errorMessage: String? = null,
    fieldErrors: Map<String, Int> = emptyMap(),
    actualBounds: FlightWorkTimeBounds,
    parentPeriod: FlightWorkPeriod,
    canEditParentEnd: Boolean,
    canCompleteEnd: (String) -> Boolean = { false },
    showEditingControls: Boolean = true,
) {
    var pickerOpen by rememberSaveable { mutableStateOf(false) }
    var editingId by rememberSaveable { mutableStateOf<String?>(null) }
    var selectionHandled by rememberSaveable { mutableStateOf(false) }
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val timeBounds = actualBounds.within(parentPeriod, zone)
    val choices = remember(options) {
        options.sortedBy { it.fullName }.map {
            FlightWorkChoice(it.id, customerDisplayName(it.fullName), customerDisplayName(it.manpowerTypeName).ifBlank { it.employeeId },
                searchText = it.employeeId, avatarName = it.fullName)
        }
    }
    fun openPicker(id: String?) {
        focus.clearFocus()
        keyboard?.hide()
        editingId = id
        selectionHandled = false
        pickerOpen = true
    }

    FlightFormValidation(errorMessage) {
        Text(stringResource(R.string.work_form_performed_by, items.size),
            Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 13.dp).semantics { heading() },
            style = MaterialTheme.typography.bodyMedium, fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold)
    }
    Column(Modifier.fillMaxWidth()) {
        items.forEachIndexed { index, item ->
            key(item.id) {
                FlightWorkNestedEntry {
                    FlightWorkOptionalRemoval(showEditingControls, item.id, stringResource(R.string.work_remove_item, item.employeeName),
                        onRemove = { onChange(items.filterNot { it.id == item.id }, parentPeriod) }, compactDelete = true, enabled = enabled) {
                        FlightWorkSelection(stringResource(R.string.work_select_employee), enabled,
                            fieldErrors["performers.${item.id}.staffMemberId"]?.let { stringResource(it) }, onClick = { openPicker(item.id) }) {
                            FlightWorkPerson(item, options, currentStaffId, index, Modifier.weight(1f))
                        }
                    }
                    item.periodBeforeReset?.let { previous ->
                        EmployeePeriodResetNotice(previous, item.period) {
                            onChange(items.map { if (it.id == item.id) it.copy(periodBeforeReset = null) else it }, parentPeriod)
                        }
                    }
                    FlightFormDivider()
                    FlightWorkPeriodFields(item.period, referenceYear, zone, context = item.employeeName, owner = FlightPeriodOwner.Employee,
                        onChange = { period ->
                            if (period != item.period) {
                                val work = parentPeriod.extendedForEmployeeEdit(item.period, period, zone, actualBounds,
                                    canEditStart = enabled && showEditingControls, canEditEnd = enabled && canEditParentEnd)
                                onChange(items.map {
                                    if (it.id == item.id) it.copy(period = period, periodBeforeReset = null) else it
                                }, work)
                            }
                        },
                        startEnabled = enabled, endEnabled = enabled || canCompleteEnd(item.id),
                        startError = fieldErrors["performers.${item.id}.startUtc"]?.let { stringResource(it) },
                        endError = fieldErrors["performers.${item.id}.endUtc"]?.let { stringResource(it) }, timeBounds = timeBounds,
                        endRequired = canCompleteEnd(item.id) || timeBounds.upperUtc != null)
                    if (showRemarks) FlightWorkNotes(item.remarks,
                        onRemarksChange = { remarks -> onChange(items.map { if (it.id == item.id) it.copy(remarks = remarks) else it }, parentPeriod) },
                        description = stringResource(R.string.work_employee_remarks), enabled = enabled,
                        errorMessage = fieldErrors["performers.${item.id}.notes"]?.let { stringResource(it) })
                }
            }
        }
        if (showEditingControls) FlightWorkAddRow(stringResource(R.string.work_add_employee, items.size + 1), enabled = enabled, onClick = { openPicker(null) })
    }
    if (pickerOpen && enabled) FlightWorkPicker(
        title = stringResource(R.string.work_select_employee),
        searchLabel = stringResource(R.string.work_search_employees),
        emptyLabel = stringResource(R.string.work_no_employees),
        options = choices,
        selectedId = items.firstOrNull { it.id == editingId }?.employeeId,
        onSelect = { id ->
            if (!selectionHandled) options.firstOrNull { it.id == id }?.let { selected ->
                selectionHandled = true
                onChange(if (editingId == null) items + FlightEmployeeDraft(employeeId = selected.id,
                    employeeName = selected.fullName, employeeCode = selected.employeeId,
                    period = parentPeriod)
                else items.map { if (it.id == editingId && it.employeeId != selected.id) it.copy(employeeId = selected.id,
                    employeeName = selected.fullName, employeeCode = selected.employeeId, periodBeforeReset = null) else it }, parentPeriod)
            }
        },
        onDismiss = { pickerOpen = false; editingId = null },
    )
}

internal enum class FlightWorkResourceKind(
    val sectionLabel: Int,
    val itemLabel: Int,
    val addLabel: Int,
    val selectLabel: Int,
    val searchLabel: Int,
    val emptyLabel: Int,
) {
    Tool(R.string.work_tools, R.string.work_tool, R.string.work_add_tool, R.string.work_select_tool,
        R.string.work_search_tools, R.string.work_no_tools),
    Material(R.string.work_materials, R.string.work_material, R.string.work_add_material, R.string.work_select_material,
        R.string.work_search_materials, R.string.work_no_materials),
    GeneralSupport(R.string.work_general_support, R.string.work_support, R.string.work_add_support, R.string.work_select_support,
        R.string.work_search_supports, R.string.work_no_supports),
    ;

    val fieldKey: String get() = when (this) {
        Tool -> "tools"
        Material -> "materials"
        GeneralSupport -> "generalSupports"
    }

    val unknownResourceId: String get() = when (this) {
        Tool -> "60000000-0000-0000-0000-000000000001"
        Material -> "70000000-0000-0000-0000-000000000001"
        GeneralSupport -> "80000000-0000-0000-0000-000000000001"
    }
}

/** The selected catalog item determines whether its usage is quantity or duration. */
@Composable
internal fun FlightWorkResourceList(
    kind: FlightWorkResourceKind,
    items: List<FlightResourceDraft>,
    options: List<ResourceCatalogItem>,
    referenceYear: Int,
    zone: ZoneId,
    onChange: (List<FlightResourceDraft>) -> Unit,
    enabled: Boolean = true,
    fieldErrors: Map<String, Int> = emptyMap(),
    parentPeriod: FlightWorkPeriod = FlightWorkPeriod(),
    timeBounds: FlightWorkTimeBounds = FlightWorkTimeBounds(),
    canCompleteEnd: (String) -> Boolean = { false },
    showEditingControls: Boolean = true,
    nested: Boolean = true,
    showHeading: Boolean = !nested,
    showAdd: Boolean = showEditingControls,
    savedIds: Set<String> = emptySet(),
    syncStatus: (String) -> String? = { null },
    onUpdate: ((String) -> Unit)? = null,
) {
    var pickerOpen by rememberSaveable(kind) { mutableStateOf(false) }
    var editingId by rememberSaveable(kind) { mutableStateOf<String?>(null) }
    var selectionHandled by rememberSaveable(kind) { mutableStateOf(false) }
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val choices = remember(options) { options.sortedBy { it.name }.map { FlightWorkChoice(it.id, it.name) } }
    fun openPicker(id: String?) {
        focus.clearFocus()
        keyboard?.hide()
        editingId = id
        selectionHandled = false
        pickerOpen = true
    }

    val error = fieldErrors[kind.fieldKey]?.let { stringResource(it) }
    if (items.isEmpty() && !showEditingControls && error == null) return
    if (nested) FlightFormDivider()
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(if (nested) 0.dp else 9.dp)) {
        if (showHeading || error != null) FlightFormValidation(error) {
            if (showHeading) FlightFormSectionTitle(stringResource(kind.sectionLabel, items.size))
        }
        items.forEach { item ->
            key(item.id) {
                val prefix = "${kind.fieldKey}.${item.id}."
                val catalog = options.firstOrNull { it.id.equals(item.resourceId, true) }
                val calculationType = item.calculationType ?: catalog?.taskCalculationType()
                val reviewQuantity = taskResourceQuantityReviewRequired(item, calculationType)
                val status = syncStatus(item.id)
                // Keep legacy quantity review and validation fields directly accessible.
                if (!nested && item.id in savedIds && !reviewQuantity && fieldErrors.keys.none { it.startsWith(prefix) }) {
                    FlightSubmittedResourceCard(kind, item, status, onUpdate?.let { update -> { update(item.id) } })
                } else FlightResourceEntry(nested, status) {
                    FlightWorkOptionalRemoval(showEditingControls, item.id, stringResource(R.string.work_remove_item, item.resourceName),
                        onRemove = { onChange(items.filterNot { it.id == item.id }) }, compactDelete = true, enabled = enabled) {
                        FlightFormChoiceRow("", item.resourceName.ifBlank { stringResource(R.string.flight_form_required_field) },
                            stringResource(kind.selectLabel), isPlaceholder = item.resourceId.isBlank(), leadingPadding = 0.dp, enabled = enabled,
                            errorMessage = (fieldErrors[prefix + "resourceId"] ?: fieldErrors[prefix + "quantity"]?.takeIf { calculationType == 1 })
                                ?.let { stringResource(it) }, onClick = { openPicker(item.id) })
                    }
                    FlightFormDivider()
                    if (calculationType == 0) {
                        FlightFormTextRow(stringResource(R.string.work_quantity), item.quantity,
                            onChange = { quantity -> onChange(items.map { if (it.id == item.id) taskResourceQuantityEdited(it, quantity) else it }) },
                            placeholder = stringResource(R.string.flight_form_required_field), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
                            enabled = enabled, errorMessage = if (reviewQuantity) stringResource(R.string.task_validation_quantity_review)
                                else fieldErrors[prefix + "quantity"]?.let { stringResource(it) })
                        if (reviewQuantity) FlightWorkPeriodFields(item.period, referenceYear, zone, context = item.resourceName, onChange = {},
                            startEnabled = false, endEnabled = false, startRequired = false)
                    } else {
                        FlightWorkPeriodFields(item.period, referenceYear, zone, context = item.resourceName,
                            onChange = { period -> onChange(items.map { if (it.id == item.id) it.copy(period = period) else it }) },
                            startEnabled = enabled, endEnabled = enabled || canCompleteEnd(item.id),
                            startError = fieldErrors[prefix + "startUtc"]?.let { stringResource(it) },
                            endError = fieldErrors[prefix + "endUtc"]?.let { stringResource(it) }, timeBounds = timeBounds,
                            endRequired = canCompleteEnd(item.id) || timeBounds.upperUtc != null)
                    }
                    FlightWorkNotes(item.remarks,
                        onRemarksChange = { remarks -> onChange(items.map { if (it.id == item.id) it.copy(remarks = remarks) else it }) },
                        description = stringResource(when (kind) {
                            FlightWorkResourceKind.Tool -> R.string.work_form_tool_notes
                            FlightWorkResourceKind.Material -> R.string.work_form_material_notes
                            FlightWorkResourceKind.GeneralSupport -> R.string.work_form_support_notes
                        }), nested = nested, enabled = enabled,
                        errorMessage = fieldErrors[prefix + "notes"]?.let { stringResource(it) },
                        required = item.resourceId.equals(kind.unknownResourceId, ignoreCase = true))
                }
            }
        }
        if (showAdd) {
            val add: @Composable () -> Unit = {
                FlightWorkAddRow(stringResource(kind.addLabel, items.size + 1), enabled = enabled, onClick = { openPicker(null) })
            }
            if (nested) add() else FlightFormFieldGroup(add)
        }
    }
    if (pickerOpen && enabled) FlightWorkPicker(
        title = stringResource(kind.selectLabel),
        searchLabel = stringResource(kind.searchLabel),
        emptyLabel = stringResource(kind.emptyLabel),
        options = choices.filter { choice -> items.none { it.resourceId.equals(choice.id, true) && it.id != editingId } },
        selectedId = items.firstOrNull { it.id == editingId }?.resourceId,
        onSelect = { id ->
            if (!selectionHandled) options.firstOrNull { it.id == id }?.let { selected ->
                selectionHandled = true
                onChange(if (editingId == null) items + taskResourceSelection(FlightResourceDraft(), selected, parentPeriod, zone, timeBounds)
                else items.map { if (it.id == editingId) taskResourceSelection(it, selected, parentPeriod, zone, timeBounds) else it })
            }
        },
        onDismiss = { pickerOpen = false; editingId = null },
    )
}

@Composable
private fun FlightResourceEntry(nested: Boolean, status: String?, content: @Composable () -> Unit) {
    if (nested) FlightWorkNestedEntry { content() } else FlightFormFieldGroup {
        content()
        if (status != null) {
            FlightFormDivider()
            SubmittedWorkPending(status, null)
        }
    }
}
