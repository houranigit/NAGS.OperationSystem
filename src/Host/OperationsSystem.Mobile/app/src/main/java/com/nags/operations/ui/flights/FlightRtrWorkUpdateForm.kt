package com.nags.operations.ui.flights

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.nags.operations.R
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightReturnToRampRecord
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind
import com.nags.operations.ui.util.stationTimeZone
import java.time.LocalDate
import kotlinx.coroutines.flow.Flow

/** Apply one saved item to the latest return draft, retaining any changes to siblings or the return itself. */
internal fun FlightRtrDraft.applyWorkEdit(isService: Boolean, id: String, edit: FlightWorkDrafts?): FlightRtrDraft {
    val next = if (isService) work.copy(services = work.services.mapNotNull {
        if (it.id == id) edit?.services?.single { row -> row.id == id } else it
    }) else work.copy(tasks = work.tasks.mapNotNull {
        if (it.id == id) edit?.tasks?.single { row -> row.id == id } else it
    })
    return copy(work = next)
}

/** Only the enclosing RTR save publishes work. This editor applies one temporary change in place. */
@Composable
internal fun FlightRtrWorkUpdateForm(
    draft: FlightRtrDraft,
    flight: FlightDetail,
    catalogs: FlightOperationsCatalogs,
    baseline: FlightReturnToRampRecord?,
    metadata: FlightWorkRecordMetadata,
    isService: Boolean,
    id: String,
    enabled: Boolean,
    loadCustomerLogo: (String) -> Flow<ByteArray?>,
    onApply: (FlightRtrDraft) -> Unit,
    onClose: () -> Unit,
) {
    val zone = stationTimeZone(flight.stationTimeZoneId)
    val year = rememberSaveable { LocalDate.now(zone).year }
    val media = LocalFlightMediaSession.current
    val source = if (isService) FlightWorkDrafts(services = draft.work.services.filter { it.id == id })
        else FlightWorkDrafts(tasks = draft.work.tasks.filter { it.id == id })
    fun FlightWorkDrafts.fingerprint() = serviceEditorFingerprint(services, tasks, emptyList())
    val original = rememberSaveable(draft.id, isService, id) { source.fingerprint() }
    var edit by rememberSaveable(draft.id, isService, id, stateSaver = FlightWorkDraftsSaver) { mutableStateOf(source) }
    var removed by rememberSaveable(draft.id, isService, id) { mutableStateOf(false) }
    var confirmDiscard by rememberSaveable { mutableStateOf(false) }
    var recordingWarning by remember { mutableStateOf(false) }
    val changed = removed || edit.fingerprint() != original
    val stale = source.fingerprint() != original || source.services.isEmpty() && source.tasks.isEmpty()
    val editable = enabled && !stale

    // Private previews may arrive after the editor opens. Never restore a removed attachment.
    LaunchedEffect(source) {
        val files = (source.services.singleOrNull()?.attachments ?: source.tasks.singleOrNull()?.attachments).orEmpty()
        fun hydrate(items: List<FlightAttachmentDraft>) = items.map { item ->
            files.firstOrNull { it.id == item.id && it.uri.isNotBlank() && item.uri.isBlank() } ?: item
        }
        edit = edit.copy(services = edit.services.map { it.copy(attachments = hydrate(it.attachments)) },
            tasks = edit.tasks.map { it.copy(attachments = hydrate(it.attachments)) })
    }
    fun change(next: FlightWorkDrafts) {
        recordingWarning = false
        removed = next.services.isEmpty() && next.tasks.isEmpty()
        if (!removed) edit = next
    }
    val proposed = draft.applyWorkEdit(isService, id, edit.takeUnless { removed })
    val actuals = draft.input(zone)
    val bounds = flightWorkTimeBounds(actuals.arrival.arrivedAtUtc, actuals.departure?.departedAtUtc)
    val validation = rememberFlightFormValidationState()
    var validationRequest by rememberSaveable { mutableIntStateOf(0) }
    val errors = if (validationRequest > 0) proposed.errors(flight, catalogs, zone, baseline)[id].orEmpty() else emptyMap()
    LaunchedEffect(validationRequest) {
        if (validationRequest > 0) {
            withFrameNanos { }
            if (!validation.revealFirstError()) validation.revealTarget("rtr-work-recording")
        }
    }
    fun apply() {
        if (!editable || !changed) return
        recordingWarning = media.hasActiveRecording
        if (recordingWarning || !proposed.errors(flight, catalogs, zone, baseline)[id].isNullOrEmpty()) {
            validationRequest++
            return
        }
        onApply(proposed)
    }
    val close = { if (changed || media.hasActiveRecording) confirmDiscard = true else onClose() }
    BackHandler { close() }
    val title = stringResource(if (isService) R.string.work_update_service_title else R.string.work_update_task_title)
    FlightRecordingFormScaffold(flight, title, stringResource(R.string.form_picker_done), loadCustomerLogo, close,
        saveEnabled = editable && changed, onSave = ::apply, compact = true, validationState = validation,
        identityContent = {}, navigationIcon = Icons.AutoMirrored.Filled.ArrowBack,
        navigationDescription = stringResource(R.string.account_back), headerTitle = title) {
        if (stale) InlineNotice(stringResource(R.string.work_update_unavailable), kind = InlineNoticeKind.Warning)
        if (recordingWarning) InlineNotice(stringResource(R.string.service_finish_recording),
            modifier = Modifier.flightFormNavigationTarget("rtr-work-recording"), kind = InlineNoticeKind.Error)
        errors["rowVersion"]?.let { FlightFormValidation(stringResource(it)) {} }
        if (removed) {
            Text(stringResource(if (isService) R.string.work_delete_service_on_save else R.string.work_delete_task_on_save),
                Modifier.padding(horizontal = 14.dp), style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            TextButton(onClick = { removed = false }) { Text(stringResource(R.string.operations_signature_undo)) }
        } else if (isService) FlightServiceSection(edit.services, catalogs, year, zone,
            onChange = { update -> change(edit.copy(services = update(edit.services))) }, enabled = editable,
            errors = mapOf(id to errors), defaultEmployee = defaultServiceEmployee(flight, catalogs),
            timeBounds = bounds, showHeading = false, showAdd = false)
        else FlightTaskSection(edit.tasks, catalogs, year, zone,
            onChange = { update -> change(edit.copy(tasks = update(edit.tasks))) }, enabled = editable,
            errors = mapOf(id to errors), defaultEmployee = defaultServiceEmployee(flight, catalogs),
            timeBounds = bounds, showHeading = false, showAdd = false,
            countOffset = draft.work.tasks.indexOfFirst { it.id == id }.coerceAtLeast(0))
        SubmittedWorkNote(metadata, zone, isTask = !isService, onUpdate = null)
    }
    if (confirmDiscard) FlightFormDiscardDialog(stringResource(R.string.operations_discard_title),
        onDismiss = { confirmDiscard = false }, onDiscard = onClose)
}
