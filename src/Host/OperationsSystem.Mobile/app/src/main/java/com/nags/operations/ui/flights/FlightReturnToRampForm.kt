package com.nags.operations.ui.flights

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.nags.operations.R
import com.nags.operations.data.*
import com.nags.operations.data.db.entities.FlightReturnToRampPendingEntity
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind
import com.nags.operations.ui.util.operationLocalTime
import com.nags.operations.ui.util.stationTimeZone
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import java.util.Base64
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** Each occurrence owns its work and local picker state; no normal-flight entry is reused. */
@Serializable
internal data class FlightRtrDraft(
    val id: String = UUID.randomUUID().toString(), val sequence: Int,
    val arrival: FlightWorkPeriod = FlightWorkPeriod(), val arrivalRemarks: String = "",
    val departure: FlightWorkPeriod = FlightWorkPeriod(), val departureRemarks: String = "",
    val work: FlightWorkDrafts = FlightWorkDrafts(), val signature: String = "", val signedAtUtc: String? = null,
    val removeSignature: Boolean = false,
) {
    fun input(zone: ZoneId) = SaveFlightReturnToRampRequest(
        FlightReturnToRampArrivalInput(arrivalInputTime(arrival.start, arrival.originalStartUtc, zone), arrivalRemarks),
        departure.start.takeIf(String::isNotBlank)?.let {
            FlightReturnToRampDepartureInput(arrivalInputTime(it, departure.originalStartUtc, zone), departureRemarks,
                signatureSignedAtUtc = signedAtUtc, removeSignature = removeSignature)
        }, work.services.map { FlightReturnToRampServiceInput(it.id, it.serviceInput(zone)) },
        work.tasks.map { FlightReturnToRampTaskInput(it.id, it.taskInput(zone)) }).normalized()

    fun fingerprint() = Json.encodeToString(copy(work = FlightWorkDrafts())) +
        serviceEditorFingerprint(work.services, work.tasks, emptyList())
}

internal fun FlightReturnToRampRecord.rtrDraft(catalogs: FlightOperationsCatalogs, zone: ZoneId,
    input: SaveFlightReturnToRampRequest = input()) = FlightRtrDraft(id, sequence,
    FlightWorkPeriod(operationLocalTime(input.arrival.arrivedAtUtc, zone), originalStartUtc = input.arrival.arrivedAtUtc),
    input.arrival.remarks.orEmpty(),
    FlightWorkPeriod(input.departure?.let { operationLocalTime(it.departedAtUtc, zone) }.orEmpty(),
        originalStartUtc = input.departure?.departedAtUtc), input.departure?.remarks.orEmpty(),
    FlightWorkDrafts(input.services.map { entry ->
        val old = services.firstOrNull { it.id == entry.recordId && it.serviceId == entry.input.serviceId }
        entry.input.toEditorDraft(entry.recordId, old?.serviceName ?: catalogs.services.firstOrNull { it.id == entry.input.serviceId }?.name.orEmpty(), old, catalogs, zone)
    }, input.tasks.map { it.input.toTaskEditorDraft(it.recordId, tasks.firstOrNull { old -> old.id == it.recordId }, catalogs, zone) }),
    signedAtUtc = input.departure?.signatureSignedAtUtc ?: signatureSignedAtUtc,
    removeSignature = input.departure?.removeSignature == true)

/** Validate through the same service/task editors with the occurrence's own actual-time bounds. */
internal fun FlightRtrDraft.errors(flight: FlightDetail, catalogs: FlightOperationsCatalogs, zone: ZoneId,
    baseline: FlightReturnToRampRecord?, occurrences: List<FlightReturnToRampRecord> = flight.returnToRamps,
    pendingDeparture: SaveFlightDepartureRequest? = null,
): Map<String, Map<String, Int>> {
    val input = input(zone)
    val synthetic = flight.copy(services = baseline?.services.orEmpty(), tasks = baseline?.tasks.orEmpty())
    val result = linkedMapOf<String, Map<String, Int>>()
    result["actuals"] = buildMap {
        input.validationErrors(flight.rowVersion, flight.allowedServiceIds?.toSet(), taskResourceCatalogs(catalogs), baseline)
            .filter { it.startsWith("arrival") || it.startsWith("departure") || it in setOf("work", "rowVersion") }
            .forEach { put(it, if (it == "work") R.string.rtr_form_work_required else R.string.rtr_form_invalid_actuals) }
        for (issue in flight.returnToRampTimelineIssues(id, input, occurrences, baseline, pendingDeparture)) {
            put(issue.name, when (issue) {
                ReturnToRampTimelineIssue.ArrivalAfterFlightDeparture -> R.string.rtr_form_after_flight_departure
                ReturnToRampTimelineIssue.ArrivalAfterPreviousDeparture -> R.string.rtr_form_after_previous_departure
                ReturnToRampTimelineIssue.DepartureBeforeNextArrival -> R.string.rtr_form_before_next_arrival
            })
        }
    }
    work.services.forEach { item ->
        val previous = baseline?.services?.firstOrNull { it.id == item.id }
        val unchanged = previous != null && serviceInputFingerprint(previous.input()) == serviceInputFingerprint(item.serviceInput(zone))
        result[item.id] = if (unchanged) emptyMap() else serviceEditorValidation(item, item.serviceInput(zone), synthetic,
            catalogs, flight.rowVersion, input.arrival.arrivedAtUtc, input.departure?.departedAtUtc)
    }
    serviceActualBoundsValidation(work.services, zone, input.arrival.arrivedAtUtc, input.departure?.departedAtUtc)
        .forEach { (id, fields) -> result[id] = result[id].orEmpty() + fields }
    if (input.departure != null) {
        departureServiceCompletionValidation(work.services, emptyList(), emptyList(), emptyList(), zone)
            .forEach { (id, fields) -> result[id] = result[id].orEmpty() + fields }
    }
    work.tasks.forEach { item -> result[item.id] = taskEditorValidation(item, item.taskInput(zone), synthetic,
        catalogs, flight.rowVersion, input.arrival.arrivedAtUtc, input.departure?.departedAtUtc) }
    val overlaps = serviceOverlapValidation(work.services, zone, work.services.map { it.id }.toSet())
    overlaps.forEach { (id, fields) -> result[id] = result[id].orEmpty() + fields }
    return result.filterValues { it.isNotEmpty() }
}

/** Default the wheel to a selectable minute strictly after the last recorded departure. */
internal fun FlightDetail.nextReturnArrival(
    occurrences: List<FlightReturnToRampRecord>, pendingDeparture: SaveFlightDepartureRequest?, zone: ZoneId,
    now: Instant = Instant.now(),
): FlightWorkPeriod {
    val latest = occurrences.maxByOrNull { it.sequence }?.departedAtUtc
        ?.let { flightWorkTimeBounds(it, null).lowerUtc } ?: returnToRampDepartureBoundary(pendingDeparture)
    val earliest = latest?.truncatedTo(ChronoUnit.MINUTES)?.plusSeconds(60)
    return seedBlankWorkStart(FlightWorkPeriod(), zone, FlightWorkTimeBounds(lowerUtc = earliest), now)
}

internal fun FlightWorkDrafts.readyForReturnDeparture(catalogs: FlightOperationsCatalogs): Boolean =
    (services.isNotEmpty() || tasks.isNotEmpty()) &&
        services.all { it.period.start.isNotBlank() && it.period.end.isNotBlank() && it.employees.none { staff -> staff.period.end.isBlank() } } &&
        tasks.all { it.period.start.isNotBlank() && it.period.end.isNotBlank() && !it.hasOpenPeriods(catalogs) }

@Composable
internal fun FlightRtrFields(draft: FlightRtrDraft, flight: FlightDetail, catalogs: FlightOperationsCatalogs,
    enabled: Boolean, attempted: Boolean, baseline: FlightReturnToRampRecord? = null,
    savedSignature: ByteArray? = null, signatureLoading: Boolean = false, onRetrySignature: () -> Unit = {},
    onChange: (FlightRtrDraft) -> Unit, onRemove: (() -> Unit)? = null,
    openArrivalImmediately: Boolean = false,
    occurrences: List<FlightReturnToRampRecord> = flight.returnToRamps,
    pendingDeparture: SaveFlightDepartureRequest? = null,
    onSave: (() -> Unit)? = null, saveEnabled: Boolean = enabled,
    recorded: FlightReturnToRampRecord? = null,
    workRecord: FlightReturnToRampRecord? = recorded,
    loadCustomerLogo: (String) -> Flow<ByteArray?>,
    initialWorkTarget: String? = null,
    reviewing: Boolean = false,
) {
    val zone = stationTimeZone(flight.stationTimeZoneId)
    val year = LocalDateTime.now(zone).year
    var picker by rememberSaveable(draft.id) { mutableStateOf<String?>(if (openArrivalImmediately) "arrival" else null) }
    val errors = if (attempted) draft.errors(flight, catalogs, zone, baseline, occurrences, pendingDeparture) else emptyMap()
    var firstArrival by rememberSaveable(draft.id) { mutableStateOf(openArrivalImmediately) }
    var arrivalEdits by rememberWorkEdits(draft.id)
    var departureEdits by rememberWorkEdits(draft.id)
    val arrivalTitle = stringResource(R.string.work_form_return_title, draft.sequence)
    val departureTitle = stringResource(R.string.work_form_return_departure)
    val isNew = onRemove != null
    val isClosed = recorded?.isOpen == false
    val departing = draft.departure.start.isNotBlank()
    val readyForDeparture = draft.work.readyForReturnDeparture(catalogs)
    val input = draft.input(zone)
    val bounds = flightWorkTimeBounds(input.arrival.arrivedAtUtc, input.departure?.departedAtUtc)
    fun clearDeparture() {
        onChange(draft.copy(departure = FlightWorkPeriod(), departureRemarks = "",
            signature = "", signedAtUtc = null, removeSignature = true,
            work = draft.work.undoActualEdits(departureEdits)))
        departureEdits = emptyList()
    }
    Column(verticalArrangement = Arrangement.spacedBy(19.dp)) {
        Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
            if (!reviewing) FlightSequenceTitle(arrivalTitle, when {
                isNew -> FlightSequenceStatus.Draft
                isClosed -> FlightSequenceStatus.Closed
                else -> FlightSequenceStatus.Open
            }, returnTitle = true)
            FlightFormValidation(if (attempted && draft.arrival.start.isBlank()) stringResource(R.string.rtr_form_invalid_actuals) else null) {
                FlightFormFieldGroup {
                    FlightWorkOptionalRemoval(isNew, draft.id, stringResource(R.string.rtr_form_remove),
                        onRemove = { onRemove?.invoke() }, compactDelete = true, enabled = enabled) {
                        FlightFormDateTimeField(draft.arrival.start, stringResource(R.string.sequence_return_arrival),
                            arrivalTitle, enabled = enabled, leadingPadding = 0.dp, onClick = { picker = "arrival" })
                    }
                    FlightFormDivider()
                    FlightFormRemarks(draft.arrivalRemarks, { onChange(draft.copy(arrivalRemarks = it)) },
                        stringResource(R.string.work_form_return_notes), enabled = enabled, inGroup = true)
                    if (workRecord?.localStatus == "pending") FlightRtrPendingSync()
                }
            }
            if (isNew && !departing && onSave != null) {
                FlightSequenceSave(stringResource(R.string.sequence_save_return, draft.sequence), enabled && saveEnabled, onSave)
            }
        }
        ActualWorkNotice(arrivalEdits)
        errors["actuals"]?.values?.distinct()?.forEach { message -> FlightFormValidation(stringResource(message)) { } }
        if (reviewing) {
            FlightRtrReviewWork(draft.work, flight, catalogs, zone, bounds, enabled, errors) {
                onChange(draft.copy(work = it))
            }
        } else FlightRtrWorkEditor(draft, workRecord, baseline, flight, catalogs, zone, bounds, enabled, errors,
            onChange, loadCustomerLogo, initialWorkTarget)
        Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
            FlightSequenceTitle(departureTitle)
            ActualWorkNotice(departureEdits)
            if (!departing && !readyForDeparture) {
                val empty = draft.work.services.isEmpty() && draft.work.tasks.isEmpty()
                FlightSequenceLocks(listOf(stringResource(R.string.sequence_actual_departure) to
                    stringResource(if (empty) R.string.sequence_complete_work else R.string.sequence_finish_open_work)))
            } else if (!departing) FlightFormFieldGroup {
                FlightWorkAddRow(stringResource(R.string.operations_actual_departure),
                    enabled = enabled, onClick = { picker = "departure" })
            } else FlightFormFieldGroup {
                FlightWorkOptionalRemoval(baseline?.departedAtUtc == null, "${draft.id}:departure",
                    stringResource(R.string.work_remove_item, stringResource(R.string.operations_actual_departure)),
                    onRemove = ::clearDeparture,
                    enabled = enabled, compactDelete = true) {
                    FlightFormDateTimeField(draft.departure.start, stringResource(R.string.operations_departure),
                        departureTitle, enabled = enabled, leadingPadding = 0.dp, onClick = { picker = "departure" })
                }
                FlightFormDivider()
                FlightSignatureField(draft.signature, !draft.removeSignature && (baseline?.hasSignature == true || savedSignature != null), savedSignature,
                    loading = signatureLoading, enabled = enabled, onOpen = { picker = "signature" })
                FlightFormDivider()
                FlightFormRemarks(draft.departureRemarks, { onChange(draft.copy(departureRemarks = it)) },
                    stringResource(R.string.operations_departure_remarks), enabled = enabled,
                    heading = stringResource(R.string.operations_departure_remarks), inGroup = true)
            }
            if (departing && !isClosed && onSave != null) {
                FlightSequenceSave(stringResource(R.string.sequence_close_return, draft.sequence), enabled && saveEnabled, onSave)
            }
            if (!isClosed && !reviewing) {
                FlightSequenceLocks(listOf(stringResource(R.string.work_form_return_title, draft.sequence + 1) to
                    stringResource(R.string.sequence_close_previous, draft.sequence)))
            }
        }
    }
    if (picker == "arrival" || picker == "departure") {
        val arrival = picker == "arrival"
        val period = remember(arrival, draft.id, zone) {
            if (arrival) draft.arrival else {
                val ends = input.services.mapNotNull { it.input.endUtc } + input.tasks.mapNotNull { it.input.endUtc }
                val last = ends.mapNotNull { flightWorkTimeBounds(it, null).lowerUtc }.maxOrNull() ?: bounds.lowerUtc
                seedBlankWorkStart(draft.departure, zone, FlightWorkTimeBounds(lowerUtc = last))
            }
        }
        val value = runCatching { LocalDateTime.parse(period.start) }.getOrElse { LocalDateTime.now(zone).withSecond(0).withNano(0) }
        FlightFormDateTimeSheet(value, year, zone, title = if (arrival) arrivalTitle else departureTitle,
            onValueChange = {
                firstArrival = false
                val updated = period.copy(start = it.toString())
                val time = arrivalInputTime(updated.start, updated.originalStartUtc, zone)
                val previous = if (arrival) arrivalEdits else departureEdits
                val adjusted = draft.work.undoActualEdits(previous).fitActual(arrival, time, zone)
                if (arrival) arrivalEdits = adjusted.edits else departureEdits = adjusted.edits
                onChange(if (arrival) draft.copy(arrival = updated, work = adjusted.work)
                    else draft.copy(departure = updated, work = adjusted.work))
            },
            onClear = if (!arrival && departing && baseline?.departedAtUtc == null) ::clearDeparture else null,
            onDismiss = {
                picker = null
                if (firstArrival) onRemove?.invoke()
            })
    }
    if (picker == "signature") FlightSignatureSheet(draft.signature, !draft.removeSignature && (baseline?.hasSignature == true || savedSignature != null),
        savedSignature, loading = signatureLoading, onRetry = onRetrySignature,
        onValueChange = { onChange(draft.copy(signature = it, signedAtUtc = Instant.now().toString(), removeSignature = false)) }, onDismiss = { picker = null })
}

@Composable
internal fun FlightRtrUpdateForm(flight: FlightDetail, record: FlightReturnToRampRecord,
    catalogs: FlightOperationsCatalogs, loadLogo: (String) -> Flow<ByteArray?>,
    pending: FlightReturnToRampPendingEntity?,
    connected: Boolean,
    loadInput: suspend () -> SaveFlightReturnToRampRequest?, loadSignature: suspend (FlightDetail) -> ByteArray?,
    loadAttachment: suspend (String, String, String, String) -> String?,
    onSave: suspend (FlightDetail, String, SaveFlightReturnToRampRequest, FlightReturnToRampRecord) -> Unit,
    onSaveReviewed: suspend (FlightDetail, String, String, SaveFlightReturnToRampRequest, FlightReturnToRampRecord) -> Unit,
    onDiscardReviewed: suspend (String, String) -> Unit,
    onReload: suspend () -> FlightDetail, onClose: () -> Unit,
    currentFlight: FlightDetail = flight,
    pendingReturns: List<FlightReturnToRampPendingEntity> = emptyList(),
    pendingDeparture: SaveFlightDepartureRequest? = null,
    initialWorkTarget: String? = null,
) {
    val zone = stationTimeZone(flight.stationTimeZoneId)
    val reviewing = pending?.status?.let { it != "pending" } == true
    val recordedBaseline = remember(pending?.reviewedOccurrenceJson) {
        pending?.reviewedOccurrenceJson?.let { Json.decodeFromString<FlightReturnToRampRecord>(it) }
    }
    val entryFlight = remember(flight, pending) {
        if (pending == null || reviewing) flight else flight.copy(rowVersion = pending.rowVersion,
            returnToRamps = flight.returnToRamps.filterNot { it.id == record.id } + listOfNotNull(recordedBaseline))
    }
    var draftJson by rememberSaveable { mutableStateOf(Json.encodeToString(record.rtrDraft(catalogs, zone))) }
    var baseline by rememberSaveable { mutableStateOf(Json.decodeFromString<FlightRtrDraft>(draftJson).fingerprint()) }
    var reviewedJson by rememberSaveable { mutableStateOf(Json.encodeToString(entryFlight)) }
    var cachedReview by rememberSaveable { mutableStateOf(flight.fromCache) }
    var initialized by rememberSaveable { mutableStateOf(false) }
    var localDiscarded by rememberSaveable { mutableStateOf(false) }
    var useLocalSignature by rememberSaveable { mutableStateOf(false) }
    val reviewed = remember(reviewedJson) { Json.decodeFromString<FlightDetail>(reviewedJson) }
    val occurrences = reviewed.withPendingReturns(pendingReturns).returnToRamps
    val onlineRecord = reviewed.returnToRamps.firstOrNull { it.id == record.id }
    val draft = remember(draftJson) { Json.decodeFromString<FlightRtrDraft>(draftJson) }
    var saving by remember { mutableStateOf(false) }
    var ready by remember { mutableStateOf(false) }
    var loadAttempt by remember { mutableStateOf(0) }
    var attempted by rememberSaveable { mutableStateOf(false) }
    var error by rememberSaveable { mutableStateOf<String?>(null) }
    var localSignature by remember { mutableStateOf<ByteArray?>(null) }
    var onlineSignature by remember { mutableStateOf<ByteArray?>(null) }
    var signatureLoading by remember { mutableStateOf(false) }
    var signatureRetry by remember { mutableStateOf(0) }
    var discard by rememberSaveable { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val validation = rememberFlightFormValidationState()
    val media = rememberFlightMediaSession()
    fun update(value: FlightRtrDraft) {
        if (draft.departure.start.isNotBlank() && value.departure.start.isBlank()) {
            useLocalSignature = false
            localSignature = null
        }
        draftJson = Json.encodeToString(value)
    }
    LaunchedEffect(record.id, loadAttempt) {
        ready = false
        error = null
        try {
            val input = if (localDiscarded) null else loadInput()
            if (pending != null && !localDiscarded) checkNotNull(input) { "The saved RTR changed. Reopen it before reviewing." }
            val latest = if (reviewing && !initialized) onReload() else reviewed
            val online = latest.returnToRamps.firstOrNull { it.id == record.id }
            localSignature = input?.departure?.signatureContent?.let { Base64.getDecoder().decode(it) }
            if (!initialized) {
                val staged = if (reviewing && input != null) mergeReturnToRampReview(online, input, recordedBaseline)
                    else input ?: online?.input() ?: record.input()
                val restored = (online ?: record).rtrDraft(catalogs, zone, staged)
                update(restored)
                baseline = restored.fingerprint()
                useLocalSignature = staged.departure?.signatureContent != null
                reviewedJson = Json.encodeToString(latest)
                cachedReview = latest.fromCache
                initialized = true
            }
            ready = true
            error = null
        } catch (cancelled: CancellationException) { throw cancelled }
        catch (failure: Exception) { error = failure.userMessage() }
    }
    // Preview retries must leave the draft and any queued signature untouched.
    LaunchedEffect(ready, onlineRecord, signatureRetry) {
        if (!ready || onlineRecord?.hasSignature != true) return@LaunchedEffect
        signatureLoading = true
        try { onlineSignature = loadSignature(reviewed) }
        catch (cancelled: CancellationException) { throw cancelled }
        catch (_: Exception) { onlineSignature = null }
        finally { signatureLoading = false }
    }
    val changed = draft.fingerprint() != baseline
    val eligible = (onlineRecord?.let { reviewed.canEditReturnToRamp(it) }
        ?: reviewed.canAddReturnToRamp(pendingDeparture = pendingDeparture)) &&
        (!currentFlight.isApprovalLocked || record.sequence > currentFlight.approvedReturnToRampSequence)
    val enabled = ready && eligible && !saving
    val close = { media.clear(); onClose() }
    val title = stringResource(if (reviewing) R.string.rtr_review_title else R.string.rtr_form_number, record.sequence)
    fun discardSavedReturn() {
        if (saving || localDiscarded || !ready) return
        saving = true
        error = null
        scope.launch {
            try {
                onDiscardReviewed(record.id, checkNotNull(pending).changeId)
                val reset = onlineRecord?.rtrDraft(catalogs, zone) ?: FlightRtrDraft(id = record.id, sequence = record.sequence)
                update(reset)
                baseline = reset.fingerprint()
                useLocalSignature = false
                localSignature = null
                localDiscarded = true
                attempted = false
                androidx.compose.runtime.withFrameNanos { }
                validation.revealTarget("rtr-discarded")
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (failure: Exception) {
                error = failure.userMessage()
                androidx.compose.runtime.withFrameNanos { }
                validation.revealTarget("rtr-save-error")
            } finally { saving = false }
        }
    }
    val retry = reviewing && !ready && error != null
    val done = reviewing && localDiscarded && !changed
    val readOnly = reviewing && ready && (!eligible || pending.attemptInputJson != null)
    val finishRecording = stringResource(R.string.service_finish_recording)
    val reviewBar = if (!reviewing) null else FlightReviewBar(
        title = title,
        action = when {
            retry -> stringResource(R.string.review_try_again)
            done -> stringResource(R.string.review_done)
            readOnly -> stringResource(R.string.review_back_flight)
            else -> stringResource(R.string.sequence_save_return, record.sequence)
        },
        icon = when {
            retry -> Icons.Outlined.Sync
            readOnly && !done -> Icons.AutoMirrored.Filled.ArrowBack
            else -> Icons.Filled.Check
        },
        tone = if (done || readOnly) ReviewTone.Neutral else ReviewTone.Success,
        onDiscard = if (ready && !localDiscarded && pending.attemptInputJson == null) ::discardSavedReturn else null,
        discardMessage = stringResource(R.string.rtr_review_discard, record.sequence),
        hideAction = !ready && error == null,
    )
    FlightRecordingFormScaffold(reviewed, title, stringResource(R.string.operations_save),
        loadLogo, onRequestClose = { if (!saving) { if (changed) discard = true else close() } },
        saveEnabled = !saving && (retry || done || readOnly || enabled && (changed || reviewing && !localDiscarded)),
        saveLoading = saving, compact = true, navigationIcon = Icons.AutoMirrored.Filled.ArrowBack,
        headerTitle = title, validationState = validation, identityContent = {}, review = reviewBar,
        onSave = save@{
            if (retry) {
                loadAttempt++
                return@save
            }
            if (done || readOnly) {
                if (changed) discard = true else close()
                return@save
            }
            if (reviewing && media.hasActiveRecording) {
                error = finishRecording
                scope.launch {
                    androidx.compose.runtime.withFrameNanos { }
                    validation.revealTarget("rtr-save-error")
                }
                return@save
            }
            attempted = true
            val fields = draft.errors(reviewed, catalogs, zone, onlineRecord, occurrences, pendingDeparture)
            if (fields.isEmpty() && !media.hasActiveRecording) {
                saving = true; error = null
                scope.launch {
                    try {
                        val png = when {
                            draft.departure.start.isBlank() || draft.removeSignature -> null
                            draft.signature.isNotBlank() -> withContext(Dispatchers.Default) { signaturePngContent(draft.signature) }
                            useLocalSignature && !localDiscarded -> localSignature?.let { Base64.getEncoder().encodeToString(it) }
                                ?: error("The saved signature is unavailable. Select it again before saving.")
                            else -> null
                        }
                        val input = draft.input(zone).let { it.copy(departure = it.departure?.copy(signatureContent = png)) }
                        val preview = draft.preview(reviewed, catalogs, onlineRecord).let {
                            if (png != null && input.departure != null) it.copy(hasSignature = true, signatureSignedAtUtc = input.departure.signatureSignedAtUtc) else it
                        }
                        if (reviewing && !localDiscarded) onSaveReviewed(reviewed, draft.id, checkNotNull(pending).changeId, input, preview)
                        else onSave(reviewed, draft.id, input, preview)
                        close()
                    } catch (cancelled: CancellationException) { throw cancelled }
                    catch (failure: Exception) {
                        error = failure.userMessage()
                        androidx.compose.runtime.withFrameNanos { }
                        validation.revealTarget("rtr-save-error")
                    } finally { saving = false }
                }
            } else scope.launch { androidx.compose.runtime.withFrameNanos { }; validation.revealFirstError() }
        }) {
        if (ready || !reviewing) error?.let {
            InlineNotice(it, modifier = Modifier.flightFormNavigationTarget("rtr-save-error"), kind = InlineNoticeKind.Error)
        }
        if (!ready && reviewing) FlightRtrReviewLoading(record.sequence, error)
        else if (!ready) {
            if (error == null) CircularProgressIndicator()
            else TextButton(onClick = { loadAttempt++ }) { Text(stringResource(R.string.flights_retry)) }
        }
        if (ready) CompositionLocalProvider(LocalFlightMediaSession provides media) content@{
            if (reviewing) {
                if (!done) FlightReviewConnection(connected, cachedReview, hasPublishedTarget = onlineRecord != null, editable = !readOnly)
                if (localDiscarded) Column(Modifier.flightFormNavigationTarget("rtr-discarded")) {
                    FlightReviewDiscarded(onlineRecord != null)
                } else {
                    val display = if (readOnly) record.rtrDraft(catalogs, zone) else draft
                    FlightRtrReviewSummary(reviewed, onlineRecord, display, catalogs, zone, cachedReview || !connected,
                        readOnly, checkNotNull(pending), onlineSignature, localSignature.takeIf { useLocalSignature }) {
                        FlightRtrReadOnlyReview(reviewed, it, catalogs, onlineSignature, loadAttachment)
                    }
                }
                if (readOnly && localDiscarded && onlineRecord == null) return@content
                FlightReviewLocalHeading(pending.savedAtUtc, zone, changed, readOnly = readOnly, discarded = localDiscarded)
                if (readOnly) {
                    val detail = if (localDiscarded) checkNotNull(onlineRecord) else
                        record.copy(localStatus = pending.status, localSavedAtUtc = pending.savedAtUtc)
                    FlightRtrReadOnlyReview(reviewed, detail, catalogs, localSignature ?: onlineSignature, loadAttachment, onlineRecord)
                    return@content
                }
            }
            // The editor snapshot omits localStatus. Follow the live queue even while editing.
            val saved = if (reviewing) pending else pendingReturns.firstOrNull { it.occurrenceId == record.id }
            val latest = currentFlight.returnToRamps.firstOrNull { it.id == record.id }
            val workRecord = when {
                localDiscarded -> onlineRecord
                reviewing -> null // The local merge stays editable inline alongside the read-only online cards.
                saved != null -> occurrences.firstOrNull { it.id == record.id }
                else -> latest ?: record
            }
            FlightRtrFields(draft.withReturnPreviews(loadAttachment), reviewed, catalogs, enabled = enabled, attempted = attempted,
                baseline = onlineRecord, savedSignature = when {
                    draft.removeSignature -> null
                    useLocalSignature && !localDiscarded -> localSignature
                    else -> onlineSignature
                },
                signatureLoading = signatureLoading, onRetrySignature = { signatureRetry++ },
                onChange = ::update, occurrences = occurrences, pendingDeparture = pendingDeparture,
                recorded = record, workRecord = workRecord, loadCustomerLogo = loadLogo,
                initialWorkTarget = initialWorkTarget, reviewing = reviewing)
            if (!reviewing) {
                FlightRtrSubmissionNote(latest ?: record, zone, saved ?: pending.takeIf { latest == null })
            }
        }
    }
    if (discard) FlightFormDiscardDialog(stringResource(R.string.operations_discard_title),
        onDismiss = { discard = false }, onDiscard = close)
}

/** Reuse the submitted cards so the complete recorded RTR, including work, can be compared read-only. */
@Composable
private fun FlightRtrReadOnlyReview(flight: FlightDetail, record: FlightReturnToRampRecord,
    catalogs: FlightOperationsCatalogs, signature: ByteArray?,
    loadAttachment: suspend (String, String, String, String) -> String?,
    baseline: FlightReturnToRampRecord? = null) {
    if (record.localStatus == null) FlightSequenceTitle(stringResource(R.string.work_form_return_title, record.sequence),
        if (record.isOpen) FlightSequenceStatus.Open else FlightSequenceStatus.Closed, returnTitle = true)
    FlightSavedDetailsCard {
        FlightRtrSummary(record, flight)
        if (record.hasSignature) {
            FlightFormDivider()
            val preview = rememberSignatureBitmap(signature)
            ActualValueRow(stringResource(R.string.actual_signature), stringResource(R.string.actual_signed)) {
                if (preview != null) Image(preview, stringResource(R.string.operations_signature_title),
                    Modifier.size(width = 88.dp, height = 34.dp))
            }
        }
    }
    FlightRtrWorkSummary(record, flight, catalogs, loadAttachment, baseline)
    FlightRtrSubmissionNote(record, stationTimeZone(flight.stationTimeZoneId))
}

@Composable
internal fun FlightRtrSubmissionNote(record: FlightReturnToRampRecord, zone: ZoneId,
    pending: FlightReturnToRampPendingEntity? = null, onUpdate: (() -> Unit)? = null) {
    val savedAt = pending?.savedAtUtc ?: record.localSavedAtUtc
    FlightSubmissionNote(record.createdByDisplayName ?: record.receivedByFullName, savedAt ?: record.createdAtUtc, zone,
        savedLocally = savedAt != null, updatedByDisplayName = record.updatedByDisplayName.takeIf { savedAt == null },
        updatedAtUtc = record.updatedAtUtc, updateLabel = stringResource(R.string.rtr_form_update), onUpdate = onUpdate)
}

@Composable
internal fun FlightRtrWorkSummary(record: FlightReturnToRampRecord, flight: FlightDetail, catalogs: FlightOperationsCatalogs,
    loadAttachment: suspend (String, String, String, String) -> String?,
    baseline: FlightReturnToRampRecord? = null, onUpdate: ((String) -> Unit)? = null) {
    if (record.services.isEmpty() && record.tasks.isEmpty()) return
    val zone = stationTimeZone(flight.stationTimeZoneId)
    val work = record.rtrDraft(catalogs, zone).withReturnPreviews(loadAttachment).work
    val (services, tasks) = record.workMetadata(flight, baseline)
    FlightRtrWorkSections(work, services, tasks, flight, catalogs, zone, onUpdate = onUpdate)
}

@Composable
internal fun FlightRtrSummary(record: FlightReturnToRampRecord, flight: FlightDetail) {
    val zone = stationTimeZone(flight.stationTimeZoneId)
    ActualValueRow(stringResource(R.string.sequence_return_arrival), actualFormTime(record.arrivedAtUtc, zone))
    ActualRemarksRow(record.arrivalRemarks)
    FlightFormDivider()
    ActualValueRow(stringResource(R.string.operations_departure), record.departedAtUtc?.let { actualFormTime(it, zone) } ?: "—")
    ActualRemarksRow(record.departureRemarks)
    if (record.localStatus == "pending") FlightRtrPendingSync()
}

@Composable
private fun FlightRtrPendingSync() {
    FlightFormDivider()
    SubmittedWorkPending("pending", null)
}

/** Private local summary uses catalog names and preserves published authors when correcting work. */
internal fun FlightRtrDraft.preview(flight: FlightDetail, catalogs: FlightOperationsCatalogs,
    baseline: FlightReturnToRampRecord? = null): FlightReturnToRampRecord {
    val input = input(stationTimeZone(flight.stationTimeZoneId))
    val now = Instant.now().toString()
    val actor = catalogs.stationStaff.firstOrNull { it.id.equals(flight.currentStaffMemberId, true) }
    val actorId = ""
    fun attachments(values: List<FlightServiceAttachmentInput>?) = values.orEmpty().map {
        FlightServiceAttachmentRecord(it.id, it.kind, it.fileName, it.contentType, 0, actorId, now)
    }
    val services = input.services.map { entry ->
        val old = baseline?.services?.firstOrNull { it.id == entry.recordId }; val value = entry.input
        val draft = work.services.first { it.id == entry.recordId }
        FlightServiceRecord(entry.recordId, value.serviceId, draft.serviceName, value.startUtc, value.endUtc,
            value.customerReferenceNumber, value.notes, old?.createdByUserId ?: actorId, old?.endedByUserId,
            old?.createdAtUtc ?: now, now, actorId, value.performers.map { person ->
                val staff = draft.employees.first { it.id == person.id }
                FlightServicePerformerRecord(person.id, person.staffMemberId, staff.employeeName, staff.employeeCode, person.startUtc, person.endUtc)
            }, true, true, attachments(value.attachments), true, true, old?.createdByDisplayName ?: actor?.fullName)
    }
    fun resources(values: List<SaveFlightTaskResourceRequest>, drafts: List<FlightResourceDraft>) = values.map { item ->
        val resource = drafts.first { it.id == item.id }
        FlightTaskResourceRecord(item.id, item.resourceId, resource.resourceName, resource.calculationType ?: if (item.quantity != null) 0 else 1,
            item.quantity, item.startUtc, item.endUtc, item.notes)
    }
    val tasks = input.tasks.map { entry ->
        val old = baseline?.tasks?.firstOrNull { it.id == entry.recordId }; val value = entry.input
        val draft = work.tasks.first { it.id == entry.recordId }
        FlightTaskRecord(entry.recordId, value.taskType, value.startUtc, value.endUtc, value.ataChapterId,
            draft.ataChapterCode, draft.ataChapterTitle, value.customerReferenceNumber, value.notes,
            value.performers.map { person -> val staff = draft.employees.first { it.id == person.id }
                FlightTaskPerformerRecord(person.id, person.staffMemberId, staff.employeeName, staff.employeeCode, person.startUtc, person.endUtc, person.notes) },
            resources(value.tools, draft.tools), resources(value.materials, draft.materials), resources(value.generalSupports, draft.generalSupports),
            attachments(value.attachments), old?.createdByUserId ?: actorId, old?.endedByUserId, old?.createdAtUtc ?: now,
            actorId, now, true, true, true, true, old?.createdByDisplayName ?: actor?.fullName)
    }
    return FlightReturnToRampRecord(id, sequence, input.arrival.arrivedAtUtc,
        baseline?.receivedByStaffMemberId ?: flight.currentStaffMemberId.orEmpty(), baseline?.receivedByFullName ?: actor?.fullName.orEmpty(),
        input.arrival.remarks, input.departure?.departedAtUtc, input.departure?.remarks,
        if (input.departure != null) flight.currentStaffMemberId else null, if (input.departure != null) actor?.fullName else null,
        input.departure != null && !removeSignature && (signature.isNotBlank() || baseline?.hasSignature == true),
        if (input.departure == null || removeSignature) null else signedAtUtc ?: baseline?.signatureSignedAtUtc,
        baseline?.createdByUserId ?: actorId, baseline?.createdAtUtc ?: now, actorId, if (signature.isBlank()) baseline?.updatedAtUtc else now,
        baseline?.createdByDisplayName ?: actor?.fullName, actor?.fullName, true, input.departure == null, services, tasks)
}

internal fun FlightDetail.withPendingReturns(rows: List<com.nags.operations.data.db.entities.FlightReturnToRampPendingEntity>): FlightDetail {
    val local = rows.filter { it.flightId == id }.map { it.preview(Json) }
    if (local.isEmpty()) return this
    val ids = local.map { it.id }.toSet()
    return copy(returnToRamps = (returnToRamps.filterNot { it.id in ids } + local).sortedBy { it.sequence })
}
