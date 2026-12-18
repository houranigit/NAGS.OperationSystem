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
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.nags.operations.R
import com.nags.operations.data.FlightDetail
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.flow.Flow
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

private val ResourceDraftSaver = Saver<FlightResourceDraft, String>(
    save = { Json.encodeToString(it) }, restore = { Json.decodeFromString<FlightResourceDraft>(it) },
)

/** Apply one resource edit to the latest parent draft. The flight form owns the actual save. */
@Composable
internal fun FlightResourceUpdateForm(
    flight: FlightDetail,
    catalogs: FlightOperationsCatalogs,
    zone: ZoneId,
    kind: FlightWorkResourceKind,
    item: FlightResourceDraft,
    drafts: FlightResourceDrafts,
    enabled: Boolean,
    pending: Boolean,
    loadCustomerLogo: (String) -> Flow<ByteArray?>,
    onApply: (FlightResourceDrafts) -> Unit,
    onClose: () -> Unit,
) {
    val id = item.id
    val original = rememberSaveable(flight.id, kind, id, saver = ResourceDraftSaver) { item }
    var edit by rememberSaveable(flight.id, kind, id, stateSaver = ResourceDraftSaver) { mutableStateOf(item) }
    var removed by rememberSaveable(flight.id, kind, id) { mutableStateOf(false) }
    var confirmDiscard by rememberSaveable { mutableStateOf(false) }
    val rows = drafts.rows(kind)
    val current = rows.singleOrNull { it.id == id }
    val baseline = original.resourceInput(zone)
    val stale = current == null || current.resourceInput(zone) != baseline || current.calculationType != original.calculationType
    val changed = removed || edit.resourceInput(zone) != baseline
    val editable = enabled && !stale
    fun usedByAnother(resourceId: String) = rows.any { it.id != id && it.resourceId.equals(resourceId, true) }
    val options = catalogs.options(kind).filterNot { usedByAnother(it.id) }
    val proposed = drafts.withRows(kind, rows.mapNotNull { if (it.id == id) edit.takeUnless { removed } else it })

    val validation = rememberFlightFormValidationState()
    var validationRequest by rememberSaveable { mutableIntStateOf(0) }
    val prefix = "${kind.fieldKey}.$id."
    val errors = when {
        removed || !changed -> emptyMap()
        usedByAnother(edit.resourceId) -> mapOf(prefix + "resourceId" to R.string.task_validation_resources)
        else -> proposed.validationErrors(flight, catalogs, zone).filterKeys { it.startsWith(prefix) }
    }
    LaunchedEffect(validationRequest) {
        if (validationRequest > 0) {
            withFrameNanos { }
            validation.revealFirstError()
        }
    }
    val close = { if (changed) confirmDiscard = true else onClose() }
    BackHandler { close() }
    val title = kind.updateLabel()
    FlightRecordingFormScaffold(flight, title, stringResource(R.string.form_picker_done), loadCustomerLogo, close,
        saveEnabled = editable && changed, onSave = {
            if (editable && changed) {
                if (errors.isEmpty()) onApply(proposed) else validationRequest++
            }
        }, compact = true, validationState = validation, identityContent = {},
        navigationIcon = Icons.AutoMirrored.Filled.ArrowBack,
        navigationDescription = stringResource(R.string.account_back), headerTitle = title) {
        if (stale) InlineNotice(stringResource(R.string.work_update_unavailable), kind = InlineNoticeKind.Warning)
        if (removed) {
            Text(stringResource(R.string.work_delete_resource_on_save), Modifier.padding(horizontal = 14.dp),
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            TextButton(onClick = { removed = false }) { Text(stringResource(R.string.operations_signature_undo)) }
        } else FlightWorkResourceList(kind, listOf(edit), options, LocalDate.now(zone).year, zone,
            onChange = { updated ->
                removed = updated.isEmpty()
                if (!removed) edit = updated.single()
            }, enabled = editable, fieldErrors = if (validationRequest > 0) errors else emptyMap(),
            nested = false, showHeading = false, showAdd = false, syncStatus = { if (pending) "pending" else null })
    }
    if (confirmDiscard) FlightFormDiscardDialog(stringResource(R.string.operations_discard_title),
        onDismiss = { confirmDiscard = false }, onDiscard = onClose)
}
