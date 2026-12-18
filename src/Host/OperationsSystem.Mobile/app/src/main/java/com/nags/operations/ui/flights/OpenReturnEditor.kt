package com.nags.operations.ui.flights

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightReturnToRampRecord
import com.nags.operations.data.SaveFlightDepartureRequest
import com.nags.operations.data.SaveFlightReturnToRampRequest
import com.nags.operations.data.canEditReturnToRamp
import com.nags.operations.data.db.entities.FlightReturnToRampPendingEntity
import com.nags.operations.ui.util.stationTimeZone
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

internal class OpenReturnEditor(
    val draft: FlightRtrDraft,
    val reviewed: FlightDetail,
    val baseline: FlightReturnToRampRecord?,
    val changed: Boolean,
    val eligible: Boolean,
    val onChange: (FlightRtrDraft) -> Unit,
)

/** Freeze the version and original occurrence on first edit, never on a background refresh. */
@Serializable
private data class ReturnEdit(
    val reviewed: FlightDetail,
    val draft: FlightRtrDraft,
    val original: String,
    val changeId: String?,
)

private val ReturnEditSaver = Saver<ReturnEdit?, String>(
    save = { value -> value?.let { Json.encodeToString(it) } },
    restore = { Json.decodeFromString<ReturnEdit>(it) },
)

@Composable
internal fun rememberOpenReturn(
    flight: FlightDetail,
    occurrences: List<FlightReturnToRampRecord>,
    pendingReturns: List<FlightReturnToRampPendingEntity>,
    pendingDeparture: SaveFlightDepartureRequest?,
    catalogs: FlightOperationsCatalogs,
    loadAttachment: suspend (String, String, String, String, String) -> String?,
): OpenReturnEditor? {
    if (!flight.isFlight) return null
    var edit by rememberSaveable(flight.id, stateSaver = ReturnEditSaver) { mutableStateOf<ReturnEdit?>(null) }
    val latest = occurrences.maxByOrNull { it.sequence }?.takeIf {
        it.sequence >= flight.lastReturnToRampSequence && it.isOpen && it.departedAtUtc == null &&
            flight.canEditReturnToRamp(it, pendingDeparture)
    }
    val row = pendingReturns.firstOrNull { it.flightId == flight.id && it.occurrenceId == latest?.id }
    val status = row?.status ?: latest?.localStatus
    val available = latest != null && (status == null || status == "pending")
    val current = edit ?: run {
        if (!available) return null
        remember(flight, latest, row?.changeId, catalogs) {
            runCatching {
                // Open returns have no signature. Use the stored request without hydrating all file bytes.
                val original = row?.reviewedOccurrenceJson?.let { Json.decodeFromString<FlightReturnToRampRecord>(it) }
                val reviewed = if (row == null) flight else flight.copy(rowVersion = row.rowVersion,
                    returnToRamps = flight.returnToRamps.filterNot { it.id == latest.id } + listOfNotNull(original))
                val input = row?.let { Json.decodeFromString<SaveFlightReturnToRampRequest>(it.inputJson) } ?: latest.input()
                check(input.departure == null)
                val draft = (original ?: latest).rtrDraft(catalogs, stationTimeZone(flight.stationTimeZoneId), input)
                ReturnEdit(reviewed, draft, draft.fingerprint(), row?.changeId)
            }.getOrNull() // Leave the summary and explicit update/review path available.
        } ?: return null
    }
    val draft = current.draft.withReturnPreviews { kind, workId, fileId, version ->
        loadAttachment(current.draft.id, kind, workId, fileId, version)
    }
    val eligible = available && latest.id == draft.id && latest.sequence == draft.sequence &&
        (row == null || row.changeId == current.changeId)
    val baseline = current.reviewed.returnToRamps.firstOrNull { it.id == draft.id }
    return OpenReturnEditor(draft, current.reviewed, baseline, edit != null, eligible) { value ->
        edit = if (value.fingerprint() == current.original) null else current.copy(draft = value)
    }
}

/** A downloaded thumbnail or private file URI must not create a business edit or overwrite typing. */
@Composable
internal fun FlightRtrDraft.withReturnPreviews(
    loadAttachment: suspend (String, String, String, String) -> String?,
): FlightRtrDraft {
    val files = work.services.flatMap { row -> row.attachments.map { Triple("services", row.id, it) } } +
        work.tasks.flatMap { row -> row.attachments.map { Triple("tasks", row.id, it) } }
    if (files.isEmpty()) return this
    val previews = remember(id) { mutableStateMapOf<String, String>() }
    LaunchedEffect(id, files.map { it.third.id to it.third.uploadedAtUtc }) {
        for ((kind, recordId, attachment) in files) {
            if (attachment.uri.isNotBlank() || attachment.id in previews) continue
            try {
                val uri = loadAttachment(kind, recordId, attachment.id, attachment.uploadedAtUtc.orEmpty()) ?: continue
                previews[attachment.id] = uri
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) { /* Metadata and retained files remain available offline. */ }
        }
    }
    if (previews.isEmpty()) return this
    fun media(items: List<FlightAttachmentDraft>) = items.map { item ->
        previews[item.id]?.let { item.copy(uri = it) } ?: item
    }
    return copy(work = work.copy(
        services = work.services.map { it.copy(attachments = media(it.attachments)) },
        tasks = work.tasks.map { it.copy(attachments = media(it.attachments)) },
    ))
}
