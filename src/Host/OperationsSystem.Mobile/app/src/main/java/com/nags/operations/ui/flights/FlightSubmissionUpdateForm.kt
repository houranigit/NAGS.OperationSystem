package com.nags.operations.ui.flights

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.PhoneAndroid
import androidx.compose.material.icons.outlined.SwapHoriz
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalLocale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.data.AircraftTypeCatalogItem
import com.nags.operations.data.ArrivalInputError
import com.nags.operations.data.FlightArrivalSubmission
import com.nags.operations.data.FlightDepartureSubmission
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightOperationReviewTarget
import com.nags.operations.data.LOCAL_ADHOC_VERSION
import com.nags.operations.data.PendingFlightResources
import com.nags.operations.data.SaveFlightArrivalRequest
import com.nags.operations.data.SaveFlightDepartureRequest
import com.nags.operations.data.arrivalEditable
import com.nags.operations.data.arrivalInputTime
import com.nags.operations.data.canUpdateArrivalSubmission
import com.nags.operations.data.canUpdateDepartureSubmission
import com.nags.operations.data.db.entities.FlightArrivalPendingEntity
import com.nags.operations.data.db.entities.FlightDeparturePendingEntity
import com.nags.operations.data.db.entities.FlightReturnToRampPendingEntity
import com.nags.operations.data.db.entities.FlightServicePendingEntity
import com.nags.operations.data.db.entities.FlightTaskPendingEntity
import com.nags.operations.data.departureEditable
import com.nags.operations.data.departureOverlapsFirstReturn
import com.nags.operations.data.isArrivalWindowRejection
import com.nags.operations.data.mergeArrivalReview
import com.nags.operations.data.mergeDepartureReview
import com.nags.operations.data.parentTimeRelaxesBounds
import com.nags.operations.data.requiresArrivalRemarks
import com.nags.operations.data.userMessage
import com.nags.operations.data.validationErrors
import com.nags.operations.data.visibleArrival
import com.nags.operations.data.visibleDeparture
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind
import com.nags.operations.ui.util.operationLocalTime
import com.nags.operations.ui.util.stationTimeZone
import java.time.Instant
import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Base64
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** Attribution describes the original submission, independently of its operational ATA/ATD. */
@Composable
internal fun FlightSubmissionNote(name: String, submittedAt: String, zone: ZoneId, onUpdate: (() -> Unit)? = null, updateLabel: String? = null,
    needsReview: Boolean = false, updatedByDisplayName: String? = null, updatedAtUtc: String? = null, savedLocally: Boolean = false,
    attributionPrefix: Int = R.string.flight_submission_note_prefix, savedSummary: (@Composable () -> Unit)? = null) {
    val locale = LocalLocale.current.platformLocale
    val timestampTemplate = stringResource(R.string.flight_submission_timestamp)
    val timestamp = remember(submittedAt, zone, locale, timestampTemplate) {
        runCatching {
            val value = OffsetDateTime.parse(submittedAt).atZoneSameInstant(zone)
            String.format(locale, timestampTemplate,
                value.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale)),
                value.format(DateTimeFormatter.ofPattern("HH:mm", locale)))
        }.getOrDefault(submittedAt)
    }
    val updateTimestamp = remember(updatedAtUtc, zone, locale, timestampTemplate) {
        updatedAtUtc?.let { raw -> runCatching {
            val value = OffsetDateTime.parse(raw).atZoneSameInstant(zone)
            String.format(locale, timestampTemplate,
                value.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale)),
                value.format(DateTimeFormatter.ofPattern("HH:mm", locale)))
        }.getOrNull() }
    }
    val updatedBy = stringResource(R.string.flight_submission_note_updated_by)
    val prefix = stringResource(if (savedLocally) R.string.flight_actuals_saved_locally else attributionPrefix)
    val on = stringResource(R.string.flight_submission_note_on)
    val update = updateLabel ?: stringResource(R.string.flight_submission_update)
    val updateColor = if (needsReview) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary
    if (savedSummary != null) FlightSavedDetailsCard {
        savedSummary()
        if (onUpdate != null) {
            FlightFormDivider()
            Row(Modifier.fillMaxWidth().heightIn(min = 46.dp).clickable(role = Role.Button, onClick = onUpdate)
                .padding(horizontal = 14.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                Icon(Icons.Outlined.Edit, null, Modifier.size(16.dp), tint = updateColor)
                Text(update.removeSuffix("…"), color = updateColor, fontWeight = FontWeight.Medium,
                    fontSize = 13.5.sp, lineHeight = 18.sp)
            }
        }
    }
    Text(buildAnnotatedString {
        append(prefix)
        if (!savedLocally) withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { append(name) }
        append(on)
        withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { append(timestamp) }
        if (!updatedByDisplayName.isNullOrBlank() && updateTimestamp != null) {
            append(updatedBy)
            withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { append(updatedByDisplayName) }
            append(on)
            withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { append(updateTimestamp) }
        }
        append(".")
        if (onUpdate != null && savedSummary == null) {
            append(" ")
            withLink(LinkAnnotation.Clickable("update-submission", TextLinkStyles(style = SpanStyle(color = updateColor))) {
                onUpdate()
            }) { append(update) }
        }
    }, Modifier.fillMaxWidth().padding(horizontal = 14.dp),
        style = MaterialTheme.typography.bodySmall.copy(fontSize = 12.sp, lineHeight = 18.sp),
        color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
internal fun FlightCreationNote(flight: FlightDetail, zone: ZoneId, compact: Boolean = false) {
    if (flight.rowVersion == LOCAL_ADHOC_VERSION) return
    val name = flight.createdByDisplayName?.takeIf { it.isNotBlank() } ?: return
    if (compact) {
        val date = actualFormTime(flight.createdAtUtc, zone)
        val creator = stringResource(R.string.flight_creation_note_prefix) + name
        Text(if (date.isBlank()) creator else "$creator · $date", Modifier.fillMaxWidth().padding(horizontal = 5.dp),
            color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.5.sp, lineHeight = 17.sp)
    } else FlightSubmissionNote(name, flight.createdAtUtc, zone, attributionPrefix = R.string.flight_creation_note_prefix)
}

@Composable
internal fun FlightApprovalNote(flight: FlightDetail, zone: ZoneId) {
    if (!flight.isApprovalLocked) return
    val name = flight.approvedByDisplayName ?: return
    val approvedAt = flight.approvedAtUtc ?: return
    FlightSubmissionNote(name, approvedAt, zone, attributionPrefix = R.string.flight_approval_note_prefix)
}

@Composable
private fun FlightArrivalSubmission.AttributionNote(zone: ZoneId, currentStaffMemberId: String?) {
    FlightSubmissionNote(flightAttributionName(createdByDisplayName ?: submittedByEmployee.fullName, createdByUserId,
        submittedByEmployee.staffMemberId, currentStaffMemberId), createdAtUtc, zone,
        updatedByDisplayName = updatedByDisplayName?.let { flightAttributionName(it, updatedByUserId) },
        updatedAtUtc = updatedAtUtc, savedLocally = id.isBlank())
}

@Composable
private fun FlightDepartureSubmission.AttributionNote(zone: ZoneId, currentStaffMemberId: String?) {
    FlightSubmissionNote(flightAttributionName(createdByDisplayName ?: submittedByEmployee.fullName, createdByUserId,
        submittedByEmployee.staffMemberId, currentStaffMemberId), createdAtUtc, zone,
        updatedByDisplayName = updatedByDisplayName?.let { flightAttributionName(it, updatedByUserId) },
        updatedAtUtc = updatedAtUtc, savedLocally = id.isBlank())
}

// A review source contains only locally supplied values. Without a matching record to merge
// into, show the complete saved input. The repository still tracks sparse origins separately.
internal inline fun <reified T> actualEditorInput(saved: String, source: String?, mergeWithOnline: Boolean): T? {
    val raw = if (mergeWithOnline) source ?: saved else saved
    return runCatching { Json.decodeFromString<T>(raw) }.getOrNull()
}

/** Save only this actual and affected work. Other drafts remain mounted underneath. */
@Composable
internal fun FlightSubmissionUpdateForm(
    flight: FlightDetail,
    submissionId: String,
    isArrival: Boolean,
    aircraftTypes: List<AircraftTypeCatalogItem>,
    loadCustomerLogo: (String) -> Flow<ByteArray?>,
    pendingArrival: FlightArrivalPendingEntity?,
    pendingDeparture: FlightDeparturePendingEntity?,
    loadSignature: suspend (FlightDetail, FlightDeparturePendingEntity?) -> ByteArray?,
    onReview: suspend () -> FlightDetail,
    onSaveArrival: suspend (FlightDetail, SaveFlightArrivalRequest) -> Unit,
    onSaveDeparture: suspend (FlightDetail, SaveFlightDepartureRequest) -> Unit,
    onSaveWork: suspend (FlightDetail, ActualWorkCorrection) -> Unit,
    onSaveBatch: suspend (suspend () -> Unit) -> Unit,
    onClose: () -> Unit,
    connected: Boolean,
    reviewMode: Boolean = false,
    cachedReview: Boolean = false,
    reviewBatch: com.nags.operations.ui.sync.SavedBatch? = null,
    arrivalTimes: ArrivalReviewTimes? = null,
    currentApprovalLocked: Boolean = flight.isApprovalLocked,
    onSaveReviewed: suspend (FlightDetail, FlightOperationReviewTarget, suspend () -> Unit) -> Unit = { _, _, _ -> error("Review saving is unavailable.") },
    onDiscardReviewed: suspend (FlightOperationReviewTarget) -> Unit = { error("Review discard is unavailable.") },
    pendingReturns: List<FlightReturnToRampPendingEntity> = emptyList(),
    pendingServices: List<FlightServicePendingEntity> = emptyList(),
    pendingTasks: List<FlightTaskPendingEntity> = emptyList(),
    pendingResources: PendingFlightResources? = null,
    resourcesLoaded: Boolean = true,
    catalogs: FlightOperationsCatalogs,
    latestFlight: FlightDetail = flight,
) {
    val arrival = if (submissionId.isBlank()) flight.visibleArrival() else flight.arrivalSubmissions.firstOrNull { it.id.equals(submissionId, true) }
    val departure = if (submissionId.isBlank()) flight.visibleDeparture() else flight.departureSubmissions.firstOrNull { it.id.equals(submissionId, true) }
    val arrivalInput = remember(pendingArrival, arrival, reviewMode, submissionId) { pendingArrival?.let {
        actualEditorInput<SaveFlightArrivalRequest>(it.inputJson, it.reviewSourceInputJson,
            mergeWithOnline = arrival != null && (reviewMode || it.status != "pending"))
    }?.takeIf { reviewMode || it.targetSubmissionId.orEmpty().equals(submissionId, true) } }
    val departureInput = remember(pendingDeparture, departure, reviewMode, submissionId) { pendingDeparture?.let {
        actualEditorInput<SaveFlightDepartureRequest>(it.inputJson, it.reviewSourceInputJson,
            mergeWithOnline = departure != null && (reviewMode || it.status != "pending"))
    }?.takeIf { reviewMode || it.targetSubmissionId.orEmpty().equals(submissionId, true) } }
    val arrivalPending = pendingArrival?.takeIf { arrivalInput != null }
    val departurePending = pendingDeparture?.takeIf { departureInput != null }
    val zone = remember(flight.stationTimeZoneId) { stationTimeZone(flight.stationTimeZoneId) }
    val reviewing = reviewMode || (if (isArrival) arrivalPending?.status else departurePending?.status)?.let { it != "pending" } == true
    var localDiscarded by rememberSaveable { mutableStateOf(false) }
    var localApplied by rememberSaveable { mutableStateOf(reviewing) }
    val onlineArrivalInput = arrival?.let { SaveFlightArrivalRequest(it.ata, it.aircraftTypeId, it.aircraftTailNumber,
        it.customerWorkReferenceNumber, it.remarks, targetSubmissionId = submissionId.takeIf(String::isNotBlank)) }
        ?: SaveFlightArrivalRequest("", "", "", targetSubmissionId = submissionId.takeIf(String::isNotBlank))
    val onlineDepartureInput = departure?.let { SaveFlightDepartureRequest(it.atd, remarks = it.remarks,
        targetSubmissionId = submissionId.takeIf(String::isNotBlank)) }
        ?: SaveFlightDepartureRequest("", targetSubmissionId = submissionId.takeIf(String::isNotBlank))
    val initialArrival = if (reviewing && arrivalInput != null) mergeArrivalReview(onlineArrivalInput, arrivalInput)
        else arrivalInput ?: onlineArrivalInput
    val initialDeparture = if (reviewing && departureInput != null) mergeDepartureReview(onlineDepartureInput, departureInput)
        else departureInput ?: onlineDepartureInput
    var applyLocalSignature by rememberSaveable { mutableStateOf(!isArrival && departurePending?.signatureFile != null) }
    val initialTime = if (isArrival) initialArrival.ata else initialDeparture.atd
    var originalTime by rememberSaveable { mutableStateOf(initialTime) }
    var time by rememberSaveable { mutableStateOf(initialTime.takeIf(String::isNotBlank)?.let { operationLocalTime(it, zone) }.orEmpty()) }
    var aircraftId by rememberSaveable { mutableStateOf(initialArrival.aircraftTypeId) }
    var tail by rememberSaveable { mutableStateOf(initialArrival.aircraftTailNumber.uppercase(java.util.Locale.ROOT)) }
    var reference by rememberSaveable { mutableStateOf(initialArrival.customerWorkReferenceNumber.orEmpty().uppercase(java.util.Locale.ROOT)) }
    var remarks by rememberSaveable { mutableStateOf(if (isArrival) initialArrival.remarks.orEmpty() else initialDeparture.remarks.orEmpty()) }
    var signature by rememberSaveable { mutableStateOf("") }
    var signedAt by rememberSaveable { mutableStateOf(departureInput?.signatureSignedAtUtc.takeIf { applyLocalSignature }) }
    var reviewedJson by rememberSaveable { mutableStateOf(Json.encodeToString(flight.let { original ->
        if (!reviewing && isArrival && arrivalPending != null) {
            val reviewed = arrivalPending.reviewedArrivalJson?.let { runCatching { Json.decodeFromString<FlightArrivalSubmission?>(it) }.getOrNull() }
            original.copy(rowVersion = arrivalPending.rowVersion, arrivalSubmissions = original.arrivalSubmissions.map {
                if (it.id.equals(submissionId, true)) reviewed ?: it else it
            })
        } else if (!reviewing && !isArrival && departurePending != null) original.copy(rowVersion = departurePending.rowVersion,
            departureSubmissions = Json.decodeFromString(departurePending.reviewedDepartureJson))
        else original
    })) }
    val reviewed = remember(reviewedJson) { Json.decodeFromString<FlightDetail>(reviewedJson) }
    val inputTime = arrivalInputTime(time, originalTime, zone)
    val correction = remember(reviewed, isArrival, inputTime, zone, pendingServices, pendingTasks, pendingResources,
        catalogs, initialTime, reviewing) {
        actualWorkCorrection(reviewed, isArrival, inputTime, zone, pendingServices, pendingTasks,
            adjust = if (isArrival) !parentTimeRelaxesBounds(initialTime, inputTime, true)
                else inputTime != initialTime || reviewing,
            pendingResources = pendingResources, catalogs = catalogs)
    }
    val workError = correction.error
    val queuedArrivalTime = remember(pendingArrival?.inputJson, pendingArrival?.status, pendingArrival?.rowVersion) {
        pendingArrival?.takeIf { it.status == "pending" }?.let { row -> runCatching {
            Json.decodeFromString<SaveFlightArrivalRequest>(row.inputJson).takeIf { it.validationErrors(row.rowVersion).isEmpty() }?.ata
        }.getOrNull() }
    }
    val actualArrivalTime = queuedArrivalTime ?: reviewed.visibleArrival()?.ata
    val queuedDepartureTime = remember(pendingDeparture) {
        pendingDeparture?.takeIf { it.status == "pending" }?.let {
            runCatching { Json.decodeFromString<SaveFlightDepartureRequest>(it.inputJson).atd }.getOrNull()
        }
    }
    val departureBeforeArrival = runCatching {
        val from = if (isArrival) inputTime else actualArrivalTime
        val until = if (isArrival) queuedDepartureTime ?: reviewed.visibleDeparture()?.atd else inputTime
        OffsetDateTime.parse(until).toInstant() < OffsetDateTime.parse(from).toInstant()
    }.getOrDefault(false)
    val departureMissingArrival = !isArrival && actualArrivalTime.isNullOrBlank()
    fun arrivalValue() = SaveFlightArrivalRequest(inputTime, aircraftId, tail, reference, remarks,
        targetSubmissionId = submissionId.takeIf { it.isNotBlank() }).normalized()
    fun departureValue() = SaveFlightDepartureRequest(inputTime, remarks = remarks, targetSubmissionId = submissionId.takeIf { it.isNotBlank() }).normalized()
    val departureBeforeFirstReturn = !isArrival &&
        reviewed.departureOverlapsFirstReturn(departureValue(), reviewed.withPendingReturns(pendingReturns).returnToRamps)
    var baseline by rememberSaveable { mutableStateOf(if (isArrival) Json.encodeToString(arrivalValue()) else Json.encodeToString(departureValue())) }
    val changed = (if (isArrival) Json.encodeToString(arrivalValue()) else Json.encodeToString(departureValue())) != baseline || signature.isNotBlank()
    var saving by remember { mutableStateOf(false) }
    var saveError by rememberSaveable { mutableStateOf<String?>(null) }
    var attempted by rememberSaveable { mutableStateOf(false) }
    var reviewedChangeId by rememberSaveable { mutableStateOf<String?>(null) }
    val pendingChangeId = if (isArrival) arrivalPending?.changeId else departurePending?.changeId
    val reviewCardChangeId = rememberSaveable { mutableStateOf(pendingChangeId) }.value
    val pendingStatus = if (isArrival) arrivalPending?.status else departurePending?.status
    fun reviewTarget(): FlightOperationReviewTarget {
        val staged = if (isArrival) {
            val online = Json.decodeFromString<SaveFlightArrivalRequest>(baseline)
            Json.encodeToString(if (localApplied && arrivalInput != null) mergeArrivalReview(online, arrivalInput) else online)
        } else {
            val online = Json.decodeFromString<SaveFlightDepartureRequest>(baseline)
            val expected = if (localApplied && departureInput != null) mergeDepartureReview(online,
                departureInput.copy(signatureContent = if (departurePending?.signatureFile != null) "provided" else null)) else online
            Json.encodeToString(expected.copy(signatureContent = null))
        }
        return FlightOperationReviewTarget(if (isArrival) "arrival" else "departure", changeId = checkNotNull(reviewCardChangeId),
            useLocalSource = localApplied, stagedInputJson = staged)
    }

    val needsReview = pendingStatus != null && pendingStatus != "pending" && reviewedChangeId != pendingChangeId
    val eligible = if (isArrival) {
        if (submissionId.isBlank()) reviewed.arrivalEditable() else reviewed.canUpdateArrivalSubmission(submissionId)
    } else if (submissionId.isBlank()) reviewed.departureEditable() else reviewed.canUpdateDepartureSubmission(submissionId)
    val section = if (isArrival) "arrival" else "departure"
    val batch = reviewBatch?.takeIf {
        reviewing && reviewCardChangeId != null && reviewCardChangeId == pendingChangeId &&
            it.revisions[section] == reviewCardChangeId
    }
    val unconfirmed = batch?.unconfirmed == true
    val checkArrivalTime = isArrival && reviewing && !localDiscarded && arrivalPending?.error.isArrivalWindowRejection()
    val arrivalRequiredByWork = isArrival && pendingStatus == "failed" && arrivalPending?.reviewedArrivalJson in listOf(null, "null") &&
        (batch?.revisions.orEmpty().size > 1 || pendingDeparture != null || pendingServices.isNotEmpty())
    val enabled = eligible && !saving && !currentApprovalLocked && !unconfirmed && (isArrival || resourcesLoaded)
    var picker by rememberSaveable { mutableStateOf<String?>(null) }
    var confirmDiscard by rememberSaveable { mutableStateOf(false) }
    var confirmCanceled by rememberSaveable { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val validationState = rememberFlightFormValidationState()
    var validationRequest by remember { mutableIntStateOf(0) }
    LaunchedEffect(validationRequest) {
        if (validationRequest > 0) {
            withFrameNanos { }
            if (!validationState.revealFirstError()) validationState.revealTarget("submission-save-error")
        }
    }
    val errors = if (isArrival && (attempted || checkArrivalTime))
        arrivalValue().validationErrors(reviewed.rowVersion, reviewed.scheduledArrivalUtc) else emptySet()
    val aircraftAvailable = aircraftTypes.any { it.id.equals(aircraftId, true) }
    val requiredRemarksMissing = isArrival && reviewed.requiresArrivalRemarks() && remarks.isBlank()
    var savedPreview by remember { mutableStateOf<ByteArray?>(null) }
    var previewLoading by remember { mutableStateOf(false) }
    var onlineSignaturePreview by remember { mutableStateOf<ByteArray?>(null) }
    var previewRetry by remember { mutableIntStateOf(0) }
    val reviewedDeparture = if (submissionId.isBlank()) reviewed.visibleDeparture() else reviewed.departureSubmissions.firstOrNull { it.id.equals(submissionId, true) }
    val changesRecordedDeparture = !isArrival && (reviewedDeparture == null ||
        !runCatching { OffsetDateTime.parse(inputTime).isEqual(OffsetDateTime.parse(reviewedDeparture.atd)) }.getOrDefault(false) ||
        departureValue().remarks != reviewedDeparture.remarks || signature.isNotBlank() || applyLocalSignature)
    val incompleteServices = changesRecordedDeparture &&
        validateDepartureServices(reviewed.services, pendingServices, correction.services).isNotEmpty()
    val serviceCompletionMessage = stringResource(R.string.departure_services_incomplete)
    LaunchedEffect(reviewedDeparture, previewRetry) {
        if (reviewing && !isArrival && reviewedDeparture?.hasSignature == true) {
            try { onlineSignaturePreview = loadSignature(reviewed.copy(departureSubmissions = listOf(reviewedDeparture)), null) }
            catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) { onlineSignaturePreview = null }
        }
    }
    LaunchedEffect(reviewedDeparture, departurePending?.signatureFile, previewRetry, applyLocalSignature) {
        if (!isArrival && (reviewedDeparture?.hasSignature == true || applyLocalSignature)) {
            previewLoading = true
            savedPreview = null
            try { savedPreview = loadSignature(reviewed.copy(departureSubmissions = listOfNotNull(reviewedDeparture)), if (reviewing && !applyLocalSignature) null else departurePending) }
            catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) { /* A missing preview never removes the saved signature. */ }
            finally { previewLoading = false }
        }
    }
    val close = { if (!saving) { if (changed) confirmDiscard = true else onClose() }; Unit }
    BackHandler { close() }
    fun save(acknowledge: Boolean) {
        attempted = true
        if (!enabled) return
        if (inputTime.isBlank() || departureBeforeArrival || departureBeforeFirstReturn || departureMissingArrival || workError != null || requiredRemarksMissing ||
            isArrival && (errors.isNotEmpty() || !aircraftAvailable || arrivalValue().validationErrors(reviewed.rowVersion, reviewed.scheduledArrivalUtc).isNotEmpty())) {
            validationRequest++
            return
        }
        if (incompleteServices) {
            saveError = serviceCompletionMessage
            validationRequest++
            return
        }
        if (!acknowledge && reviewed.cancellationSubmissions.any {
            !it.submittedByEmployee.staffMemberId.equals(reviewed.currentStaffMemberId, true)
        }) { confirmCanceled = true; return }
        saving = true; saveError = null
        val arrivalSave = arrivalValue().copy(acknowledgeConflictingSubmission = acknowledge)
        val departureSave = departureValue().copy(acknowledgeConflictingSubmission = acknowledge)
        val ink = signature
        val inkSignedAt = signedAt
        val retainedSignaturePreview = savedPreview.takeIf { applyLocalSignature }
        scope.launch {
            try {
                // Review may replace the old queue row inside its transaction. Load its private PNG first,
                // including after recreation when only the saved local-signature choice remains in UI state.
                val preparedDeparture = if (!isArrival) {
                    val png = if (ink.isNotBlank()) withContext(Dispatchers.Default) { signaturePngContent(ink) } else if (applyLocalSignature) {
                        (retainedSignaturePreview ?: loadSignature(reviewed, departurePending))?.let { Base64.getEncoder().encodeToString(it) }
                            ?: error("The saved signature is unavailable. Select it again before saving.")
                    } else null
                    departureSave.copy(signatureContent = png, signatureSignedAtUtc = if (png != null) inkSignedAt else null)
                } else null
                val write: suspend () -> Unit = {
                    if (correction.hasChanges) onSaveWork(reviewed, correction)
                    if (isArrival) onSaveArrival(reviewed, arrivalSave)
                    else onSaveDeparture(reviewed, checkNotNull(preparedDeparture))
                }
                if (reviewing && !localDiscarded && reviewCardChangeId != null)
                    onSaveReviewed(reviewed, reviewTarget(), write)
                else if (correction.hasChanges) onSaveBatch(write)
                else write()
                baseline = if (isArrival) Json.encodeToString(arrivalValue()) else Json.encodeToString(departureValue())
                onClose()
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (error: Exception) { saveError = error.userMessage(); validationRequest++ }
            finally { saving = false }
        }
    }
    fun discard(changeId: String) {
        saving = true; saveError = null
        scope.launch {
            try {
                onDiscardReviewed(FlightOperationReviewTarget(if (isArrival) "arrival" else "departure", changeId = changeId))
                localDiscarded = true; localApplied = false; applyLocalSignature = false; signature = ""; signedAt = null
                val onlineArrival = reviewed.arrivalSubmissions.firstOrNull { it.id == submissionId } ?: reviewed.visibleArrival()
                val onlineDeparture = reviewed.departureSubmissions.firstOrNull { it.id == submissionId } ?: reviewed.visibleDeparture()
                originalTime = if (isArrival) onlineArrival?.ata.orEmpty() else onlineDeparture?.atd.orEmpty()
                time = originalTime.takeIf(String::isNotBlank)?.let { operationLocalTime(it, zone) }.orEmpty()
                aircraftId = onlineArrival?.aircraftTypeId.orEmpty(); tail = onlineArrival?.aircraftTailNumber.orEmpty()
                reference = onlineArrival?.customerWorkReferenceNumber.orEmpty()
                remarks = if (isArrival) onlineArrival?.remarks.orEmpty() else onlineDeparture?.remarks.orEmpty()
                baseline = if (isArrival) Json.encodeToString(arrivalValue()) else Json.encodeToString(departureValue())
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (error: Exception) { saveError = error.userMessage(); validationRequest++ }
            finally { saving = false }
        }

    }
    val cached = cachedReview || flight.fromCache
    val locked = !eligible || currentApprovalLocked || unconfirmed
    val done = reviewing && (localDiscarded && !changed || locked)
    val title = when {
        reviewing -> stringResource(if (isArrival) R.string.review_arrival else R.string.review_departure)
        else -> stringResource(if (isArrival) R.string.flight_submission_update_arrival else R.string.flight_submission_update_departure)
    }
    val bar = if (!reviewing) null else FlightReviewBar(title,
        action = stringResource(when {
            done -> if (locked && !localDiscarded) R.string.review_back_flight else R.string.review_done
            isArrival -> R.string.review_save_arrival
            else -> R.string.review_save_departure
        }),
        tone = if (done) ReviewTone.Neutral else ReviewTone.Success,
        onDiscard = if (!localDiscarded && !unconfirmed && !arrivalRequiredByWork && reviewCardChangeId != null)
            ({ discard(reviewCardChangeId) }) else null)
    FlightRecordingFormScaffold(flight, title, stringResource(R.string.flight_submission_save), loadCustomerLogo,
        onRequestClose = close, saveEnabled = done || enabled && (changed || localApplied || reviewing && !localDiscarded || reviewedChangeId != null),
        saveLoading = saving, onSave = { if (done) close() else save(false) }, compact = true, validationState = validationState,
        identityContent = {}, review = bar,
        navigationIcon = Icons.AutoMirrored.Filled.ArrowBack, navigationDescription = stringResource(R.string.account_back), headerTitle = title) {
        saveError?.let { InlineNotice(it, modifier = Modifier.flightFormNavigationTarget("submission-save-error"), kind = InlineNoticeKind.Error) }
        if (needsReview && !reviewing) {
            InlineNotice(stringResource(if (isArrival) R.string.arrival_sync_review else R.string.departure_sync_review), kind = InlineNoticeKind.Warning)
            (if (isArrival) arrivalPending?.error else departurePending?.error)?.let {
                InlineNotice(it, kind = InlineNoticeKind.Error)
            }
            TextButton(enabled = !saving, onClick = {
                saving = true
                scope.launch {
                    try {
                        reviewedJson = Json.encodeToString(onReview())
                        reviewedChangeId = pendingChangeId
                        saveError = null
                    } catch (cancelled: CancellationException) { throw cancelled }
                    catch (error: Exception) { saveError = error.userMessage(); validationRequest++ }
                    finally { saving = false }
                }
            }) { Text(stringResource(if (isArrival) R.string.arrival_reload_review else R.string.departure_reload_review)) }
        }
        val selected = aircraftTypes.firstOrNull { it.id.equals(aircraftId, true) }?.model
            ?: arrival?.takeIf { it.aircraftTypeId.equals(aircraftId, true) }?.aircraftTypeModel.orEmpty()
        if (reviewing) {
            val hasPublishedTarget = if (isArrival) arrival != null else departure != null
            val savedAt = if (isArrival) arrivalPending?.savedAtUtc else departurePending?.savedAtUtc
            if (!localDiscarded || changed) FlightReviewConnection(connected, cached, hasPublishedTarget, editable = !locked)
            if (localDiscarded) FlightReviewDiscarded(hasPublishedTarget)
            else {
                if (batch != null && !unconfirmed && !checkArrivalTime && batch.revisions.size > 1) {
                    FlightReviewStrip(stringResource(R.string.hub_saved_together),
                        stringResource(R.string.hub_combined_hint), ReviewTone.Neutral)
                }
                val canceled = reviewed.cancellationSubmissions.any {
                    !it.submittedByEmployee.staffMemberId.equals(reviewed.currentStaffMemberId, true)
                }
                when {
                    unconfirmed -> FlightReviewIntro(stringResource(R.string.review_unconfirmed),
                        stringResource(R.string.review_unconfirmed_hint), Icons.Outlined.Lock, ReviewTone.Danger)
                    locked -> FlightReviewIntro(stringResource(if (currentApprovalLocked) R.string.review_approval else R.string.review_no_edit),
                        stringResource(if (currentApprovalLocked) R.string.review_approval_hint else R.string.review_no_edit_hint),
                        Icons.Outlined.Lock, ReviewTone.Danger)
                    canceled -> FlightReviewIntro(stringResource(R.string.review_actual_canceled),
                        stringResource(R.string.review_actual_check), Icons.Outlined.WarningAmber)
                    checkArrivalTime -> FlightReviewIntro(stringResource(R.string.review_check_time),
                        stringResource(R.string.review_keep_details), Icons.Outlined.WarningAmber)
                    departureMissingArrival -> FlightReviewIntro(stringResource(R.string.review_missing_arrival),
                        stringResource(R.string.review_arrival_first_hint), Icons.Outlined.WarningAmber)
                    pendingStatus == "failed" && (isArrival || !departurePending?.error.isArrivalWindowRejection()) ->
                        FlightReviewIntro(stringResource(if (isArrival) R.string.review_arrival_row else R.string.review_departure_row),
                        (if (isArrival) arrivalPending?.error else departurePending?.error)?.takeIf { it.isNotBlank() }
                            ?: stringResource(R.string.review_check_details), Icons.Outlined.WarningAmber)
                    !hasPublishedTarget -> FlightReviewIntro(stringResource(R.string.review_no_online),
                        stringResource(R.string.review_check_details), Icons.Outlined.PhoneAndroid, ReviewTone.Info)
                    else -> {
                        val updateName = if (isArrival) arrival?.updatedByDisplayName else departure?.updatedByDisplayName
                        val name = if (!updateName.isNullOrBlank()) flightAttributionName(updateName,
                            if (isArrival) arrival?.updatedByUserId else departure?.updatedByUserId)
                        else if (isArrival) arrival?.let { flightAttributionName(it.createdByDisplayName ?: it.submittedByEmployee.fullName,
                            it.createdByUserId, it.submittedByEmployee.staffMemberId, flight.currentStaffMemberId) }
                        else departure?.let { flightAttributionName(it.createdByDisplayName ?: it.submittedByEmployee.fullName,
                            it.createdByUserId, it.submittedByEmployee.staffMemberId, flight.currentStaffMemberId) }
                        val updated = !updateName.isNullOrBlank()
                        val at = if (updated) { if (isArrival) arrival?.updatedAtUtc else departure?.updatedAtUtc }
                            else if (isArrival) arrival?.createdAtUtc else departure?.createdAtUtc
                        FlightReviewIntro(stringResource(if (isArrival) R.string.review_arrival_changed else R.string.review_departure_changed),
                            reviewAttribution(name, at, zone, updated), Icons.Outlined.SwapHoriz)
                    }
                }
                if (isArrival && arrivalTimes != null) ArrivalReviewContext(arrivalTimes, zone, missing = false)
                if (hasPublishedTarget) {
                    val oldTime = if (isArrival) arrival?.ata else departure?.atd
                    val fields = buildList {
                        add(reviewActualTime(stringResource(if (isArrival) R.string.operations_arrival else R.string.operations_departure),
                            oldTime, inputTime, zone))
                        if (isArrival) {
                            add(ReviewDifference(stringResource(R.string.arrival_aircraft), arrival?.aircraftTypeModel, selected))
                            add(ReviewDifference(stringResource(R.string.review_tail), arrival?.aircraftTailNumber, tail))
                            add(ReviewDifference(stringResource(R.string.arrival_reference), arrival?.customerWorkReferenceNumber, reference))
                        } else if (applyLocalSignature || signature.isNotBlank()) {
                            add(ReviewDifference(stringResource(R.string.review_signature),
                                stringResource(R.string.actual_signed).takeIf { departure?.hasSignature == true },
                                stringResource(R.string.actual_signed), onlineSignaturePreview, savedPreview.takeIf { applyLocalSignature }, signature))
                        }
                        add(ReviewDifference(stringResource(R.string.review_remarks),
                            if (isArrival) arrival?.remarks else departure?.remarks, remarks))
                    }
                    FlightReviewComparison(fields, cached || !connected) {
                        if (isArrival && arrival != null) {
                            FlightSavedDetailsCard { FlightArrivalSummary(arrival, zone) }
                            arrival.AttributionNote(zone, flight.currentStaffMemberId)
                        } else if (!isArrival && departure != null) {
                            FlightSavedDetailsCard { FlightDepartureSummary(departure, zone, onlineSignaturePreview) }
                            departure.AttributionNote(zone, flight.currentStaffMemberId)
                        }
                    }
                }
            }
            FlightReviewLocalHeading(savedAt, zone, changed, locked, localDiscarded)
        } else FlightFormSectionTitle(stringResource(if (isArrival) R.string.operations_arrival else R.string.operations_departure))
        FlightFormFieldGroup {
            Column {
                FlightFormDateTimeField(time, stringResource(if (isArrival) R.string.operations_actual_arrival else R.string.operations_actual_departure),
                    stringResource(if (isArrival) R.string.arrival_choose_ata else R.string.operations_choose_atd), enabled = enabled,
                    hint = if (checkArrivalTime && !locked && time == operationLocalTime(initialTime, zone))
                        stringResource(R.string.review_check_time) else null,
                    errorMessage = if (attempted || checkArrivalTime || correction.conflict != null) when {
                        inputTime.isBlank() || ArrivalInputError.AtaRequired in errors -> stringResource(if (isArrival) R.string.arrival_ata_required else R.string.departure_atd_required)
                        ArrivalInputError.AtaOutsideSchedule in errors -> stringResource(R.string.arrival_ata_outside_schedule)
                        departureMissingArrival -> stringResource(R.string.flight_arrival_before_work)
                        departureBeforeArrival -> stringResource(R.string.flight_departure_before_arrival)
                        departureBeforeFirstReturn -> stringResource(R.string.rtr_form_flight_departure_before_first)
                        correction.conflict != null -> correction.conflict.message()
                        workError != null -> stringResource(workError)
                        else -> null
                    } else null,
                    onClick = { picker = "time" })
                if (!departureBeforeArrival) ActualWorkNotice(correction.edits, correction.resourceEdits)
                FlightFormDivider()
                if (isArrival) {
                    FlightFormChoiceRow(stringResource(R.string.arrival_aircraft), selected.ifBlank { stringResource(R.string.flight_form_required_field) },
                        stringResource(R.string.arrival_aircraft_type), isPlaceholder = selected.isBlank(), enabled = enabled,
                        errorMessage = if (attempted && !aircraftAvailable) stringResource(R.string.arrival_aircraft_unavailable) else null,
                        onClick = { picker = "aircraft" })
                    FlightFormDivider()
                    FlightFormTextRow(stringResource(R.string.arrival_tail_number), tail.uppercase(java.util.Locale.ROOT), { tail = it.uppercase(java.util.Locale.ROOT) }, stringResource(R.string.flight_form_required_field),
                        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Characters, imeAction = ImeAction.Next), enabled = enabled,
                        errorMessage = if (ArrivalInputError.TailRequired in errors) stringResource(R.string.arrival_tail_required) else null)
                    FlightFormDivider()
                    FlightFormTextRow(stringResource(R.string.arrival_reference), reference.uppercase(java.util.Locale.ROOT), { reference = it.uppercase(java.util.Locale.ROOT) }, stringResource(R.string.arrival_optional), enabled = enabled)
                } else FlightSignatureField(signature, hasSavedSignature = reviewedDeparture?.hasSignature == true || applyLocalSignature, savedPreview = savedPreview, loading = previewLoading,
                    enabled = enabled, onOpen = { picker = "signature" })
                FlightFormDivider()
                FlightFormValidation(if (attempted && requiredRemarksMissing) stringResource(R.string.flight_unknown_customer_arrival_remarks) else null) {
                    FlightFormRemarks(remarks, { remarks = it }, stringResource(if (isArrival) R.string.operations_arrival_remarks else R.string.operations_departure_remarks), enabled = enabled,
                        inGroup = true,
                        required = isArrival && reviewed.requiresArrivalRemarks())
                }
            }
        }
        if (!reviewing) {
            // Follow an acknowledgment for the caption without rebasing the editable snapshot.
            val source = latestFlight.takeIf { it.id == flight.id } ?: flight
            fun matches(id: String, staffId: String) = if (submissionId.isBlank())
                staffId.equals(flight.currentStaffMemberId, true) else id.equals(submissionId, true)
            if (isArrival) {
                val saved = if (arrivalPending != null) source.formArrivalSummary(arrivalPending, aircraftTypes)
                    else source.arrivalSubmissions.firstOrNull { matches(it.id, it.submittedByEmployee.staffMemberId) } ?: arrival
                saved?.takeIf { matches(it.id, it.submittedByEmployee.staffMemberId) }?.AttributionNote(zone, flight.currentStaffMemberId)
            } else {
                val saved = if (departurePending != null) source.formDepartureSummary(departurePending)
                    else source.departureSubmissions.firstOrNull { matches(it.id, it.submittedByEmployee.staffMemberId) } ?: departure
                saved?.takeIf { matches(it.id, it.submittedByEmployee.staffMemberId) }?.AttributionNote(zone, flight.currentStaffMemberId)
            }
        }
        if (isArrival && reviewed.requiresArrivalRemarks()) Text(stringResource(R.string.flight_unknown_customer_arrival_remarks),
            Modifier.padding(horizontal = 14.dp), style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        if (ArrivalInputError.VersionRequired in errors) FlightFormValidation(stringResource(R.string.arrival_reload_required)) {}
    }
    if (picker == "time") {
        val openedAt = rememberSaveable(flight.id, isArrival) { LocalDateTime.now(zone).withSecond(0).withNano(0) }
        val seed = remember(reviewed.id, isArrival, time, zone) {
            reviewed.takeIf { it.isFlight }?.actualPickerSeed(isArrival, time)
        }
        val initial = seed?.let { operationLocalTime(it, zone) } ?: time
        FlightFormDateTimeSheet(initial.takeIf(String::isNotBlank)?.let(LocalDateTime::parse) ?: openedAt, openedAt.year, zone,
            onValueChange = {
                if (seed != null) originalTime = seed
                time = it.toString()
            }, onDismiss = { picker = null },
            title = stringResource(if (isArrival) R.string.operations_actual_arrival else R.string.operations_actual_departure),
            station = flight.stationIata)
    }
    if (picker == "aircraft") FlightWorkPicker(title = stringResource(R.string.arrival_aircraft_type), searchLabel = stringResource(R.string.arrival_search_aircraft),
        emptyLabel = stringResource(R.string.arrival_no_aircraft), options = aircraftTypes.sortedBy { it.model }.map {
            FlightWorkChoice(it.id, it.model, it.manufacturer, groupKey = it.manufacturer, groupTitle = it.manufacturer)
        },
        selectedId = aircraftId, onDismiss = { picker = null }, onSelect = { aircraftId = it })
    if (picker == "signature") FlightSignatureSheet(signature, reviewedDeparture?.hasSignature == true || applyLocalSignature, savedPreview, previewLoading, onRetry = { previewRetry++ },
        onValueChange = { signature = it; applyLocalSignature = false; signedAt = if (it.isBlank()) null else Instant.now().toString() }, onDismiss = { picker = null })
    if (confirmDiscard) FlightFormDiscardDialog(stringResource(R.string.operations_discard_title), onDismiss = { confirmDiscard = false }, onDiscard = onClose)
    if (confirmCanceled) {
        val warningTitle = stringResource(R.string.submission_canceled_warning_title)
        val message = stringResource(R.string.submission_canceled_warning)
        val action = stringResource(R.string.submission_save_anyway)
        val confirm = { confirmCanceled = false; save(true) }
        val dismiss = { confirmCanceled = false }
        if (reviewing) ReviewConfirmation(warningTitle, message, action, confirm, dismiss)
        else FlightSubmissionConfirmation(warningTitle, message, action, onConfirm = confirm, onDismiss = dismiss)
    }
}
