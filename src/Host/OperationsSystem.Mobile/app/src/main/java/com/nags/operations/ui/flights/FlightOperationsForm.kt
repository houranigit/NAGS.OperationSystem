package com.nags.operations.ui.flights

import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CheckCircleOutline
import androidx.compose.material.icons.filled.FlightLand
import androidx.compose.material.icons.filled.FlightTakeoff
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.withFrameNanos
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import com.nags.operations.R
import com.nags.operations.data.FlightOperationReviewTarget
import com.nags.operations.data.AircraftTypeCatalogItem
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightListItem
import com.nags.operations.data.FlightResourceCollections
import com.nags.operations.data.PendingFlightResources
import com.nags.operations.data.resourceCollections
import com.nags.operations.data.canEditReturnToRamp
import com.nags.operations.data.departureOverlapsFirstReturn
import com.nags.operations.ui.components.ConnectionNotice
import com.nags.operations.ui.components.FlightListCard
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.ui.unit.sp
import com.nags.operations.ui.theme.isDark
import com.nags.operations.data.FlightArrivalSubmission
import com.nags.operations.ui.util.operationLocalTime
import com.nags.operations.ui.util.stationTimeZone
import java.time.OffsetDateTime
import java.time.LocalDate
import java.time.LocalDateTime
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.time.Instant
import kotlinx.coroutines.launch
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import com.nags.operations.data.SaveFlightDepartureRequest
import com.nags.operations.data.FlightDepartureSubmission
import com.nags.operations.data.AssignedEmployee
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind
import com.nags.operations.data.departureEditable
import com.nags.operations.data.visibleDeparture
import com.nags.operations.data.SaveFlightArrivalRequest
import com.nags.operations.data.ArrivalInputError
import com.nags.operations.data.arrivalEditable
import com.nags.operations.data.canUpdateArrivalSubmission
import com.nags.operations.data.canUpdateDepartureSubmission
import com.nags.operations.data.visibleArrival
import com.nags.operations.data.validationErrors
import com.nags.operations.data.requiresArrivalRemarks
import com.nags.operations.data.userMessage
import com.nags.operations.data.DuplicateFlight
import com.nags.operations.data.DuplicateFlightException
import com.nags.operations.data.db.entities.FlightArrivalPendingEntity
import com.nags.operations.data.db.entities.FlightDeparturePendingEntity
import com.nags.operations.data.db.entities.FlightReturnToRampPendingEntity
import com.nags.operations.data.arrivalInputTime
import com.nags.operations.data.parentTimeRelaxesBounds
import com.nags.operations.data.FlightServiceChange
import com.nags.operations.data.FlightServiceRecord
import com.nags.operations.data.FlightTaskRecord
import com.nags.operations.data.FlightTaskChange
import com.nags.operations.data.SaveFlightTaskRequest
import com.nags.operations.data.db.entities.FlightTaskPendingEntity
import com.nags.operations.data.FlightServiceFormDraft
import com.nags.operations.data.FlightServiceFormDraftAttachment
import com.nags.operations.data.SaveFlightServiceRequest
import com.nags.operations.data.db.entities.FlightServiceFormDraftEntity
import com.nags.operations.data.db.entities.FlightServicePendingEntity

/** Advance flight sections after a successful local commit. Non-flight orders retain the single Save. */
@Composable
internal fun FlightOperationsForm(
    flight: FlightDetail,
    aircraftTypes: List<AircraftTypeCatalogItem>,
    loadCustomerLogo: (String) -> Flow<ByteArray?>,
    onClose: () -> Unit,
    catalogs: FlightOperationsCatalogs = FlightOperationsCatalogs(),
    pending: FlightArrivalPendingEntity? = null,
    pendingDeparture: FlightDeparturePendingEntity? = null,
    progressStatus: FlightProgressStatus? = null,
    loadSignature: suspend (FlightDetail, FlightDeparturePendingEntity?) -> ByteArray? = { _, _ -> null },
    onSaveArrival: suspend (FlightDetail, SaveFlightArrivalRequest) -> Unit,
    onReviewArrival: suspend () -> FlightDetail,
    onSaveDeparture: suspend (FlightDetail, SaveFlightDepartureRequest) -> Unit,
    pendingServices: List<FlightServicePendingEntity> = emptyList(),
    onSaveServices: suspend (FlightDetail, List<FlightServiceChange>, FlightServiceFormDraft?) -> Unit = { _, _, _ -> },
    serviceFormDraft: FlightServiceFormDraftEntity? = null,
    onReviewServices: suspend () -> FlightDetail = { flight },
    loadServiceAttachment: suspend (String, String, String, String) -> String? = { _, _, _, _ -> null },
    loadPendingServiceAttachment: suspend (String, String, String) -> String? = { _, _, _ -> null },
    onSaveBatch: suspend (String?, suspend () -> Unit) -> Unit = { _, save -> save() },
    onSaveActualBatch: suspend (suspend () -> Unit) -> Unit = { save -> onSaveBatch(null, save) },
    pendingTasks: List<FlightTaskPendingEntity> = emptyList(),
    onSaveTasks: suspend (FlightDetail, List<FlightTaskChange>) -> Unit = { _, _ -> },
    onReviewTasks: suspend () -> FlightDetail = { flight },
    loadTaskAttachment: suspend (String, String, String, String) -> String? = { _, _, _, _ -> null },
    loadPendingTaskAttachment: suspend (String, String, String) -> String? = { _, _, _ -> null },
    listItem: FlightListItem? = null,
    onSaveReviewed: suspend (FlightDetail, FlightOperationReviewTarget, suspend () -> Unit) -> Unit = { _, _, _ -> error("Review saving is unavailable.") },
    onDiscardReviewed: suspend (FlightOperationReviewTarget) -> Unit = { error("Review discard is unavailable.") },
    initialNavigationKey: String? = null,
    online: Boolean = true,
    reviewBatch: com.nags.operations.ui.sync.SavedBatch? = null,
    planningReview: PlanningReview? = null,
    pendingResources: PendingFlightResources? = null,
    resourcesLoaded: Boolean = true,
    onSaveResources: suspend (FlightDetail, FlightResourceCollections, FlightResourceCollections) -> Unit =
        { _, _, _ -> error("Work order resources cannot be saved.") },
    identityContent: (@Composable (onSwitchToFlight: (() -> Unit) -> Unit) -> Unit)? = null,
    onFlightSaved: () -> Unit = {},
    identityNote: (@Composable () -> Unit)? = null,
    pendingDuplicate: DuplicateFlight? = null,
    onOpenExistingFlight: (String, String) -> Unit = { _, _ -> },
    identityHasChanges: Boolean = false,
    identityValidation: (() -> String?)? = null,
    pendingReturnsToRamp: List<FlightReturnToRampPendingEntity> = emptyList(),
    onSaveReturnToRamp: suspend (FlightDetail, String, com.nags.operations.data.SaveFlightReturnToRampRequest, com.nags.operations.data.FlightReturnToRampRecord) -> Unit = { _, _, _, _ -> error("RTR saving is unavailable.") },
    onSaveReviewedReturnToRamp: suspend (FlightDetail, String, String, com.nags.operations.data.SaveFlightReturnToRampRequest, com.nags.operations.data.FlightReturnToRampRecord) -> Unit = { _, _, _, _, _ -> error("RTR review saving is unavailable.") },
    onDiscardReviewedReturnToRamp: suspend (String, String) -> Unit = { _, _ -> error("RTR review discard is unavailable.") },
    loadReturnToRampInput: suspend (String, String?) -> com.nags.operations.data.SaveFlightReturnToRampRequest? = { _, _ -> null },
    loadReturnToRampSignature: suspend (FlightDetail, String) -> ByteArray? = { _, _ -> null },
    loadReturnToRampAttachment: suspend (String, String, String, String, String) -> String? = { _, _, _, _, _ -> null },
) {
    val entryTimeZoneId = rememberSaveable { flight.stationTimeZoneId }
    val entryZone = remember(entryTimeZoneId) { stationTimeZone(entryTimeZoneId) }
    val zone = entryZone
    var rtrDraftJson by rememberSaveable { mutableStateOf<String?>(null) }
    val newRtrDraft = remember(rtrDraftJson) { rtrDraftJson?.let { Json.decodeFromString<FlightRtrDraft>(it) } }
    var rtrUpdateJson by rememberSaveable { mutableStateOf<String?>(null) }
    var rtrUpdateFlightJson by rememberSaveable { mutableStateOf<String?>(null) }
    var rtrUpdatePendingJson by rememberSaveable { mutableStateOf<String?>(null) }
    var rtrUpdateWorkTarget by rememberSaveable { mutableStateOf<String?>(null) }
    val rtrOccurrences = flight.withPendingReturns(pendingReturnsToRamp).returnToRamps
    val pendingRtrOccurrences = flight.withPendingReturns(pendingReturnsToRamp.filter { it.status == "pending" }).returnToRamps
    val returnsNeedReview = pendingReturnsToRamp.any { it.status != "pending" }
    val pendingDepartureInput = remember(pendingDeparture?.inputJson) {
        pendingDeparture?.let { runCatching { Json.decodeFromString<SaveFlightDepartureRequest>(it.inputJson) }.getOrNull() }
    }
    val queuedDeparture = flight.queuedDepartureForReturn(pendingDeparture, pendingDepartureInput)
    var returnRevision by rememberSaveable(flight.id) { mutableIntStateOf(0) }
    val openReturn = androidx.compose.runtime.key(returnRevision) {
        rememberOpenReturn(flight, rtrOccurrences, pendingReturnsToRamp, queuedDeparture, catalogs, loadReturnToRampAttachment)
    }
    val editedReturn = openReturn?.takeIf { newRtrDraft == null && it.changed }
    val rtrDraft = newRtrDraft ?: editedReturn?.draft
    fun openRtrUpdate(occurrence: com.nags.operations.data.FlightReturnToRampRecord,
        row: FlightReturnToRampPendingEntity? = pendingReturnsToRamp.firstOrNull { it.occurrenceId == occurrence.id },
        workTarget: String? = null) {
        rtrUpdateWorkTarget = workTarget
        rtrUpdateJson = Json.encodeToString(occurrence)
        rtrUpdateFlightJson = Json.encodeToString(flight)
        // Occurrence.localStatus is transient; retain the exact durable change separately.
        rtrUpdatePendingJson = row?.let { Json.encodeToString(it) }
    }
    val rtrValidationMessage = stringResource(R.string.rtr_form_invalid_actuals)
    val rtrPrerequisiteMessage = stringResource(R.string.rtr_form_prerequisite)
    val arrival = flight.visibleArrival()
    val departure = flight.visibleDeparture()
    val departureSummary = flight.formDepartureSummary(pendingDeparture)
    val hasSavedSignature = departureSummary?.hasSignature == true
    var savedSignaturePreview by remember { mutableStateOf<ByteArray?>(null) }
    var signaturePreviewLoading by remember { mutableStateOf(false) }
    var signaturePreviewRetry by remember { mutableStateOf(0) }
    LaunchedEffect(departureSummary?.id, departureSummary?.signatureVersion, departureSummary?.updatedAtUtc,
        pendingDeparture?.changeId, pendingDeparture?.signatureFile, signaturePreviewRetry) {
        savedSignaturePreview = null
        if (hasSavedSignature) {
            signaturePreviewLoading = true
            try { savedSignaturePreview = loadSignature(flight, pendingDeparture) }
            catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) { /* The existing signature remains unchanged when a preview cannot load. */ }
            finally { signaturePreviewLoading = false }
        }
    }
    val pendingInput = remember(pending?.inputJson) {
        pending?.let { runCatching { Json.decodeFromString<SaveFlightArrivalRequest>(it.inputJson) }.getOrNull() }
    }
    val workArrivalReady = flight.workAvailable(pending, pendingInput)
    val canAddRtr = workArrivalReady && flight.nextReturnAvailable(rtrOccurrences, returnsNeedReview, queuedDeparture)
    val canSaveRtr = if (editedReturn != null) workArrivalReady && editedReturn.eligible else canAddRtr
    val initialAta = rememberSaveable {
        (pendingInput?.ata ?: arrival?.ata)?.let { operationLocalTime(it, entryZone) }.orEmpty()
    }
    val initialAtd = rememberSaveable { (pendingDepartureInput?.atd ?: departure?.atd)?.let { operationLocalTime(it, entryZone) }.orEmpty() }
    val initialDepartureRemarks = rememberSaveable { pendingDepartureInput?.remarks ?: departure?.remarks.orEmpty() }
    val referenceYear = rememberSaveable { LocalDate.now(entryZone).year }
    // Until the employee picks an actual type, a new arrival follows the schedule even after ATA is entered.
    var actualAircraftId by rememberSaveable { mutableStateOf(pendingInput?.aircraftTypeId ?: arrival?.aircraftTypeId) }
    fun selectedAircraftId() = actualAircraftId ?: flight.aircraftTypeId.orEmpty()
    var ata by rememberSaveable { mutableStateOf(initialAta) }
    var atd by rememberSaveable { mutableStateOf(initialAtd) }
    var tailNumber by rememberSaveable { mutableStateOf(pendingInput?.aircraftTailNumber ?: arrival?.aircraftTailNumber.orEmpty()) }
    var reference by rememberSaveable { mutableStateOf(pendingInput?.customerWorkReferenceNumber ?: arrival?.customerWorkReferenceNumber.orEmpty()) }
    var arrivalRemarks by rememberSaveable { mutableStateOf(pendingInput?.remarks ?: arrival?.remarks.orEmpty()) }
    var departureRemarks by rememberSaveable { mutableStateOf(initialDepartureRemarks) }
    var signature by rememberSaveable { mutableStateOf("") }
    var signatureSignedAtUtc by rememberSaveable { mutableStateOf<String?>(null) }
    var originalAtd by rememberSaveable { mutableStateOf(pendingDepartureInput?.atd ?: departure?.atd) }
    var departureBaselineAtd by rememberSaveable { mutableStateOf(initialAtd) }
    var departureBaselineRemarks by rememberSaveable { mutableStateOf(initialDepartureRemarks) }
    var departureVersion by rememberSaveable { mutableStateOf(pendingDeparture?.rowVersion ?: flight.rowVersion) }
    var departureReviewedSnapshot by rememberSaveable { mutableStateOf(pendingDeparture?.reviewedDepartureJson ?: Json.encodeToString(flight.departureSubmissions)) }
    var reviewedDepartureChangeId by rememberSaveable { mutableStateOf<String?>(null) }
    var queuedDepartureBaseline by rememberSaveable { mutableStateOf<String?>(pendingDeparture?.inputJson) }
    val initialServices = remember { initialServiceEditorDraft(flight, catalogs, pendingServices, serviceFormDraft?.formJson, entryZone) }
    val initialTasks = remember { initialTaskEditorDraft(flight, catalogs, pendingTasks, serviceFormDraft?.formJson, entryZone) }
    var workDrafts by rememberSaveable(stateSaver = FlightWorkDraftsSaver) {
        mutableStateOf(FlightWorkDrafts(initialServices.services, initialTasks))
    }
    var arrivalEdits by rememberWorkEdits(flight.id)
    var departureEdits by rememberWorkEdits(flight.id)
    var resourceEdits by rememberResourceEdits(flight.id)
    var serviceBaseline by rememberSaveable { mutableStateOf(serviceEditorFingerprint(initialServices.services)) }
    var serviceBaselineInputs by rememberSaveable { mutableStateOf(Json.encodeToString(initialServices.services.associate {
        it.id to serviceInputFingerprint(it.serviceInput(entryZone)) })) }
    var knownServiceIdsJson by rememberSaveable { mutableStateOf(Json.encodeToString((flight.services.map { it.id } + pendingServices.map { it.serviceRecordId }).distinct())) }
    var serviceReviewedJson by rememberSaveable { mutableStateOf(Json.encodeToString(flight.services)) }
    var serviceVersion by rememberSaveable { mutableStateOf(flight.rowVersion) }
    var reviewedServiceChangesJson by rememberSaveable { mutableStateOf("[]") }
    val reviewedServiceChanges = Json.decodeFromString<List<String>>(reviewedServiceChangesJson)
    val serviceRowsChanged = serviceEditorFingerprint(workDrafts.services) != serviceBaseline
    var taskBaseline by rememberSaveable { mutableStateOf(taskEditorFingerprint(initialTasks)) }
    var taskBaselineInputs by rememberSaveable { mutableStateOf(Json.encodeToString(initialTasks.associate {
        it.id to taskInputFingerprint(it.taskInput(entryZone)) })) }
    var knownTaskIdsJson by rememberSaveable { mutableStateOf(Json.encodeToString((flight.tasks.map { it.id } + pendingTasks.map { it.taskRecordId }).distinct())) }
    var taskReviewedJson by rememberSaveable { mutableStateOf(Json.encodeToString(flight.tasks)) }
    var taskVersion by rememberSaveable { mutableStateOf(flight.rowVersion) }
    var reviewedTaskChangesJson by rememberSaveable { mutableStateOf("[]") }
    val reviewedTaskChanges = Json.decodeFromString<List<String>>(reviewedTaskChangesJson)
    val tasksChanged = taskEditorFingerprint(workDrafts.tasks) != taskBaseline
    val servicesChanged = serviceRowsChanged
    val tasksNeedReview = pendingTasks.any { it.status != "pending" && it.changeId !in reviewedTaskChanges }
    val taskReviewed = Json.decodeFromString<List<FlightTaskRecord>>(taskReviewedJson)
    var pendingTaskEndReviewJson by rememberSaveable { mutableStateOf<String?>(null) }
    val servicesNeedReview = pendingServices.any { it.status != "pending" && it.changeId !in reviewedServiceChanges }
    val serviceReviewed = Json.decodeFromString<List<FlightServiceRecord>>(serviceReviewedJson)
    var originalAta by rememberSaveable { mutableStateOf(pendingInput?.ata ?: arrival?.ata) }
    var arrivalVersion by rememberSaveable { mutableStateOf(pending?.rowVersion ?: flight.rowVersion) }
    var arrivalReviewedSnapshot by rememberSaveable { mutableStateOf(Json.encodeToString(flight.arrivalSubmissions)) }
    fun input() = SaveFlightArrivalRequest(
        arrivalInputTime(ata, originalAta, entryZone),
        selectedAircraftId(), tailNumber, reference, arrivalRemarks).normalized()
    var arrivalBaseline by rememberSaveable { mutableStateOf(Json.encodeToString(input())) }
    var queuedBaseline by rememberSaveable { mutableStateOf(pendingInput?.withoutAcknowledgement()?.copy(targetSubmissionId = null)?.let { Json.encodeToString(it) }) }
    var reviewedChangeId by rememberSaveable { mutableStateOf<String?>(null) }
    var saving by remember { mutableStateOf(false) }
    var updateSection by rememberSaveable { mutableStateOf<String?>(null) }
    var updateSnapshot by rememberSaveable { mutableStateOf<String?>(null) }
    var updateReviewMode by rememberSaveable { mutableStateOf(false) }
    var updateReviewCached by rememberSaveable { mutableStateOf(false) }
    var workUpdateSnapshot by rememberSaveable { mutableStateOf<String?>(null) }
    var validationAttempted by rememberSaveable { mutableStateOf(false) }
    var saveError by rememberSaveable { mutableStateOf<String?>(null) }
    var duplicateJson by rememberSaveable(flight.customerId, flight.scheduledArrivalUtc, flight.isFlight) {
        mutableStateOf<String?>(null)
    }
    val duplicate = remember(duplicateJson) { duplicateJson?.let { Json.decodeFromString<DuplicateFlight>(it) } }
    val duplicateNotice = duplicate ?: pendingDuplicate
    var confirmCanceledReport by rememberSaveable { mutableStateOf(false) }
    var canceledReportArrivalConfirmation by rememberSaveable { mutableStateOf<String?>(null) }
    val formScope = rememberCoroutineScope()
    var resourceDraftJson by rememberSaveable(flight.id) { mutableStateOf<String?>(null) }
    var resourceBaseJson by rememberSaveable(flight.id) { mutableStateOf<String?>(null) }
    var resourceReviewedJson by rememberSaveable(flight.id) { mutableStateOf<String?>(null) }
    var resourceVersion by rememberSaveable(flight.id) { mutableStateOf(flight.rowVersion) }
    var resourcesReloaded by rememberSaveable(flight.id) { mutableStateOf(false) }
    val visibleResourceDrafts = flight.resourceDrafts(pendingResources?.change?.desired, catalogs, entryZone)
    val resourceDrafts = remember(resourceDraftJson, visibleResourceDrafts) {
        resourceDraftJson?.let { Json.decodeFromString<FlightResourceDrafts>(it) } ?: visibleResourceDrafts
    }
    val resourceInputs = resourceDrafts.inputs(entryZone)
    val resourceBase = remember(resourceBaseJson, visibleResourceDrafts) {
        resourceBaseJson?.let { Json.decodeFromString<FlightResourceCollections>(it) } ?: visibleResourceDrafts.inputs(entryZone)
    }
    val resourcesChanged = resourceInputs != resourceBase
    val resourcesNeedReview = pendingResources?.status?.let { it != "pending" && it != "waiting-creation" } == true && !resourcesReloaded
    val resourcesEnabled = workArrivalReady && flight.canEditWorkOrderResources && resourcesLoaded && !resourcesNeedReview && !saving
    val canSubmitEmpty = !flight.isFlight && pendingResources == null && flight.nonFlightWorkOrderSubmittedAtUtc == null
    val resourceSaveRequested = resourcesEnabled && (resourcesChanged || resourcesReloaded || canSubmitEmpty)
    fun updateResourceDrafts(next: FlightResourceDrafts) {
        if (resourceReviewedJson == null) {
            resourceReviewedJson = Json.encodeToString(pendingResources?.change?.reviewed ?: flight.resourceCollections())
            resourceBaseJson = Json.encodeToString(resourceBase)
            resourceVersion = pendingResources?.change?.rowVersion ?: flight.rowVersion
        }
        resourceDraftJson = Json.encodeToString(next)
    }
    val validationState = rememberFlightFormValidationState()
    var savedMessage by remember(flight.id) { mutableStateOf<String?>(null) }
    var reviewedSave by remember(flight.id) { mutableStateOf<Pair<Map<String, String>, String>?>(null) }
    var resourceReloading by remember { mutableStateOf(false) }
    LaunchedEffect(reviewedSave) {
        if (reviewedSave != null) {
            withFrameNanos { }
            validationState.revealTarget("review-saved")
            if (reviewedSave?.first.isNullOrEmpty()) {
                kotlinx.coroutines.delay(6000)
                reviewedSave = null
            }
        }
    }
    var revealAfterChange by remember(flight.id) { mutableStateOf<String?>(null) }
    LaunchedEffect(savedMessage) {
        if (savedMessage != null) {
            kotlinx.coroutines.delay(2300)
            savedMessage = null
        }
    }
    LaunchedEffect(revealAfterChange, workArrivalReady, departureSummary, rtrOccurrences) {
        val target = revealAfterChange ?: return@LaunchedEffect
        withFrameNanos { }
        if (validationState.revealTarget(target)) revealAfterChange = null
    }
    var initialNavigationConsumed by rememberSaveable(flight.id, initialNavigationKey) { mutableStateOf(false) }
    LaunchedEffect(initialNavigationKey, pendingReturnsToRamp, rtrOccurrences, resourcesLoaded) {
        if (!initialNavigationConsumed && initialNavigationKey != null) {
            if (initialNavigationKey == "resources" && !resourcesLoaded) return@LaunchedEffect
            if (initialNavigationKey.startsWith("returns-to-ramp:")) {
                rtrOccurrences.firstOrNull { it.id == initialNavigationKey.substringAfter(":") }?.let {
                    withFrameNanos { }
                    validationState.revealTarget(initialNavigationKey)
                    // Queue links must wait for durable metadata; localStatus is lost in JSON snapshots.
                    // An already acknowledged/discarded link simply reveals the recorded section.
                    val row = pendingReturnsToRamp.firstOrNull { row -> row.occurrenceId == it.id } ?: return@LaunchedEffect
                    if (row.status == "pending" || row.attemptInputJson == null) openRtrUpdate(it, row)
                    initialNavigationConsumed = true
                    return@LaunchedEffect
                }
            }
            if (initialNavigationKey != "resources" && initialNavigationKey != "adhoc") return@LaunchedEffect
            repeat(6) {
                withFrameNanos { }
                if (validationState.revealTarget(initialNavigationKey)) {
                    initialNavigationConsumed = true
                    return@LaunchedEffect
                }
            }
        }
    }
    var validationRequest by remember { mutableIntStateOf(0) }
    LaunchedEffect(validationRequest) {
        if (validationRequest > 0) {
            withFrameNanos { }
            if (!validationState.revealFirstError()) validationState.revealTarget("save-error")
        }
    }
    val aircraftId = selectedAircraftId()
    val aircraftAvailable = aircraftTypes.any { it.id.equals(aircraftId, ignoreCase = true) }
    val baselineArrival = remember(arrivalBaseline, flight.aircraftTypeId) {
        Json.decodeFromString<SaveFlightArrivalRequest>(arrivalBaseline).withScheduledAircraftDefault(flight.aircraftTypeId)
    }
    val arrivalChanged = input() != baselineArrival
    val departureChanged = atd != departureBaselineAtd || departureRemarks.trim() != departureBaselineRemarks.trim() || signature.isNotBlank()
    val savedDeparture = departureSummary.takeUnless { departureChanged }
    val matchesPendingDeparture = pendingDepartureInput != null && pendingDeparture?.flightId == flight.id &&
        (pendingDepartureInput.targetSubmissionId.equals(savedDeparture?.id, true) ||
            pendingDepartureInput.targetSubmissionId == null && savedDeparture?.submittedByEmployee?.staffMemberId.equals(flight.currentStaffMemberId, true))
    val departureUpdateId = if (matchesPendingDeparture) pendingDepartureInput.targetSubmissionId.orEmpty() else savedDeparture?.id.orEmpty()
    val departureNeedsReview = pendingDeparture != null && pendingDeparture.status != "pending" && reviewedDepartureChangeId != pendingDeparture.changeId
    val arrivalRemarksValid = !flight.requiresArrivalRemarks() || arrivalRemarks.isNotBlank()
    val departureEnabled = flight.departureEditable() && !departureNeedsReview && !saving && workArrivalReady
    val departureTime = arrivalInputTime(atd, originalAtd, entryZone)
    val requiresReview = pending != null && pending.status != "pending" && reviewedChangeId != pending.changeId
    val recoveringArrival = flight.isFlight && pending == null && arrival == null && flight.arrivalEditable() &&
        (servicesNeedReview || tasksNeedReview || departureNeedsReview)
    val arrivalRecoveryPage = recoveringArrival && initialNavigationKey == "arrival" && identityContent == null
    val savedArrival = flight.formArrivalSummary(pending, aircraftTypes).takeUnless { arrivalChanged }
    val matchesPendingArrival = pendingInput != null && pending?.flightId == flight.id &&
        (pendingInput.targetSubmissionId.equals(savedArrival?.id, true) ||
            pendingInput.targetSubmissionId == null && savedArrival?.submittedByEmployee?.staffMemberId.equals(flight.currentStaffMemberId, true))
    val arrivalUpdateId = if (matchesPendingArrival) pendingInput.targetSubmissionId.orEmpty() else savedArrival?.id.orEmpty()
    val arrivalEnabled = flight.arrivalEditable() && !requiresReview && !saving
    val errors = if (validationAttempted && arrivalEnabled && (arrivalChanged || reviewedChangeId != null))
        input().validationErrors(arrivalVersion, flight.scheduledArrivalUtc) else emptySet()
    fun restoreOnlineArrival() {
        actualAircraftId = arrival?.aircraftTypeId
        originalAta = arrival?.ata
        ata = arrival?.let { operationLocalTime(it.ata, entryZone) }.orEmpty()
        tailNumber = arrival?.aircraftTailNumber.orEmpty()
        reference = arrival?.customerWorkReferenceNumber.orEmpty()
        arrivalRemarks = arrival?.remarks.orEmpty()
        arrivalBaseline = Json.encodeToString(input())
        arrivalVersion = flight.rowVersion
        arrivalReviewedSnapshot = Json.encodeToString(flight.arrivalSubmissions)
        queuedBaseline = null
    }
    fun restoreOnlineDeparture() {
        atd = departure?.let { operationLocalTime(it.atd, entryZone) }.orEmpty()
        originalAtd = departure?.atd
        departureRemarks = departure?.remarks.orEmpty()
        departureBaselineAtd = atd
        departureBaselineRemarks = departureRemarks
        departureVersion = flight.rowVersion
        departureReviewedSnapshot = Json.encodeToString(flight.departureSubmissions)
        signature = ""; signatureSignedAtUtc = null
        queuedDepartureBaseline = null
    }
    // Refresh untouched arrival fields while retaining edits in every other section.
    LaunchedEffect(arrival, flight.rowVersion, pending?.changeId, pending?.inputJson, pending?.rowVersion) {
        if (pendingInput != null && reviewedChangeId != pending?.changeId) {
            queuedBaseline = pendingInput.withoutAcknowledgement().copy(targetSubmissionId = null).let { Json.encodeToString(it) }
            arrivalVersion = pending?.rowVersion.orEmpty()
            if (!arrivalChanged) {
                actualAircraftId = pendingInput.aircraftTypeId
                originalAta = pendingInput.ata
                ata = operationLocalTime(pendingInput.ata, entryZone)
                tailNumber = pendingInput.aircraftTailNumber
                reference = pendingInput.customerWorkReferenceNumber.orEmpty()
                arrivalRemarks = pendingInput.remarks.orEmpty()
                arrivalBaseline = Json.encodeToString(input())
            }
        } else if (pending == null && queuedBaseline != null) {
            val acknowledged = arrival?.input()?.normalized()?.let { value ->
                value.copy(ata = OffsetDateTime.parse(value.ata).toInstant().toString())
            }
            if (acknowledged != null && Json.encodeToString(acknowledged) == queuedBaseline) {
                // Our queued save was acknowledged while this form was open. Keep any
                // newer edits and advance only to that acknowledged input/version.
                if (!arrivalChanged) {
                    arrivalVersion = flight.rowVersion
                    arrivalReviewedSnapshot = Json.encodeToString(flight.arrivalSubmissions)
                }
                arrivalBaseline = checkNotNull(queuedBaseline)
                queuedBaseline = null
            } else if (!arrivalChanged) {
                // A safe local discard is not an ACK. Restore only this untouched editor.
                restoreOnlineArrival()
            }
        } else if (!arrivalChanged && pending == null) restoreOnlineArrival()
    }
    LaunchedEffect(departure, flight.rowVersion, pendingDeparture?.changeId, pendingDeparture?.inputJson, pendingDeparture?.rowVersion) {
        if (pendingDepartureInput != null && reviewedDepartureChangeId != pendingDeparture?.changeId) {
            queuedDepartureBaseline = pendingDeparture?.inputJson
            departureVersion = pendingDeparture?.rowVersion.orEmpty()
            departureReviewedSnapshot = pendingDeparture?.reviewedDepartureJson ?: departureReviewedSnapshot
            if (!departureChanged) {
                atd = operationLocalTime(pendingDepartureInput.atd, entryZone)
                originalAtd = pendingDepartureInput.atd
                departureRemarks = pendingDepartureInput.remarks.orEmpty()
                departureBaselineAtd = atd
                departureBaselineRemarks = departureRemarks
            }
        } else if (pendingDeparture == null && queuedDepartureBaseline != null) {
            val queued = runCatching { Json.decodeFromString<SaveFlightDepartureRequest>(checkNotNull(queuedDepartureBaseline)) }.getOrNull()
            if (departure != null && queued != null &&
                OffsetDateTime.parse(departure.atd).toInstant() == OffsetDateTime.parse(queued.atd).toInstant() &&
                departure.remarks.orEmpty().trim() == queued.remarks.orEmpty().trim()) {
                departureBaselineAtd = operationLocalTime(queued.atd, entryZone)
                departureBaselineRemarks = queued.remarks.orEmpty()
                queuedDepartureBaseline = null
                // A new edit keeps its reviewed snapshot; the queue owns acknowledged version advancement.
                if (!departureChanged) {
                    departureVersion = flight.rowVersion
                    departureReviewedSnapshot = Json.encodeToString(flight.departureSubmissions)
                }
            } else if (!departureChanged) restoreOnlineDeparture()
        } else if (!departureChanged && pendingDeparture == null) restoreOnlineDeparture()
    }
    // Untouched editors follow refreshed data; a dirty editor keeps its reviewed records and rowversion.
    LaunchedEffect(flight.services, flight.rowVersion, flight.allowedServiceIds, flight.currentStaffMemberId, flight.assignedEmployees, catalogs.services, catalogs.stationStaff,
        pendingServices, serviceFormDraft?.formJson) {
        if (!serviceRowsChanged && reviewedServiceChanges.isEmpty()) {
            val next = initialServiceEditorDraft(flight, catalogs, pendingServices, serviceFormDraft?.formJson, entryZone)
            fun media(nextItems: List<FlightAttachmentDraft>, oldItems: List<FlightAttachmentDraft>) = nextItems.map { attachment ->
                oldItems.firstOrNull { it.id == attachment.id && it.uploadedAtUtc == attachment.uploadedAtUtc }?.let {
                    attachment.copy(uri = it.uri, ownedCapture = it.ownedCapture)
                } ?: attachment
            }
            val services = next.services.map { value ->
                val old = workDrafts.services.firstOrNull { it.id == value.id }
                value.copy(attachments = media(value.attachments, old?.attachments.orEmpty()))
            }
            workDrafts = workDrafts.copy(services = services)
            serviceBaseline = serviceEditorFingerprint(services)
            serviceBaselineInputs = Json.encodeToString(services.associate { it.id to serviceInputFingerprint(it.serviceInput(entryZone)) })
            knownServiceIdsJson = Json.encodeToString((flight.services.map { it.id } + pendingServices.map { it.serviceRecordId }).distinct())
            serviceReviewedJson = Json.encodeToString(flight.services)
            serviceVersion = flight.rowVersion
        }
    }
    LaunchedEffect(flight.tasks, flight.rowVersion, flight.currentStaffMemberId, catalogs.stationStaff,
        catalogs.ataChapters, catalogs.tools, catalogs.materials, catalogs.generalSupports, pendingTasks, serviceFormDraft?.formJson) {
        if (!tasksChanged && reviewedTaskChanges.isEmpty()) {
            val next = initialTaskEditorDraft(flight, catalogs, pendingTasks, serviceFormDraft?.formJson, entryZone).map { task ->
                val previous = workDrafts.tasks.firstOrNull { it.id == task.id }
                task.copy(attachments = task.attachments.map { attachment ->
                    previous?.attachments?.firstOrNull { it.id == attachment.id && it.uploadedAtUtc == attachment.uploadedAtUtc }?.let {
                        attachment.copy(uri = it.uri, ownedCapture = it.ownedCapture)
                    } ?: attachment
                })
            }
            workDrafts = workDrafts.copy(tasks = next)
            taskBaseline = taskEditorFingerprint(next)
            taskBaselineInputs = Json.encodeToString(next.associate { it.id to taskInputFingerprint(it.taskInput(entryZone)) })
            knownTaskIdsJson = Json.encodeToString((flight.tasks.map { it.id } + pendingTasks.map { it.taskRecordId }).distinct())
            taskReviewedJson = Json.encodeToString(flight.tasks)
            taskVersion = flight.rowVersion
        }
    }
    // Submitted rows are read-only here. Their acknowledgments and metadata may refresh
    // independently while an unrelated new service/task draft remains dirty.
    LaunchedEffect(flight.services, pendingServices, catalogs.services, catalogs.stationStaff, serviceFormDraft?.formJson) {
        val previousKnown = Json.decodeFromString<List<String>>(knownServiceIdsJson).toSet()
        val nextKnown = (flight.services.map { it.id } + pendingServices.map { it.serviceRecordId }).toSet()
        val protected = pendingServices.filter { it.changeId in reviewedServiceChanges }.map { it.serviceRecordId }.toSet()
        val projected = initialServiceEditorDraft(flight, catalogs, pendingServices, serviceFormDraft?.formJson, entryZone).services
        workDrafts = workDrafts.copy(services = reconcileRecordedServices(workDrafts.services, projected, previousKnown, nextKnown, protected))
        val before = checkNotNull(decodeServiceEditorDraft(serviceBaseline))
        serviceBaseline = serviceEditorFingerprint(reconcileRecordedServices(before.services, projected, previousKnown, nextKnown, protected))
        val inputs = Json.decodeFromString<Map<String, String>>(serviceBaselineInputs)
            .filterKeys { it !in previousKnown && it !in nextKnown || it in protected } +
            projected.filter { it.id in nextKnown && it.id !in protected }.associate { it.id to serviceInputFingerprint(it.serviceInput(entryZone)) }
        serviceBaselineInputs = Json.encodeToString(inputs)
        knownServiceIdsJson = Json.encodeToString(nextKnown.toList())
    }
    LaunchedEffect(flight.tasks, pendingTasks, catalogs.stationStaff, catalogs.ataChapters, catalogs.tools,
        catalogs.materials, catalogs.generalSupports, serviceFormDraft?.formJson) {
        val previousKnown = Json.decodeFromString<List<String>>(knownTaskIdsJson).toSet()
        val nextKnown = (flight.tasks.map { it.id } + pendingTasks.map { it.taskRecordId }).toSet()
        val protected = pendingTasks.filter { it.changeId in reviewedTaskChanges }.map { it.taskRecordId }.toSet()
        val projected = initialTaskEditorDraft(flight, catalogs, pendingTasks, serviceFormDraft?.formJson, entryZone)
        workDrafts = workDrafts.copy(tasks = reconcileRecordedTasks(workDrafts.tasks, projected, previousKnown, nextKnown, protected))
        val before = Json.decodeFromString<List<FlightTaskDraft>>(taskBaseline)
        taskBaseline = taskEditorFingerprint(reconcileRecordedTasks(before, projected, previousKnown, nextKnown, protected))
        val inputs = Json.decodeFromString<Map<String, String>>(taskBaselineInputs)
            .filterKeys { it !in previousKnown && it !in nextKnown || it in protected } +
            projected.filter { it.id in nextKnown && it.id !in protected }.associate { it.id to taskInputFingerprint(it.taskInput(entryZone)) }
        taskBaselineInputs = Json.encodeToString(inputs)
        knownTaskIdsJson = Json.encodeToString(nextKnown.toList())
    }
    val storedServiceMedia = buildSet {
        pendingServices.forEach { row ->
            runCatching { Json.decodeFromString<Map<String, String>>(row.attachmentFilesJson) }.getOrDefault(emptyMap()).keys.forEach { add("${row.serviceRecordId}/$it") }
        }
        addAll(runCatching { Json.decodeFromString<Map<String, String>>(serviceFormDraft?.attachmentFilesJson ?: "{}") }.getOrDefault(emptyMap()).keys)
    }
    val serviceMediaKeys = workDrafts.services.flatMap { service -> service.attachments.map { Triple(service.id, it.id, it.uploadedAtUtc) } }
    LaunchedEffect(serviceMediaKeys, serviceFormDraft?.savedAtUtc, pendingServices.map { it.attachmentFilesJson }) {
        for ((recordId, attachmentId, uploadedAt) in serviceMediaKeys) {
            val attachment = workDrafts.services.firstOrNull { it.id == recordId }?.attachments.orEmpty().firstOrNull { it.id == attachmentId } ?: continue
            val stored = "$recordId/$attachmentId" in storedServiceMedia
            if (!stored && (uploadedAt == null || attachment.uri.isNotBlank())) continue
            try {
                val uri = if (stored) loadPendingServiceAttachment(flight.id, recordId, attachmentId)
                    else loadServiceAttachment(flight.id, recordId, attachmentId, checkNotNull(uploadedAt))
                if (uri != null) {
                    fun update(items: List<FlightAttachmentDraft>) = items.map { if (it.id == attachmentId) it.copy(uri = uri, ownedCapture = false) else it }
                    workDrafts = workDrafts.copy(services = workDrafts.services.map { if (it.id == recordId) it.copy(attachments = update(it.attachments)) else it })
                }
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) { /* Retained media stays saved when a preview is temporarily unavailable. */ }
        }
    }
    val storedTaskMedia = buildSet {
        pendingTasks.forEach { row ->
            runCatching { Json.decodeFromString<Map<String, String>>(row.attachmentFilesJson) }.getOrDefault(emptyMap()).keys.forEach { add("${row.taskRecordId}/$it") }
        }
        addAll(runCatching { Json.decodeFromString<Map<String, String>>(serviceFormDraft?.attachmentFilesJson ?: "{}") }.getOrDefault(emptyMap()).keys)
    }
    val taskMediaKeys = workDrafts.tasks.flatMap { task -> task.attachments.map { Triple(task.id, it.id, it.uploadedAtUtc) } }
    LaunchedEffect(taskMediaKeys, serviceFormDraft?.savedAtUtc, pendingTasks.map { it.attachmentFilesJson }) {
        for ((recordId, attachmentId, uploadedAt) in taskMediaKeys) {
            val attachment = workDrafts.tasks.firstOrNull { it.id == recordId }?.attachments.orEmpty().firstOrNull { it.id == attachmentId } ?: continue
            val stored = "$recordId/$attachmentId" in storedTaskMedia
            if (!stored && (uploadedAt == null || attachment.uri.isNotBlank())) continue
            try {
                val uri = if (stored) loadPendingTaskAttachment(flight.id, recordId, attachmentId)
                    else loadTaskAttachment(flight.id, recordId, attachmentId, checkNotNull(uploadedAt))
                if (uri != null) workDrafts = workDrafts.copy(tasks = workDrafts.tasks.map { task ->
                    if (task.id == recordId) task.copy(attachments = task.attachments.map {
                        if (it.id == attachmentId) it.copy(uri = uri, ownedCapture = false) else it
                    }) else task
                })
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) { /* Saved media remains retained while its preview is unavailable. */ }
        }
    }
    val knownTaskIds = Json.decodeFromString<List<String>>(knownTaskIdsJson).toSet()
    val baselineTasks = Json.decodeFromString<Map<String, String>>(taskBaselineInputs)
    val forcedTaskIds = pendingTasks.filter { it.status != "pending" && it.changeId in reviewedTaskChanges }.map { it.taskRecordId }.toSet()
    val automaticEdits = arrivalEdits + departureEdits
    val taskChanges = taskEditorChanges(workDrafts.tasks, knownTaskIds, baselineTasks, pendingTasks,
        forcedTaskIds, storedTaskMedia, entryZone).map { change ->
        val id = change.taskRecordId
        if (id in knownTaskIds && change.input != null && automaticEdits.any { it.serviceName == null && it.id == id })
            change.copy(expectedInput = baselineTasks[id]?.let { Json.decodeFromString<SaveFlightTaskRequest>(it) })
        else change
    }
    val tasksEnabled = !flight.isApprovalLocked && flight.canSaveTasks &&
        !tasksNeedReview && !flight.hasCancellationSubmission && !saving && workArrivalReady
    val knownServiceIds = Json.decodeFromString<List<String>>(knownServiceIdsJson).toSet()
    val baselineServices = Json.decodeFromString<Map<String, String>>(serviceBaselineInputs)
    val forcedServiceIds = pendingServices.filter { it.status != "pending" && it.changeId in reviewedServiceChanges }.map { it.serviceRecordId }.toSet()
    val serviceChanges = serviceEditorChanges(workDrafts.services, knownServiceIds, baselineServices, pendingServices,
        forcedServiceIds, storedServiceMedia, entryZone).map { change ->
        val id = change.serviceRecordId
        if (id in knownServiceIds && change.input != null && automaticEdits.any { it.serviceName != null && it.id == id })
            change.copy(expectedInput = baselineServices[id]?.let { Json.decodeFromString<SaveFlightServiceRequest>(it) })
        else change
    }
    val servicesEnabled = !flight.isApprovalLocked && flight.canSaveServices &&
        !servicesNeedReview && !flight.hasCancellationSubmission && !saving && workArrivalReady
    val actualArrivalForServices = if (arrivalEnabled && arrivalChanged) input().ata else pendingInput?.takeIf { pending?.status == "pending" }?.ata ?: arrival?.ata
    val actualDepartureForServices = if (departureEnabled && departureChanged) departureTime else pendingDepartureInput?.atd ?: departure?.atd
    val departureBeforeArrival = runCatching {
        java.time.OffsetDateTime.parse(departureTime).toInstant() < java.time.OffsetDateTime.parse(actualArrivalForServices).toInstant()
    }.getOrDefault(false)
    val departureChronologyMessage = stringResource(R.string.flight_departure_before_arrival)
    val departureSaveRequested = departureEnabled && (departureChanged || reviewedDepartureChangeId != null)
    val departureResources = remember(departureSaveRequested, resourceDrafts, departureTime, entryZone) {
        if (departureSaveRequested) resourceDrafts.fitDeparture(departureTime, entryZone) else null
    }
    val departureConflict = remember(departureSaveRequested, workDrafts, departureTime, entryZone, departureResources) {
        if (departureSaveRequested) workDrafts.departureConflict(departureTime, entryZone)
            ?: departureResources?.conflict?.departureConflict() else null
    }
    val departureWorkError = when {
        departureConflict != null -> departureConflict.message()
        !departureResources?.edits.isNullOrEmpty() -> stringResource(when {
            resourcesNeedReview -> R.string.review_resources_online
            !resourcesEnabled -> R.string.work_time_locked
            else -> R.string.work_departure_resource_end
        })
        else -> null
    }
    val departureServiceChanges = if (servicesEnabled && (servicesChanged || forcedServiceIds.isNotEmpty())) serviceChanges else emptyList()
    val proposedDeparture = SaveFlightDepartureRequest(departureTime).takeIf { departureSaveRequested }
    val departureBeforeFirstReturn = proposedDeparture?.let {
        flight.departureOverlapsFirstReturn(it, pendingRtrOccurrences)
    } == true
    val returnFlight = editedReturn?.reviewed ?: flight
    val rtrErrors = rtrDraft?.errors(returnFlight, catalogs, entryZone, editedReturn?.baseline, pendingRtrOccurrences,
        proposedDeparture ?: queuedDeparture).orEmpty()
    val departureReturnMessage = stringResource(R.string.rtr_form_flight_departure_before_first)
    val changedServiceSaves = serviceChanges.filter { it.input != null }.map { it.serviceRecordId }.toSet()
    val overlapErrors = serviceOverlapValidation(workDrafts.services, entryZone, changedServiceSaves)
    val serviceCompletionErrors = when {
        departureSaveRequested -> validateDepartureServices(flight.services, pendingServices, departureServiceChanges)
        actualDepartureForServices?.isNotBlank() == true && changedServiceSaves.isNotEmpty() ->
            departureServiceCompletionValidation(workDrafts.services, flight.services, pendingServices, serviceChanges, entryZone, changedServiceSaves)
        else -> emptyMap()
    }
    val changedTaskSaves = taskChanges.filter { it.input != null }.map { it.taskRecordId }.toSet()
    val taskCompletionRequired = departureSaveRequested || actualDepartureForServices?.isNotBlank() == true && changedTaskSaves.isNotEmpty()
    val taskCompletionErrors = if (taskCompletionRequired) departureTaskCompletionValidation(workDrafts.tasks,
        flight.tasks, pendingTasks, taskChanges, entryZone, if (departureSaveRequested) null else changedTaskSaves) else emptyMap()
    val parentTimesChanged = arrivalEnabled && arrivalChanged || departureEnabled && departureChanged
    val parentBoundsErrors = if (parentTimesChanged) serviceActualBoundsValidation(workDrafts.services, entryZone,
        actualArrivalForServices, actualDepartureForServices) else emptyMap()
    val changedServiceErrors = if (validationAttempted) serviceChanges.mapNotNull { change -> change.input?.let { value ->
        workDrafts.services.firstOrNull { it.id == change.serviceRecordId }?.let { draft ->
            draft.id to serviceEditorValidation(draft, value, flight, catalogs, serviceVersion, actualArrivalForServices, actualDepartureForServices)
        }
    } }.toMap() else emptyMap()
    val serviceErrors = if (validationAttempted) (changedServiceErrors.keys + parentBoundsErrors.keys + serviceCompletionErrors.keys + overlapErrors.keys).associateWith { id ->
        changedServiceErrors[id].orEmpty() + parentBoundsErrors[id].orEmpty() + serviceCompletionErrors[id].orEmpty() + overlapErrors[id].orEmpty()
    } else emptyMap()
    val taskParentBoundsErrors = if (parentTimesChanged) taskActualBoundsValidation(workDrafts.tasks, entryZone,
        actualArrivalForServices, actualDepartureForServices) else emptyMap()
    val changedTaskErrors = if (validationAttempted) taskChanges.mapNotNull { change -> change.input?.let { value ->
        workDrafts.tasks.firstOrNull { it.id == change.taskRecordId }?.let { draft ->
            draft.id to taskEditorValidation(draft, value, flight, catalogs, taskVersion, actualArrivalForServices, actualDepartureForServices)
        }
    } }.toMap() else emptyMap()
    val taskErrors = if (validationAttempted) (changedTaskErrors.keys + taskParentBoundsErrors.keys + taskCompletionErrors.keys).associateWith { id ->
        changedTaskErrors[id].orEmpty() + taskParentBoundsErrors[id].orEmpty() + taskCompletionErrors[id].orEmpty()
    } else emptyMap()
    val taskActualBoundsMessage = stringResource(R.string.actuals_task_bounds)
    val taskReviewMessage = stringResource(R.string.task_sync_review)
    val taskCompletionMessage = stringResource(if (departureSaveRequested) R.string.departure_tasks_incomplete else R.string.task_departed_periods_required)
    val actualBoundsMessage = stringResource(R.string.actuals_service_bounds)
    val finishRecordingMessage = stringResource(R.string.service_finish_recording)
    val serviceReviewMessage = stringResource(R.string.service_sync_review)
    val serviceCompletionMessage = stringResource(if (departureSaveRequested) R.string.departure_services_incomplete else R.string.service_departed_periods_required)
    val mediaSession = rememberFlightMediaSession()
    fun updateWorkDrafts(next: FlightWorkDrafts) {
        val retained = (next.services.flatMap { it.attachments } + next.tasks.flatMap { it.attachments }).map { it.uri }.toSet()
        (workDrafts.services.flatMap { it.attachments } + workDrafts.tasks.flatMap { it.attachments })
            .filter { it.ownedCapture && it.uri !in retained }.forEach { mediaSession.delete(it.uri) }
        workDrafts = next
    }
    fun applyTaskReview(latest: FlightDetail, useRecordedEnds: Boolean = false) {
        // The queue retains the server record originally reviewed before offline edits.
        val previous = taskReviewed.associateBy { it.id }.toMutableMap()
        pendingTasks.forEach { row -> row.reviewedTaskJson?.let { raw ->
            runCatching { Json.decodeFromString<FlightTaskRecord>(raw) }.getOrNull()?.let { previous[it.id] = it }
        } }
        val review = reviewTaskEnds(workDrafts.tasks, previous.values.toList(), latest.tasks, entryZone, useRecordedEnds)
        if (review.conflictedTaskIds.isNotEmpty()) {
            pendingTaskEndReviewJson = Json.encodeToString(latest)
        } else {
            workDrafts = workDrafts.copy(tasks = review.items)
            taskReviewedJson = Json.encodeToString(latest.tasks)
            taskVersion = latest.rowVersion
            reviewedTaskChangesJson = Json.encodeToString(pendingTasks.filter { it.status != "pending" }.map { it.changeId })
            pendingTaskEndReviewJson = null
        }
    }
    val closeForm = { mediaSession.clear(); onClose() }
    val resources = androidx.compose.ui.platform.LocalResources.current
    val saveChanges: (Boolean, String?) -> Unit = save@{ acknowledgeConflict, arrivalConfirmation ->
        if (saving) return@save
        savedMessage = null
        validationAttempted = true
        duplicateJson = null
        val identityError = if (flight.isApprovalLocked) null else identityValidation?.invoke()
        val arrivalValue = input()
        val saveArrivalInput = arrivalEnabled && (arrivalChanged || reviewedChangeId != null)
        val saveDepartureInput = departureSaveRequested
        val saveServiceInput = workArrivalReady && !flight.isApprovalLocked && (servicesChanged || forcedServiceIds.isNotEmpty())
        val saveTaskInput = workArrivalReady && !flight.isApprovalLocked && (tasksChanged || forcedTaskIds.isNotEmpty())
        val saveFormDraft = saveServiceInput || saveTaskInput
        val arrivalValid = !saveArrivalInput || aircraftAvailable && arrivalValue.validationErrors(arrivalVersion, flight.scheduledArrivalUtc).isEmpty() &&
            arrivalRemarksValid && parentBoundsErrors.isEmpty() && taskParentBoundsErrors.isEmpty()
        val departureValid = !saveDepartureInput || departureTime.isNotBlank() && !departureBeforeArrival && !departureBeforeFirstReturn && !departureNeedsReview &&
            parentBoundsErrors.isEmpty() && taskParentBoundsErrors.isEmpty() && departureWorkError == null &&
            serviceCompletionErrors.isEmpty() && taskCompletionErrors.isEmpty()
        val checkedServices = serviceChanges.mapNotNull { change -> change.input?.let { value ->
            workDrafts.services.firstOrNull { it.id == change.serviceRecordId }?.let { draft ->
                serviceEditorValidation(draft, value, flight, catalogs, serviceVersion, actualArrivalForServices, actualDepartureForServices)
            }
        } }
        val servicesValid = !saveServiceInput || servicesEnabled && checkedServices.all { it.isEmpty() } && serviceCompletionErrors.isEmpty() && overlapErrors.isEmpty()
        val checkedTasks = taskChanges.mapNotNull { change -> change.input?.let { value ->
            workDrafts.tasks.firstOrNull { it.id == change.taskRecordId }?.let { draft ->
                taskEditorValidation(draft, value, flight, catalogs, taskVersion, actualArrivalForServices, actualDepartureForServices)
            }
        } }
        val tasksValid = !saveTaskInput || tasksEnabled && checkedTasks.all { it.isEmpty() } && taskCompletionErrors.isEmpty()
        val resourceErrors = if (resourceSaveRequested && (resourcesChanged || resourcesReloaded))
            resourceDrafts.validationErrors(flight, catalogs, entryZone) else emptyMap()
        val resourceValid = resourceErrors.isEmpty()
        val anyInput = resourceSaveRequested || !flight.isApprovalLocked && identityHasChanges || saveArrivalInput || saveDepartureInput ||
            saveServiceInput || saveTaskInput || rtrDraft != null
        if (rtrDraft != null && !canSaveRtr) {
            saveError = rtrPrerequisiteMessage
        } else if (rtrErrors.isNotEmpty()) {
            saveError = rtrValidationMessage
            validationRequest++
        } else if (identityError != null) {
            saveError = identityError
        } else if (mediaSession.hasActiveRecording) {
            saveError = finishRecordingMessage
        } else if (departureBeforeArrival && saveDepartureInput) {
            saveError = departureChronologyMessage
        } else if (departureBeforeFirstReturn && saveDepartureInput) {
            saveError = departureReturnMessage
        } else if (saveDepartureInput && departureWorkError != null) {
            saveError = null
        } else if (parentBoundsErrors.isNotEmpty()) {
            saveError = actualBoundsMessage
        } else if (taskParentBoundsErrors.isNotEmpty()) {
            saveError = taskActualBoundsMessage
        } else if ((saveServiceInput || saveDepartureInput) && serviceCompletionErrors.isNotEmpty()) {
            saveError = serviceCompletionMessage
        } else if ((saveTaskInput || saveDepartureInput) && taskCompletionErrors.isNotEmpty()) {
            saveError = taskCompletionMessage
        } else if (saveServiceInput && !servicesValid && checkedServices.all { it.isEmpty() }) {
            saveError = serviceReviewMessage
        } else if (saveTaskInput && !tasksValid && checkedTasks.all { it.isEmpty() }) {
            saveError = taskReviewMessage
        } else if (anyInput && arrivalValid && departureValid && servicesValid && tasksValid && resourceValid &&
            (saveArrivalInput || saveDepartureInput) && flight.cancellationSubmissions.any {
                !it.submittedByEmployee.staffMemberId.equals(flight.currentStaffMemberId, true)
            } && !acknowledgeConflict) {
            canceledReportArrivalConfirmation = arrivalConfirmation
            confirmCanceledReport = true
        } else if (anyInput && arrivalValid && departureValid && servicesValid && tasksValid && resourceValid) {
            saving = true; saveError = null
            val workSnapshot = workDrafts
            val workFingerprint = serviceEditorFingerprint(workSnapshot.services, workSnapshot.tasks)
            val ink = signature
            val signedAt = if (signature.isNotBlank()) signatureSignedAtUtc else null
            val departureValue = SaveFlightDepartureRequest(departureTime, signatureSignedAtUtc = signedAt,
                remarks = departureRemarks).normalized()
            val localRows = workDrafts.services.filter { it.id !in knownServiceIds && it.period.start.isBlank() }
            val publishedOrQueuedTaskIds = knownTaskIds + taskChanges.filter { it.input != null }.map { it.taskRecordId }
            val localTasks = workDrafts.tasks.filter { it.id !in publishedOrQueuedTaskIds }
            val draftValue = FlightServiceEditorDraft(entryZone.id, localRows, localTasks)
            val localAttachments = localRows.flatMap { row -> row.attachments.map { row.id to it } } +
                localTasks.flatMap { row -> row.attachments.map { row.id to it } }
            val durableDraft = FlightServiceFormDraft(Json.encodeToString(draftValue), localAttachments.map { (recordId, attachment) ->
                FlightServiceFormDraftAttachment(recordId, attachment.serviceAttachmentInput("$recordId/${attachment.id}" in storedServiceMedia))
            })
            formScope.launch {
                try {
                    // The coordinator validates and commits every section as one durable save.
                    onSaveBatch(arrivalConfirmation) {
                        suspend fun saveArrival() {
                            onSaveArrival(flight.copy(rowVersion = arrivalVersion,
                                arrivalSubmissions = Json.decodeFromString<List<FlightArrivalSubmission>>(arrivalReviewedSnapshot)),
                                arrivalValue.copy(acknowledgeConflictingSubmission = acknowledgeConflict))
                        }
                        suspend fun saveDeparture() {
                            val content = if (ink.isNotBlank()) withContext(Dispatchers.Default) { signaturePngContent(ink) } else null
                            onSaveDeparture(flight.copy(rowVersion = departureVersion,
                                departureSubmissions = Json.decodeFromString(departureReviewedSnapshot)),
                                departureValue.copy(signatureContent = content, acknowledgeConflictingSubmission = acknowledgeConflict))
                        }
                        val previousArrival = Json.decodeFromString<List<FlightArrivalSubmission>>(arrivalReviewedSnapshot)
                            .firstOrNull { it.submittedByEmployee.staffMemberId.equals(flight.currentStaffMemberId, true) }?.ata
                        val previousDeparture = flight.copy(departureSubmissions = Json.decodeFromString(departureReviewedSnapshot)).visibleDeparture()?.atd
                        val relaxArrival = parentTimeRelaxesBounds(previousArrival, arrivalValue.ata, arrival = true)
                        val relaxDeparture = parentTimeRelaxesBounds(previousDeparture, departureValue.atd, arrival = false)
                        if (saveArrivalInput && relaxArrival) saveArrival()
                        if (saveDepartureInput && relaxDeparture) saveDeparture()
                        // Import legacy Task draft files before replacing the combined local draft.
                        if (saveTaskInput && taskChanges.isNotEmpty()) {
                            onSaveTasks(flight.copy(rowVersion = taskVersion, tasks = taskReviewed), taskChanges)
                        }
                        if (saveFormDraft) {
                            onSaveServices(flight.copy(rowVersion = serviceVersion, services = serviceReviewed), serviceChanges, durableDraft)
                        }
                        if (saveArrivalInput && !relaxArrival) saveArrival()
                        if (saveDepartureInput && !relaxDeparture) saveDeparture()
                        if (resourceSaveRequested) {
                            val reviewed = resourceReviewedJson?.let { Json.decodeFromString<FlightResourceCollections>(it) }
                                ?: flight.resourceCollections()
                            val changed = if (resourcesReloaded) resourceInputs else resourceInputs.changedSince(resourceBase)
                            onSaveResources(flight.copy(rowVersion = if (resourceReviewedJson == null) flight.rowVersion else resourceVersion),
                                changed, reviewed)
                        }
                        if (rtrDraft != null) {
                            val ink = rtrDraft.signature.takeIf(String::isNotBlank)?.let { withContext(Dispatchers.Default) { signaturePngContent(it) } }
                            val request = rtrDraft.input(entryZone).let { it.copy(departure = it.departure?.copy(signatureContent = ink)) }
                            onSaveReturnToRamp(returnFlight, rtrDraft.id, request, rtrDraft.preview(returnFlight, catalogs, editedReturn?.baseline))
                        }
                    }
                    // A failed later section must leave every editor dirty, including its review state.
                    if (saveArrivalInput) {
                        if (actualAircraftId == null) actualAircraftId = arrivalValue.aircraftTypeId
                        arrivalBaseline = Json.encodeToString(arrivalValue)
                        queuedBaseline = Json.encodeToString(arrivalValue)
                        reviewedChangeId = null
                    }
                    if (saveFormDraft) {
                        if (saveTaskInput) {
                            taskBaseline = taskEditorFingerprint(workSnapshot.tasks)
                            taskBaselineInputs = Json.encodeToString(workSnapshot.tasks.associate { it.id to taskInputFingerprint(it.taskInput(entryZone)) })
                            knownTaskIdsJson = Json.encodeToString((knownTaskIds + taskChanges.filter { it.input != null }.map { it.taskRecordId } -
                                taskChanges.filter { it.input == null }.map { it.taskRecordId }.toSet()).toList())
                            reviewedTaskChangesJson = "[]"
                        }
                        serviceBaseline = serviceEditorFingerprint(workSnapshot.services)
                        serviceBaselineInputs = Json.encodeToString(workSnapshot.services.associate { it.id to serviceInputFingerprint(it.serviceInput(entryZone)) })
                        knownServiceIdsJson = Json.encodeToString((knownServiceIds + serviceChanges.filter { it.input != null }.map { it.serviceRecordId } -
                            serviceChanges.filter { it.input == null }.map { it.serviceRecordId }.toSet()).toList())
                        reviewedServiceChangesJson = "[]"
                    }
                    // A later edit cannot be claimed by an earlier disk-save snapshot.
                    if (serviceEditorFingerprint(workDrafts.services, workDrafts.tasks) == workFingerprint) {
                        if (saveArrivalInput) arrivalEdits = emptyList()
                        if (saveDepartureInput) {
                            departureEdits = emptyList()
                            resourceEdits = emptyMap()
                        }
                        if (!flight.isFlight || !saveArrivalInput && !workArrivalReady) {
                            // Standalone planning and non-flight orders keep their original close-on-save flow.
                            closeForm()
                        } else {
                            if (saveDepartureInput) {
                                originalAtd = departureValue.atd
                                departureBaselineAtd = atd
                                departureBaselineRemarks = departureRemarks
                                signature = ""
                                signatureSignedAtUtc = null
                                queuedDepartureBaseline = Json.encodeToString(departureValue)
                                reviewedDepartureChangeId = null
                            }
                            if (resourceSaveRequested) {
                                resourceDraftJson = null
                                resourceBaseJson = null
                                resourceReviewedJson = null
                                resourcesReloaded = false
                            }
                            if (rtrDraft != null) {
                                rtrDraftJson = null
                                returnRevision++
                            }
                            validationAttempted = false
                            savedMessage = when {
                                rtrDraft != null -> resources.getString(if (rtrDraft.departure.start.isBlank())
                                    R.string.sequence_return_saved else R.string.sequence_return_closed, rtrDraft.sequence)
                                saveDepartureInput -> resources.getString(R.string.sequence_departure_saved)
                                saveArrivalInput -> resources.getString(R.string.sequence_arrival_saved)
                                else -> resources.getString(R.string.sequence_changes_saved)
                            }
                            revealAfterChange = when {
                                rtrDraft != null -> "returns-to-ramp:" + rtrDraft.id
                                saveDepartureInput -> "returns-to-ramp"
                                saveArrivalInput -> "arrival"
                                else -> null
                            }
                            onFlightSaved()
                        }
                    }
                } catch (cancelled: CancellationException) { throw cancelled }
                catch (error: DuplicateFlightException) {
                    duplicateJson = Json.encodeToString(error.duplicate)
                    if (error.duplicate.arrivalWarningConfirmation == null) validationRequest++
                }
                catch (error: Exception) {
                    saveError = error.userMessage()
                    if (flight.isFlight) validationRequest++
                }
                finally { saving = false }
            }
        }
        if (!arrivalValid || !departureValid || !servicesValid || !tasksValid || !resourceValid || mediaSession.hasActiveRecording ||
            flight.isFlight && saveError != null) {
            validationRequest++
        }
    }
    var picker by rememberSaveable { mutableStateOf<String?>(null) }
    LaunchedEffect(arrivalEnabled) {
        if (!arrivalEnabled && picker in listOf("ata", "aircraft")) picker = null
    }
    LaunchedEffect(departureEnabled) {
        if (!departureEnabled && picker in listOf("atd", "signature")) picker = null
    }
    var confirmDiscard by rememberSaveable { mutableStateOf(false) }
    var switchToFlight by remember { mutableStateOf<(() -> Unit)?>(null) }
    var openAfterDiscard by rememberSaveable { mutableStateOf<Pair<String, String>?>(null) }
    // A queued duplicate can be retried, but its unchanged input is already saved on this device.
    val hasChanges = planningReview?.edited ?: (resourcesChanged || resourcesReloaded || (identityHasChanges && pendingDuplicate == null) ||
        arrivalChanged || departureChanged || servicesChanged || tasksChanged || rtrDraft != null
    )
    fun openExistingFlight(id: String, key: String) {
        if (saving) return
        if (hasChanges) {
            openAfterDiscard = id to key
            confirmDiscard = true
        } else {
            closeForm()
            onOpenExistingFlight(id, key)
        }
    }
    val requestClose = {
        if (saving) Unit else if (picker != null) picker = null else if (hasChanges) confirmDiscard = true else closeForm()
    }
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val unavailable = stringResource(R.string.flights_card_aircraft_unavailable)
    val savedModel = arrival?.takeIf { it.aircraftTypeId.equals(aircraftId, true) }?.aircraftTypeModel
        ?: flight.aircraftTypeModel?.takeIf { flight.aircraftTypeId.equals(aircraftId, true) }
    val savedLabel = stringResource(if (actualAircraftId == null) R.string.flights_scheduled else R.string.arrival_saved_aircraft_group)
    val aircraftChoices = remember(aircraftTypes, aircraftId, savedModel, unavailable, savedLabel) {
        val choices = aircraftTypes.map { ArrivalChoice(it.id, it.model, it.manufacturer) }.toMutableList()
        if (aircraftId.isNotBlank() && choices.none { it.id.equals(aircraftId, true) }) {
            choices += ArrivalChoice(aircraftId, savedModel ?: unavailable, savedLabel)
        }
        choices.sortedBy { it.title }
    }
    val selectedAircraft = aircraftChoices.firstOrNull { it.id.equals(aircraftId, true) }?.title.orEmpty()
    fun removeArrival() {
        workDrafts = workDrafts.undoActualEdits(arrivalEdits)
        arrivalEdits = emptyList()
        ata = ""; originalAta = null
        actualAircraftId = null
        tailNumber = baselineArrival.aircraftTailNumber
        reference = baselineArrival.customerWorkReferenceNumber.orEmpty(); arrivalRemarks = baselineArrival.remarks.orEmpty()
    }
    fun undoDepartureTimeEdits() {
        workDrafts = workDrafts.undoActualEdits(departureEdits)
        departureEdits = emptyList()
        if (resourceEdits.isNotEmpty()) updateResourceDrafts(resourceDrafts.undoDeparture(resourceEdits))
        resourceEdits = emptyMap()
    }
    fun removeDeparture() {
        undoDepartureTimeEdits()
        atd = ""; originalAtd = null; signature = ""; signatureSignedAtUtc = null
        departureRemarks = initialDepartureRemarks
    }
    fun openPicker(kind: String) {
        focus.clearFocus(); keyboard?.hide()
        picker = kind
    }
    val serviceMetadata = flightServiceRecordMetadata(flight, pendingServices)
    val taskMetadata = flightTaskRecordMetadata(flight, pendingTasks)
    val deletedServiceCards = pendingDeletedServiceDrafts(flight, pendingServices, catalogs, entryZone)
    val deletedTaskCards = pendingDeletedTaskDrafts(flight, pendingTasks, catalogs, entryZone)
    val submittedServices = (workDrafts.services.filter { it.id in serviceMetadata } + deletedServiceCards).distinctBy { it.id }
    val submittedTasks = (workDrafts.tasks.filter { it.id in taskMetadata } + deletedTaskCards).distinctBy { it.id }
    val reviewTargets = flightReviewTargets(pending, pendingDeparture, pendingServices, pendingTasks, pendingReturnsToRamp)
    val arrivalTimes = if (recoveringArrival || requiresReview) remember(flight.scheduledArrivalUtc, workDrafts, actualDepartureForServices, entryZone) {
        arrivalReviewTimes(flight.scheduledArrivalUtc, workDrafts, actualDepartureForServices, entryZone)
    } else null
    suspend fun saveReviewedSection(latest: FlightDetail, target: FlightOperationReviewTarget, write: suspend () -> Unit) {
        onSaveReviewed(latest, target, write)
        val members = reviewBatch?.revisions.orEmpty()
        val remaining = if (members[target.navigationKey()] != target.changeId) emptyMap()
            else reviewTargets.filter { it.navigationKey() != target.navigationKey() && members[it.navigationKey()] == it.changeId }
                .associate { it.navigationKey() to it.changeId }
        reviewedSave = remaining to resources.getString(when (target.kind) {
            "arrival" -> R.string.review_saved_arrival
            "departure" -> R.string.review_saved_departure
            "service" -> R.string.review_saved_service
            "task" -> R.string.review_saved_task
            else -> R.string.review_saved
        })
    }
    fun openReview(target: FlightOperationReviewTarget) {
        if (saving) return
        if (mediaSession.hasActiveRecording) { saveError = finishRecordingMessage; validationRequest++; return }
        mediaSession.stopAudio(); saving = true; saveError = null
        formScope.launch {
            try {
                if (target.kind == "returns-to-ramp") {
                    val row = pendingReturnsToRamp.first { it.occurrenceId == target.recordId && it.changeId == target.changeId }
                    val occurrence = rtrOccurrences.firstOrNull { it.id == row.occurrenceId } ?: row.preview(Json)
                    validationState.revealTarget(target.navigationKey())
                    if (row.attemptInputJson != null) return@launch
                    openRtrUpdate(occurrence, row)
                    return@launch
                }
                val latest = when (target.kind) { "service" -> onReviewServices(); "task" -> onReviewTasks(); else -> onReviewArrival() }
                val reviewZone = stationTimeZone(latest.stationTimeZoneId)
                when (target.kind) {
                    "arrival", "departure" -> {
                        val explicitId = if (target.kind == "arrival") pendingInput?.targetSubmissionId else pendingDepartureInput?.targetSubmissionId
                        val id = explicitId ?: if (target.kind == "arrival") latest.visibleArrival()?.id else latest.visibleDeparture()?.id
                        updateSnapshot = Json.encodeToString(latest)
                        updateReviewMode = true
                        updateReviewCached = latest.fromCache
                        updateSection = "${target.kind}:${id.orEmpty()}"
                    }
                    "service" -> {
                        val row = pendingServices.first { it.serviceRecordId == target.recordId && it.changeId == target.changeId }
                        val recorded = latest.services.firstOrNull { it.id == row.serviceRecordId }
                        val value = (row.reviewSourceInputJson ?: row.inputJson)?.let { Json.decodeFromString<SaveFlightServiceRequest>(it) } ?: recorded?.input()
                        val local = value?.toEditorDraft(row.serviceRecordId,
                            recorded?.serviceName ?: catalogs.services.firstOrNull { it.id == value.serviceId }?.name.orEmpty(),
                            recorded ?: row.reviewedRecord(), catalogs, reviewZone) ?: FlightServiceDraft(id = row.serviceRecordId)
                        workUpdateSnapshot = Json.encodeToString(FlightWorkUpdateSnapshot(latest,
                            FlightWorkDrafts(services = listOf(local)), true, reviewMode = true, fromCache = latest.fromCache))
                    }
                    "task" -> {
                        val row = pendingTasks.first { it.taskRecordId == target.recordId && it.changeId == target.changeId }
                        val recorded = latest.tasks.firstOrNull { it.id == row.taskRecordId }
                        val value = (row.reviewSourceInputJson ?: row.inputJson)?.let { Json.decodeFromString<SaveFlightTaskRequest>(it) } ?: recorded?.input()
                        val local = value?.toTaskEditorDraft(row.taskRecordId, recorded ?: row.reviewedRecord(), catalogs, reviewZone)
                            ?: FlightTaskDraft(id = row.taskRecordId)
                        workUpdateSnapshot = Json.encodeToString(FlightWorkUpdateSnapshot(latest,
                            FlightWorkDrafts(tasks = listOf(local)), false,
                            taskNumber = (submittedTasks.indexOfFirst { it.id == row.taskRecordId } + 1).coerceAtLeast(1),
                            reviewMode = true, fromCache = latest.fromCache))
                    }
                }
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (error: Exception) { saveError = error.userMessage(); validationRequest++ }
            finally { saving = false }
        }
    }
    // A link to a failed row opens its exact editor. Ordinary queued rows still just scroll into view.
    val linkedReview = reviewTargets.firstOrNull { it.navigationKey() == initialNavigationKey }
    val linkedPending = flightPendingTargets(pending, pendingDeparture, pendingServices, pendingTasks)
        .firstOrNull { it.navigationKey() == initialNavigationKey }
    LaunchedEffect(initialNavigationKey, linkedReview, linkedPending) {
        if (initialNavigationConsumed || initialNavigationKey == null || initialNavigationKey.startsWith("returns-to-ramp:")) return@LaunchedEffect
        if (linkedReview != null || linkedPending != null) {
            initialNavigationConsumed = true
            withFrameNanos { }
            if (linkedReview != null) openReview(linkedReview)
            validationState.revealTarget(initialNavigationKey)
        }
    }
    fun openWorkUpdate(service: FlightServiceDraft? = null, task: FlightTaskDraft? = null) {
        val failed = reviewTargets.firstOrNull { it.recordId == (service?.id ?: task?.id) && it.kind == if (service != null) "service" else "task" }
        if (failed != null) { openReview(failed); return }

        if (saving) return
        if (mediaSession.hasActiveRecording) { saveError = finishRecordingMessage; validationRequest++; return }
        mediaSession.stopAudio()
        workUpdateSnapshot = Json.encodeToString(FlightWorkUpdateSnapshot(flight.copy(stationTimeZoneId = entryTimeZoneId),
            FlightWorkDrafts(listOfNotNull(service), listOfNotNull(task)), isService = service != null,
            taskNumber = (submittedTasks.indexOfFirst { it.id == task?.id } + 1).coerceAtLeast(1)))
    }
    val workTargets = if (workArrivalReady) workDrafts.navigationTargets() else emptyList()
    val cardFlight = flight.withPendingReturns(pendingReturnsToRamp).formCardSummary(listItem, workTargets).copy(stationTimeZoneId = entryTimeZoneId)
    var activeTargetIndex by remember { mutableIntStateOf(0) }
    var completedTargetIndex by remember { mutableIntStateOf(0) }
    fun navigateWork(completed: Boolean) {
        val matches = workTargets.filter { it.completed == completed }
        if (matches.isEmpty()) return
        focus.clearFocus(); keyboard?.hide()
        val index = if (completed) completedTargetIndex++ else activeTargetIndex++
        formScope.launch { validationState.revealTarget(matches[index.mod(matches.size)].key) }
    }
    val needsReview = progressStatus in listOf(FlightProgressStatus.ArrivalNeedsReview,
        FlightProgressStatus.DepartureNeedsReview, FlightProgressStatus.CancellationNeedsReview) ||
        pending?.let { it.status != "pending" } == true || pendingDeparture?.let { it.status != "pending" } == true ||
        pendingServices.any { it.status != "pending" } || pendingTasks.any { it.status != "pending" } ||
        pendingReturnsToRamp.any { it.status != "pending" } || resourcesNeedReview
    val pendingTarget = flightPendingTargets(pending, pendingDeparture, pendingServices, pendingTasks, pendingReturnsToRamp)
        .firstOrNull()?.navigationKey() ?: pendingResources?.let { "resources" }
    val pendingLabel = when {
        needsReview -> stringResource(R.string.flight_card_needs_review)
        progressStatus == FlightProgressStatus.CancellationRevertPending -> stringResource(R.string.flight_card_revert_pending)
        pending != null || pendingDeparture != null || pendingServices.isNotEmpty() || pendingTasks.isNotEmpty() || pendingReturnsToRamp.isNotEmpty() || pendingResources != null ||
            progressStatus == FlightProgressStatus.CancellationPendingSync -> stringResource(R.string.flight_card_pending_sync)
        else -> null
    }
    val formTitle = stringResource(when {
        !flight.isFlight -> R.string.form_non_flight_order
        identityContent != null -> R.string.form_adhoc_flight
        else -> R.string.operations_title
    })
    val saveEnabled = !saving && resourcesLoaded && (resourceSaveRequested || !flight.isApprovalLocked && identityHasChanges ||
        arrivalEnabled && (arrivalChanged || reviewedChangeId != null) || departureSaveRequested ||
        servicesEnabled && (servicesChanged || forcedServiceIds.isNotEmpty()) ||
        tasksEnabled && (tasksChanged || forcedTaskIds.isNotEmpty()) || rtrDraft != null && canSaveRtr)
    val saveForm = { saveChanges(false, null) }
    val arrivalDraft = flight.isFlight && !workArrivalReady && !requiresReview && ata.isNotBlank()
    val departureDraft = flight.isFlight && workArrivalReady && !departureNeedsReview && savedDeparture == null && atd.isNotBlank()
    val saveLabel = when {
        arrivalDraft -> stringResource(if (identityContent != null && identityHasChanges)
            R.string.sequence_save_flight_arrival else R.string.sequence_save_arrival)
        departureDraft -> stringResource(R.string.sequence_save_departure)
        rtrDraft != null -> stringResource(if (rtrDraft.departure.start.isBlank())
            R.string.sequence_save_return else R.string.sequence_close_return, rtrDraft.sequence)
        else -> stringResource(R.string.operations_save)
    }
    val showReturnHint = flight.isFlight && !flight.hasCancellationSubmission &&
        (flight.canSaveTasks || flight.canSaveReturnsToRamp)
    val afterDeparture = stringResource(R.string.sequence_after_departure) to stringResource(R.string.rtr_form_title)
    FlightRecordingFormScaffold(flight, formTitle, saveLabel, loadCustomerLogo, requestClose,
        saveEnabled = if (planningReview?.readOnly == true) !saving else saveEnabled && planningReview?.canSave != false,
        saveLoading = saving, onSave = if (planningReview?.readOnly == true) requestClose else saveForm,
        progressStatus = progressStatus, review = planningReview?.bar ?: if (arrivalRecoveryPage)
            FlightReviewBar(stringResource(R.string.review_record_arrival), stringResource(R.string.review_save_arrival)) else null,
        savedMessage = savedMessage,
        compact = true, planning = identityContent != null, validationState = validationState,
        identityContent = { positioned ->
            Column(Modifier.fillMaxWidth().then(if (flight.isAdHocFlight)
                Modifier.flightFormNavigationTarget("adhoc", highlight = true) else Modifier),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (identityContent != null) {
                    if (planningReview != null && !planningReview.readOnly && duplicateNotice != null &&
                        duplicate?.arrivalWarningConfirmation == null && saveError == null) {
                        ReviewDuplicateNotice(duplicateNotice, ::openExistingFlight, Modifier.flightFormNavigationTarget("save-error"))
                    }
                    identityContent { switch ->
                        when {
                            saving -> Unit
                            mediaSession.hasActiveRecording -> { saveError = finishRecordingMessage; validationRequest++ }
                            servicesChanged || tasksChanged || resourcesChanged || departureChanged -> switchToFlight = switch
                            else -> switch()
                        }
                    }
                } else {
                    FlightListCard(cardFlight, onClick = null, loadCustomerLogo = loadCustomerLogo, detail = flight,
                        arrivalAtUtc = actualArrivalForServices.takeIf { workArrivalReady }, arrivalAircraft = savedArrival?.aircraftTypeModel,
                        reportStatus = cardFlight.cardReportStatus(localArrival = pending != null,
                            localDeparture = pendingDeparture != null,
                            localCancellation = progressStatus in listOf(FlightProgressStatus.CancellationPendingSync,
                                FlightProgressStatus.CancellationNeedsReview, FlightProgressStatus.CancellationRevertPending)),
                        pendingSyncLabel = pendingLabel, hasSyncError = needsReview,
                        onReviewClick = if (recoveringArrival) ({ formScope.launch { validationState.revealTarget("arrival") } })
                            else reviewTargets.firstOrNull()?.let { target -> { openReview(target) } }
                            ?: if (resourcesNeedReview) ({ formScope.launch { validationState.revealTarget("resources") } }) else null,
                        onPendingClick = pendingTarget?.let { target ->
                            { formScope.launch { validationState.revealTarget(target) }; }
                        },
                        onFlightNumberPositioned = positioned,
                        formActions = {
                            if (workTargets.isNotEmpty()) FlightWorkShortcuts(workTargets.count { !it.completed },
                                workTargets.count { it.completed }, ::navigateWork)
                        })
                }
                FlightCreationNote(flight, entryZone, compact = true)
                identityNote?.invoke()
                FlightApprovalNote(flight, entryZone)
            }
        }) {
        if (arrivalRecoveryPage && !online) ConnectionNotice(stringResource(R.string.review_offline_save_hint))
        reviewedSave?.let { (remaining, label) ->
            val next = reviewTargets.firstOrNull { remaining[it.navigationKey()] == it.changeId }
            Column(Modifier.flightFormNavigationTarget("review-saved"), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                FlightReviewStrip(label, when {
                    next != null -> stringResource(R.string.review_remaining)
                    pendingLabel != null && !needsReview -> pendingLabel
                    else -> ""
                }, ReviewTone.Success)
                if (next != null) FlightReviewRow(when (next.kind) {
                    "arrival" -> stringResource(R.string.review_arrival_row)
                    "departure" -> stringResource(R.string.review_departure_row)
                    "service" -> stringResource(R.string.review_next_service)
                    else -> stringResource(R.string.review_next_task,
                        (submittedTasks.indexOfFirst { it.id == next.recordId } + 1).coerceAtLeast(1))
                }, onReview = { openReview(next) })
            }
        }
        if (planningReview == null && duplicateNotice != null && duplicate?.arrivalWarningConfirmation == null && saveError == null) {
            androidx.compose.runtime.key(validationRequest) {
                DuplicateFlightNotice(duplicateNotice, ::openExistingFlight, Modifier.flightFormNavigationTarget("save-error"))
            }
        } else saveError?.let {
            InlineNotice(it, modifier = Modifier.flightFormNavigationTarget("save-error"), kind = InlineNoticeKind.Error)
        }
        if (planningReview != null) return@FlightRecordingFormScaffold
        Column(Modifier.flightFormNavigationTarget("arrival", highlight = true), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (recoveringArrival && arrivalTimes != null) ArrivalReviewContext(arrivalTimes, entryZone, missing = true)
            FlightSequenceTitle(stringResource(R.string.operations_arrival), when {
                !flight.isFlight || requiresReview -> null
                savedArrival != null && matchesPendingArrival && pending.status == "pending" -> FlightSequenceStatus.Syncing
                savedArrival != null -> FlightSequenceStatus.Recorded
                arrivalDraft -> FlightSequenceStatus.Draft
                else -> null
            })
            if (requiresReview && pendingInput != null) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    val employee = flight.assignedEmployees.firstOrNull { it.staffMemberId.equals(flight.currentStaffMemberId, true) }
                        ?: AssignedEmployee(flight.currentStaffMemberId.orEmpty(), "", "")
                    val saved = savedArrival?.takeIf { matchesPendingArrival } ?: FlightArrivalSubmission(
                        id = pending.changeId, submittedByEmployee = employee, ata = pendingInput.ata,
                        aircraftTypeId = pendingInput.aircraftTypeId,
                        aircraftTypeModel = aircraftChoices.firstOrNull { it.id == pendingInput.aircraftTypeId }?.title.orEmpty(),
                        aircraftTailNumber = pendingInput.aircraftTailNumber,
                        customerWorkReferenceNumber = pendingInput.customerWorkReferenceNumber,
                        receivedByEmployee = employee, remarks = pendingInput.remarks,
                        isAccepted = false, createdAtUtc = pending.savedAtUtc)
                    FlightSavedDetailsCard { FlightArrivalSummary(saved, entryZone) }
                    arrival?.let { original ->
                        FlightSubmissionNote(flightAttributionName(original.createdByDisplayName ?: original.submittedByEmployee.fullName, original.createdByUserId, original.submittedByEmployee.staffMemberId, flight.currentStaffMemberId),
                            original.createdAtUtc, entryZone, updatedByDisplayName = original.updatedByDisplayName?.let { flightAttributionName(it, original.updatedByUserId) },
                            updatedAtUtc = original.updatedAtUtc)
                    }
                    if (arrival == null) FlightSubmissionNote("", pending.savedAtUtc, entryZone, savedLocally = true)
                    FlightReviewRow(stringResource(R.string.review_arrival_row), { reviewTargets.firstOrNull { it.kind == "arrival" }?.let(::openReview) })
                }
            } else if (savedArrival != null) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    FlightSubmissionNote(flightAttributionName(savedArrival.createdByDisplayName ?: savedArrival.submittedByEmployee.fullName, savedArrival.createdByUserId, savedArrival.submittedByEmployee.staffMemberId, flight.currentStaffMemberId), savedArrival.createdAtUtc, entryZone,
                        updatedByDisplayName = savedArrival.updatedByDisplayName?.let { flightAttributionName(it, savedArrival.updatedByUserId) }, updatedAtUtc = savedArrival.updatedAtUtc,
                        savedLocally = savedArrival.id.isBlank(),
                        savedSummary = { FlightArrivalSummary(savedArrival, entryZone) },
                        updateLabel = stringResource(if (pending?.status?.let { it != "pending" } == true) R.string.flight_review_action else R.string.flight_submission_update_arrival_details),
                        needsReview = pending?.status?.let { it != "pending" } == true,
                        onUpdate = if (!saving && ((if (arrivalUpdateId.isBlank()) flight.arrivalEditable() else flight.canUpdateArrivalSubmission(arrivalUpdateId)) || pending?.status?.let { it != "pending" } == true)) ({
                            val failed = reviewTargets.firstOrNull { it.kind == "arrival" }
                            if (failed != null) openReview(failed) else {
                            updateReviewMode = false
                            updateSnapshot = Json.encodeToString(flight)
                            updateSection = "arrival:$arrivalUpdateId"
                            }
                        }) else null)
                }
            } else {
                if (pending != null && pending.status != "pending" && reviewedChangeId != pending.changeId) {
                    ArrivalFormMessage(stringResource(R.string.arrival_sync_review), error = true)
                    pending.error?.takeIf { pending.status != "pending" }?.let { ArrivalFormMessage(it, error = true) }
                    TextButton(enabled = !saving, onClick = { reviewTargets.firstOrNull { it.kind == "arrival" }?.let(::openReview) }) {
                        Text(stringResource(R.string.flight_review_action), color = MaterialTheme.colorScheme.error)
                    }
                } else if (pending != null && pending.status != "pending") ArrivalFormMessage(stringResource(R.string.arrival_review_before_save))
                ActualWorkNotice(arrivalEdits)
                FlightActualFormCard(
                    id = "actual-arrival", label = stringResource(R.string.operations_actual_arrival),
                    icon = Icons.Filled.FlightLand,
                    time = ata,
                    description = stringResource(R.string.arrival_choose_ata), enabled = arrivalEnabled,
                    removable = arrival == null && pending == null && !recoveringArrival,
                    showFields = recoveringArrival || arrivalChanged,
                    errorMessage = when {
                        ArrivalInputError.AtaRequired in errors -> stringResource(R.string.arrival_ata_required)
                        ArrivalInputError.AtaOutsideSchedule in errors -> stringResource(R.string.arrival_ata_outside_schedule)
                        else -> null
                    },
                    onOpen = { openPicker("ata") }, onRemove = ::removeArrival,
                ) {
                    FlightFormChoiceRow(stringResource(R.string.arrival_aircraft), selectedAircraft.ifBlank { stringResource(R.string.flight_form_required_field) },
                        stringResource(R.string.arrival_aircraft_type), isPlaceholder = selectedAircraft.isBlank(), enabled = arrivalEnabled,
                        errorMessage = when {
                            ArrivalInputError.AircraftRequired in errors -> stringResource(R.string.arrival_aircraft_required)
                            validationAttempted && arrivalEnabled && (arrivalChanged || reviewedChangeId != null) && !aircraftAvailable -> stringResource(R.string.arrival_aircraft_unavailable)
                            else -> null
                        }, onClick = { openPicker("aircraft") })
                    FlightFormDivider()
                    FlightFormTextRow(stringResource(R.string.arrival_tail_number), tailNumber.uppercase(java.util.Locale.ROOT), { tailNumber = it.uppercase(java.util.Locale.ROOT) },
                        stringResource(R.string.flight_form_required_field), keyboardOptions = KeyboardOptions(
                            capitalization = KeyboardCapitalization.Characters, imeAction = ImeAction.Next), enabled = arrivalEnabled,
                        errorMessage = if (ArrivalInputError.TailRequired in errors) stringResource(R.string.arrival_tail_required) else null)
                    FlightFormDivider()
                    FlightFormTextRow(stringResource(R.string.arrival_reference), reference.uppercase(java.util.Locale.ROOT), { reference = it.uppercase(java.util.Locale.ROOT) }, "", enabled = arrivalEnabled)
                    FlightFormDivider()
                    FlightFormValidation(if (validationAttempted && arrivalEnabled && !arrivalRemarksValid)
                        stringResource(R.string.flight_unknown_customer_arrival_remarks) else null) {
                        FlightFormRemarks(arrivalRemarks, { arrivalRemarks = it },
                            stringResource(R.string.operations_arrival_remarks), enabled = arrivalEnabled,
                            inGroup = true,
                            required = flight.requiresArrivalRemarks())
                    }
                }
                if (flight.requiresArrivalRemarks()) Text(stringResource(R.string.flight_unknown_customer_arrival_remarks),
                    Modifier.padding(horizontal = 14.dp), style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (ArrivalInputError.VersionRequired in errors) FlightFormValidation(stringResource(R.string.arrival_reload_required)) { }
                if (arrivalDraft && flight.arrivalEditable() && !arrivalRecoveryPage) FlightSequenceSave(saveLabel, saveEnabled, saveForm)
            }
        }
        if (!workArrivalReady) {
            if (arrivalRecoveryPage) return@FlightRecordingFormScaffold
            if (!flight.isApprovalLocked && !flight.hasCancellationSubmission && !requiresReview) {
                val afterArrival = stringResource(R.string.sequence_after_arrival) to stringResource(R.string.sequence_work_departure)
                FlightSequenceLocks(if (showReturnHint) listOf(afterArrival, afterDeparture) else listOf(afterArrival))
            }
            return@FlightRecordingFormScaffold
        }
        CompositionLocalProvider(LocalFlightMediaSession provides mediaSession) {
            val submittedMedia = rememberFlightComposerMedia(workDrafts.services.flatMap { it.attachments } + workDrafts.tasks.flatMap { it.attachments }) { }
            submittedMedia.error?.let { ArrivalFormMessage(it, error = true) }
            val showAddService = !flight.isApprovalLocked && flight.canAddServices != false
            val workTimeBounds = flightWorkTimeBounds(actualArrivalForServices, actualDepartureForServices)
            val serviceCount = workDrafts.services.size + deletedServiceCards.size
            if (showAddService || serviceCount > 0) {
                if (serviceErrors.values.any { "rowVersion" in it }) FlightFormValidation(stringResource(R.string.service_validation_version)) { }
                FlightFormSectionTitle(stringResource(R.string.work_services_count, serviceCount))
                val employee = defaultServiceEmployee(flight, catalogs)
                ScheduledServicesNotice(flight.id, flight.missingScheduledServices(workDrafts.services, catalogs),
                    enabled = servicesEnabled && employee != null) {
                    val additions = flight.scheduledServiceDrafts(workDrafts.services, catalogs, zone, workTimeBounds)
                    if (additions.isNotEmpty()) {
                        updateWorkDrafts(workDrafts.copy(services = workDrafts.services + additions))
                        revealAfterChange = "service:${additions.first().id}"
                    }
                }
                if (submittedServices.isNotEmpty()) Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
                    submittedServices.forEach { service -> androidx.compose.runtime.key(service.id) {
                        val recorded = flight.services.firstOrNull { it.id == service.id } ?: pendingServices.firstOrNull { it.serviceRecordId == service.id }?.reviewedRecord()
                        val error = serviceErrors[service.id]?.values?.firstOrNull()?.let { stringResource(it) }
                        FlightFormValidation(error) {
                            FlightSubmittedServiceCard(service, serviceMetadata.getValue(service.id), entryZone,
                                readOnlyReview = flight.isApprovalLocked || flight.hasCancellationSubmission || !flight.canSaveServices ||
                                    (recorded != null && !recorded.canEdit && !recorded.canSetEnd && !recorded.serviceDeletable()),
                                onUpdate = pendingServices.firstOrNull { it.serviceRecordId == service.id && (it.status != "pending" || it.operation == "delete") }?.let { row ->
                                    { openReview(FlightOperationReviewTarget("service", row.serviceRecordId, row.changeId)) }
                                } ?: if (!saving && !flight.isApprovalLocked && flight.canSaveServices && !flight.hasCancellationSubmission &&
                                    (recorded == null || recorded.canEdit || recorded.canSetEnd || recorded.serviceDeletable())) ({ openWorkUpdate(service = service) }) else null,
                                staff = catalogs.stationStaff, currentStaffId = flight.currentStaffMemberId,
                                attachmentContent = { FlightReadOnlyAttachmentRow(it, submittedMedia) })
                        }
                    } }
                }
                FlightServiceSection(workDrafts.services.filterNot { it.id in serviceMetadata }, catalogs, referenceYear, zone,
                    enabled = servicesEnabled && flight.canAddServices != false,
                    canEdit = { id -> serviceReviewed.firstOrNull { it.id == id }?.canEdit ?: true },
                    canSetEnd = { id -> serviceReviewed.firstOrNull { it.id == id }?.canSetEnd ?: true },
                    canChangeService = { id -> serviceReviewed.firstOrNull { it.id == id }?.serviceSelectionEditable() != false &&
                        flight.services.firstOrNull { it.id == id }?.serviceSelectionEditable() != false },
                    canDelete = { id -> serviceReviewed.firstOrNull { it.id == id }?.serviceDeletable() != false &&
                        flight.services.firstOrNull { it.id == id }?.serviceDeletable() != false },
                    errors = serviceErrors, defaultEmployee = employee, scheduledServices = flight.plannedServices,
                    timeBounds = workTimeBounds,
                    showHeading = false, showAdd = showAddService,
                    countOffset = submittedServices.size,
                    onChange = { change -> updateWorkDrafts(workDrafts.copy(services = editLocalWorkDrafts(workDrafts.services, serviceMetadata.keys, { it.id }, change))) })
            }
            val showAddTask = !flight.isApprovalLocked && flight.canAddTasks != false
            val taskCount = workDrafts.tasks.size + deletedTaskCards.size
            if (showAddTask || taskCount > 0) {
                if (taskErrors.values.any { "rowVersion" in it }) FlightFormValidation(stringResource(R.string.task_validation_version)) { }
                FlightFormSectionTitle(stringResource(R.string.work_tasks_count, taskCount))
                if (submittedTasks.isNotEmpty()) Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
                    submittedTasks.forEachIndexed { index, task -> androidx.compose.runtime.key(task.id) {
                        val recorded = flight.tasks.firstOrNull { it.id == task.id } ?: pendingTasks.firstOrNull { it.taskRecordId == task.id }?.reviewedRecord()
                        val error = taskErrors[task.id]?.values?.firstOrNull()?.let { stringResource(it) }
                        FlightFormValidation(error) {
                            FlightSubmittedTaskCard(task, index + 1, taskMetadata.getValue(task.id), entryZone,
                                readOnlyReview = flight.isApprovalLocked || flight.hasCancellationSubmission || !flight.canSaveTasks ||
                                    (recorded != null && !recorded.canEdit && !recorded.canSetEnd && !recorded.canDelete),
                                onUpdate = pendingTasks.firstOrNull { it.taskRecordId == task.id && (it.status != "pending" || it.operation == "delete") }?.let { row ->
                                    { openReview(FlightOperationReviewTarget("task", row.taskRecordId, row.changeId)) }
                                } ?: if (!saving && !flight.isApprovalLocked && flight.canSaveTasks && !flight.hasCancellationSubmission &&
                                    (recorded == null || recorded.canEdit || recorded.canSetEnd || recorded.canDelete)) ({ openWorkUpdate(task = task) }) else null,
                                staff = catalogs.stationStaff, currentStaffId = flight.currentStaffMemberId,
                                attachmentContent = { FlightReadOnlyAttachmentRow(it, submittedMedia) })
                        }
                    } }
                }
                FlightTaskSection(workDrafts.tasks.filterNot { it.id in taskMetadata }, catalogs, referenceYear, zone,
                    enabled = tasksEnabled && flight.canAddTasks != false,
                    canEdit = { id -> taskReviewed.firstOrNull { it.id == id }?.canEdit ?: true },
                    canSetEnd = { id -> taskReviewed.firstOrNull { it.id == id }?.canSetEnd ?: true },
                    canChangeType = { id -> taskReviewed.firstOrNull { it.id == id }?.canChangeType != false &&
                        flight.tasks.firstOrNull { it.id == id }?.canChangeType != false },
                    canDelete = { id -> taskReviewed.firstOrNull { it.id == id }?.canDelete != false &&
                        flight.tasks.firstOrNull { it.id == id }?.canDelete != false },
                    errors = taskErrors, defaultEmployee = defaultServiceEmployee(flight, catalogs),
                    timeBounds = workTimeBounds,
                    showHeading = false, showAdd = showAddTask,
                    countOffset = submittedTasks.size,
                    onChange = { change -> updateWorkDrafts(workDrafts.copy(tasks = editLocalWorkDrafts(workDrafts.tasks, taskMetadata.keys, { it.id }, change))) })
            }
        }
        if (resourcesLoaded) {
            FlightResourceSections(resourceDrafts, catalogs, entryZone, resourcesEnabled,
                if (validationAttempted && (resourcesChanged || resourcesReloaded))
                    resourceDrafts.validationErrors(flight, catalogs, entryZone) else emptyMap(),
                pendingResources, resourcesReloaded, flight, resourceBase, loadCustomerLogo,
                online = online, reloadAllowed = workArrivalReady && flight.canEditWorkOrderResources && !saving,
                loading = resourceReloading,
                onReload = {
                    resourceReloading = true
                    formScope.launch {
                        try {
                            val latest = onReviewArrival()
                            check(!latest.fromCache && latest.canEditWorkOrderResources) {
                                "Connect and reload the latest work order before reviewing this Save."
                            }
                            resourceVersion = latest.rowVersion
                            val current = latest.resourceDrafts(null, catalogs, entryZone)
                            resourceReviewedJson = Json.encodeToString(latest.resourceCollections())
                            resourceBaseJson = Json.encodeToString(current.inputs(entryZone))
                            resourceDraftJson = Json.encodeToString(current)
                            resourceEdits = emptyMap()
                            resourcesReloaded = true
                            saveError = null
                            withFrameNanos { }
                            validationState.revealTarget("resources")
                        } catch (cancelled: CancellationException) { throw cancelled }
                        catch (failure: Exception) { saveError = failure.userMessage(); validationRequest++ }
                        finally { resourceReloading = false }
                    }
                }, onChange = ::updateResourceDrafts)
        }
        Column(Modifier.flightFormNavigationTarget("departure", highlight = true), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            FlightSequenceTitle(stringResource(R.string.operations_departure), when {
                !flight.isFlight || departureNeedsReview -> null
                savedDeparture != null && matchesPendingDeparture && queuedDeparture != null -> FlightSequenceStatus.Syncing
                savedDeparture != null -> FlightSequenceStatus.Recorded
                departureDraft -> FlightSequenceStatus.Draft
                else -> null
            })
            if (departureNeedsReview && pendingDepartureInput != null) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    val employee = flight.assignedEmployees.firstOrNull { it.staffMemberId.equals(pendingDeparture.staffMemberId, true) }
                        ?: AssignedEmployee(pendingDeparture.staffMemberId, "", "")
                    val saved = departure?.withPendingCorrection(pendingDeparture) ?: FlightDepartureSubmission(
                        id = pendingDeparture.changeId, submittedByEmployee = employee, atd = pendingDepartureInput.atd,
                        handledByEmployee = employee, remarks = pendingDepartureInput.remarks, isAccepted = false,
                        createdAtUtc = pendingDeparture.savedAtUtc, hasSignature = pendingDeparture.signatureFile != null)
                    FlightSavedDetailsCard { FlightDepartureSummary(saved, entryZone, savedSignaturePreview) }
                    departure?.let { original ->
                        FlightSubmissionNote(flightAttributionName(original.createdByDisplayName ?: original.submittedByEmployee.fullName, original.createdByUserId, original.submittedByEmployee.staffMemberId, flight.currentStaffMemberId),
                            original.createdAtUtc, entryZone, updatedByDisplayName = original.updatedByDisplayName?.let { flightAttributionName(it, original.updatedByUserId) },
                            updatedAtUtc = original.updatedAtUtc)
                    }
                    if (departure == null) FlightSubmissionNote("", pendingDeparture.savedAtUtc, entryZone, savedLocally = true)
                    FlightReviewRow(stringResource(R.string.review_departure_row), { reviewTargets.firstOrNull { it.kind == "departure" }?.let(::openReview) })
                }
            } else if (savedDeparture != null) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    FlightSubmissionNote(flightAttributionName(savedDeparture.createdByDisplayName ?: savedDeparture.submittedByEmployee.fullName, savedDeparture.createdByUserId, savedDeparture.submittedByEmployee.staffMemberId, flight.currentStaffMemberId), savedDeparture.createdAtUtc, entryZone,
                        updatedByDisplayName = savedDeparture.updatedByDisplayName?.let { flightAttributionName(it, savedDeparture.updatedByUserId) }, updatedAtUtc = savedDeparture.updatedAtUtc,
                        savedLocally = savedDeparture.id.isBlank(),
                        savedSummary = { FlightDepartureSummary(savedDeparture, entryZone, savedSignaturePreview) },
                        updateLabel = stringResource(if (pendingDeparture?.status?.let { it != "pending" } == true) R.string.flight_review_action else R.string.flight_submission_update_departure_details),
                        needsReview = pendingDeparture?.status?.let { it != "pending" } == true,
                        onUpdate = if (!saving && ((if (departureUpdateId.isBlank()) flight.departureEditable() else flight.canUpdateDepartureSubmission(departureUpdateId)) || pendingDeparture?.status?.let { it != "pending" } == true)) ({
                            val failed = reviewTargets.firstOrNull { it.kind == "departure" }
                            if (failed != null) openReview(failed) else {
                            updateReviewMode = false
                            updateSnapshot = Json.encodeToString(flight)
                            updateSection = "departure:$departureUpdateId"
                            }
                        }) else null)
                }
            } else {
                if (pendingDeparture != null && pendingDeparture.status != "pending") {
                    ArrivalFormMessage(stringResource(if (departureNeedsReview) R.string.departure_sync_review else R.string.departure_review_before_save), error = true)
                    pendingDeparture.error?.let { ArrivalFormMessage(it, error = true) }
                }
                if (departureNeedsReview) {
                    TextButton(enabled = !saving, onClick = { reviewTargets.firstOrNull { it.kind == "departure" }?.let(::openReview) }) {
                        Text(stringResource(R.string.flight_review_action), color = MaterialTheme.colorScheme.error)
                    }
                }
                ActualWorkNotice(departureEdits, resourceEdits)
                FlightActualFormCard(
                    id = "actual-departure", label = stringResource(R.string.operations_actual_departure), time = atd,
                    icon = Icons.Filled.FlightTakeoff,
                    description = stringResource(R.string.operations_choose_atd), enabled = departureEnabled,
                    removable = departure == null && pendingDeparture == null,
                    showFields = departureChanged,
                    errorMessage = if (validationAttempted && departureChanged || departureWorkError != null) when {
                        departureTime.isBlank() -> stringResource(R.string.departure_atd_required)
                        departureBeforeArrival -> departureChronologyMessage
                        departureBeforeFirstReturn -> departureReturnMessage
                        else -> departureWorkError
                    } else null,
                    onOpen = { openPicker("atd") }, onRemove = ::removeDeparture,
                ) {
                    FlightSignatureField(signature, hasSavedSignature = hasSavedSignature, savedPreview = savedSignaturePreview,
                        loading = signaturePreviewLoading, enabled = departureEnabled, onOpen = { openPicker("signature") })
                    FlightFormDivider()
                    FlightFormRemarks(departureRemarks, { departureRemarks = it }, stringResource(R.string.operations_departure_remarks), enabled = departureEnabled,
                        inGroup = true)
                }
                if (departureDraft && flight.departureEditable()) FlightSequenceSave(saveLabel, saveEnabled, saveForm)
            }
        }
        if (flight.isFlight && departure == null && queuedDeparture == null && rtrOccurrences.isEmpty()) {
            if (showReturnHint && !departureNeedsReview) {
                Column(Modifier.flightFormNavigationTarget("returns-to-ramp")) {
                    FlightSequenceLocks(listOf(afterDeparture))
                }
            }
            return@FlightRecordingFormScaffold
        }
        if (canAddRtr || rtrOccurrences.isNotEmpty() || newRtrDraft != null) Column(
            Modifier.flightFormNavigationTarget("returns-to-ramp", highlight = true), verticalArrangement = Arrangement.spacedBy(9.dp)) {
            val lastSequence = maxOf(flight.lastReturnToRampSequence, rtrOccurrences.maxOfOrNull { it.sequence } ?: 0)
            FlightFormSectionTitle(stringResource(R.string.rtr_form_section, newRtrDraft?.sequence ?: lastSequence))
            rtrOccurrences.sortedBy { it.sequence }.forEach { occurrence ->
                androidx.compose.runtime.key(occurrence.id) {
                    val row = pendingReturnsToRamp.firstOrNull { it.occurrenceId == occurrence.id }
                    val rtrNeedsReview = row?.status?.let { it != "pending" } == true
                    Column(Modifier.flightFormNavigationTarget("returns-to-ramp:${occurrence.id}", highlight = true),
                        verticalArrangement = Arrangement.spacedBy(8.dp)) returnCard@{
                        if (openReturn != null && occurrence.id == openReturn.draft.id && openReturn.eligible && !rtrNeedsReview) {
                            CompositionLocalProvider(LocalFlightMediaSession provides mediaSession) {
                                FlightRtrFields(openReturn.draft, openReturn.reviewed, catalogs, !saving, validationAttempted,
                                    baseline = openReturn.baseline, onChange = openReturn.onChange,
                                    occurrences = pendingRtrOccurrences, pendingDeparture = queuedDeparture,
                                    onSave = saveForm, saveEnabled = saveEnabled, recorded = occurrence,
                                    loadCustomerLogo = loadCustomerLogo)
                            }
                            FlightRtrSubmissionNote(occurrence, entryZone, row)
                            return@returnCard
                        }
                        FlightSequenceTitle(stringResource(R.string.work_form_return_title, occurrence.sequence),
                            if (occurrence.isOpen) FlightSequenceStatus.Open else FlightSequenceStatus.Closed, returnTitle = true)
                        FlightSavedDetailsCard { FlightRtrSummary(occurrence, flight) }
                        val canUpdate = !saving && !rtrNeedsReview && flight.canEditReturnToRamp(occurrence, queuedDeparture)
                        val published = remember(row?.reviewedOccurrenceJson) {
                            row?.reviewedOccurrenceJson?.let { runCatching {
                                Json.decodeFromString<com.nags.operations.data.FlightReturnToRampRecord>(it)
                            }.getOrNull() }
                        }
                        val review = reviewTargets.firstOrNull { it.kind == "returns-to-ramp" && it.recordId == occurrence.id }
                        CompositionLocalProvider(LocalFlightMediaSession provides mediaSession) {
                            FlightRtrWorkSummary(occurrence, flight, catalogs,
                                loadAttachment = { kind, id, file, version ->
                                    loadReturnToRampAttachment(occurrence.id, kind, id, file, version)
                                }, baseline = published, onUpdate = when {
                                    canUpdate -> { target -> openRtrUpdate(occurrence, row, target) }
                                    !saving && rtrNeedsReview && review != null && row.attemptInputJson == null -> { _ -> openReview(review) }
                                    else -> null
                                })
                        }
                        FlightRtrSubmissionNote(occurrence, entryZone, row,
                            onUpdate = if (canUpdate) ({ openRtrUpdate(occurrence, row) }) else null)
                        if (rtrNeedsReview && row.attemptInputJson != null) {
                            FlightReviewStrip(stringResource(R.string.review_unconfirmed), stringResource(R.string.review_rtr_locked), ReviewTone.Danger)
                        } else if (rtrNeedsReview && review != null) {
                            FlightReviewRow(stringResource(R.string.review_rtr_row, occurrence.sequence), { openReview(review) })
                        }
                    }
                }
            }
            if (newRtrDraft != null && canAddRtr) CompositionLocalProvider(LocalFlightMediaSession provides mediaSession) {
                FlightRtrFields(newRtrDraft, flight, catalogs, !saving, validationAttempted,
                    loadCustomerLogo = loadCustomerLogo,
                    onChange = { rtrDraftJson = Json.encodeToString(it) }, onRemove = { rtrDraftJson = null }, openArrivalImmediately = true,
                    occurrences = pendingRtrOccurrences, pendingDeparture = queuedDeparture,
                    onSave = saveForm, saveEnabled = saveEnabled)
            } else if (canAddRtr && editedReturn == null) {
                FlightFormFieldGroup {
                    val label = if (lastSequence == 0) stringResource(R.string.rtr_form_title)
                        else stringResource(R.string.work_form_return_title, lastSequence + 1)
                    FlightWorkAddRow(label, enabled = !saving, onClick = {
                        rtrDraftJson = Json.encodeToString(FlightRtrDraft(sequence = lastSequence + 1,
                            arrival = flight.nextReturnArrival(pendingRtrOccurrences, queuedDeparture, entryZone)))
                    })
                }
            } else if (showReturnHint && openReturn?.eligible != true) {
                val previous = rtrOccurrences.firstOrNull { it.isOpen }
                val reason = when {
                    returnsNeedReview -> stringResource(R.string.sequence_review_return)
                    previous != null -> stringResource(R.string.sequence_close_previous, previous.sequence)
                    else -> null
                }
                if (reason != null) FlightSequenceLocks(listOf(stringResource(R.string.work_form_return_title, lastSequence + 1) to reason))
            }
        }
    }
    if (rtrUpdateJson != null && rtrUpdateFlightJson != null) {
        val occurrence = remember(rtrUpdateJson) { Json.decodeFromString<com.nags.operations.data.FlightReturnToRampRecord>(checkNotNull(rtrUpdateJson)) }
        val snapshot = remember(rtrUpdateFlightJson) { Json.decodeFromString<FlightDetail>(checkNotNull(rtrUpdateFlightJson)) }
        val rtrPending = remember(rtrUpdatePendingJson) { rtrUpdatePendingJson?.let { Json.decodeFromString<FlightReturnToRampPendingEntity>(it) } }
        androidx.compose.runtime.key(occurrence.id, rtrPending?.changeId) {
            FlightRtrUpdateForm(snapshot, occurrence, catalogs, loadCustomerLogo,
                pending = rtrPending, connected = online,
                loadInput = { loadReturnToRampInput(occurrence.id, rtrPending?.changeId) },
                loadSignature = { recorded -> loadReturnToRampSignature(recorded, occurrence.id) },
                loadAttachment = { kind, record, attachment, version -> loadReturnToRampAttachment(occurrence.id, kind, record, attachment, version) },
                onSave = onSaveReturnToRamp, onReload = onReviewArrival,
                onSaveReviewed = { latest, id, change, input, preview ->
                    onSaveReviewedReturnToRamp(latest, id, change, input, preview)
                    reviewedSave = emptyMap<String, String>() to resources.getString(R.string.review_saved_return, occurrence.sequence)
                }, onDiscardReviewed = onDiscardReviewedReturnToRamp,
                onClose = { rtrUpdateJson = null; rtrUpdateFlightJson = null; rtrUpdatePendingJson = null; rtrUpdateWorkTarget = null },
                initialWorkTarget = rtrUpdateWorkTarget,
                currentFlight = flight, pendingReturns = pendingReturnsToRamp.filter { it.status == "pending" },
                pendingDeparture = queuedDeparture)
        }
    }
    if (picker == "ata" || picker == "atd") {
        val isArrival = picker == "ata"
        val previous = if (isArrival) ata else atd
        val seed = remember(flight.id, isArrival, previous, entryZone) {
            flight.actualPickerSeed(isArrival, previous)
        }
        val initial = LocalDateTime.parse(seed?.let { operationLocalTime(it, entryZone) } ?: previous)
        FlightFormDateTimeSheet(initial, referenceYear, entryZone, onValueChange = {
            if (isArrival) {
                if (seed != null) originalAta = seed
                ata = it.toString()
            } else {
                if (seed != null) originalAtd = seed
                atd = it.toString()
            }
            if (flight.isFlight && workArrivalReady) {
                val time = arrivalInputTime(it.toString(), if (isArrival) originalAta else originalAtd, entryZone)
                val previousEdits = if (isArrival) arrivalEdits else departureEdits
                val source = workDrafts.undoActualEdits(previousEdits)
                val adjusted = source.fitActual(isArrival, time, entryZone)
                val canApply = adjusted.edits.all { edit ->
                    edit.permitted(flight) && if (edit.serviceName != null) servicesEnabled else tasksEnabled
                }
                val applied = if (canApply) adjusted.edits else emptyList()
                workDrafts = if (canApply) adjusted.work else source
                if (isArrival) arrivalEdits = applied else {
                    departureEdits = applied
                    if (resourcesEnabled) {
                        val resources = resourceDrafts.undoDeparture(resourceEdits).fitDeparture(time, entryZone)
                        if (resources.drafts != resourceDrafts) updateResourceDrafts(resources.drafts)
                        resourceEdits = resources.edits
                    }
                }
            }
        }, onDismiss = { picker = null }, station = flight.stationIata,
            onClear = when {
                previous.isBlank() -> null
                isArrival && arrival == null && pending == null -> ({
                    workDrafts = workDrafts.undoActualEdits(arrivalEdits)
                    arrivalEdits = emptyList()
                    ata = ""; originalAta = null
                })
                !isArrival && departure == null && pendingDeparture == null -> ({
                    undoDepartureTimeEdits()
                    atd = ""; originalAtd = null
                })
                else -> null
            },
            title = stringResource(if (isArrival) R.string.operations_actual_arrival else R.string.operations_actual_departure))
    }
    if (picker == "aircraft") {
        val manufacturers = remember(aircraftTypes) { aircraftTypes.associate { it.id to it.manufacturer } }
        val savedAircraftGroup = stringResource(R.string.arrival_saved_aircraft_group)
        FlightWorkPicker(title = stringResource(R.string.arrival_aircraft_type),
            searchLabel = stringResource(R.string.arrival_search_aircraft), emptyLabel = stringResource(R.string.arrival_no_aircraft),
            options = aircraftChoices.map { choice ->
                val manufacturer = manufacturers[choice.id]
                FlightWorkChoice(choice.id, choice.title, choice.subtitle,
                    groupKey = manufacturer ?: "saved-aircraft", groupTitle = manufacturer ?: savedAircraftGroup)
            }, selectedId = aircraftId, onDismiss = { picker = null }, onSelect = { actualAircraftId = it })
    }
    if (picker == "signature") FlightSignatureSheet(signature, hasSavedSignature, savedSignaturePreview,
        signaturePreviewLoading, onRetry = { signaturePreviewRetry++ }, onValueChange = {
        signature = it
        signatureSignedAtUtc = if (it.isBlank()) null else Instant.now().toString()
    }, onDismiss = { picker = null })
    duplicate?.arrivalWarningConfirmation?.let { confirmation ->
        NearbyArrivalDialog(duplicate, onProceed = { saveChanges(false, confirmation) },
            onCancel = { duplicateJson = null; requestClose() }, onDismiss = { duplicateJson = null })
    }
    if (confirmCanceledReport) FlightSubmissionConfirmation(
        stringResource(R.string.submission_canceled_warning_title), stringResource(R.string.submission_canceled_warning),
        stringResource(R.string.submission_save_anyway), onConfirm = { confirmCanceledReport = false; saveChanges(true, canceledReportArrivalConfirmation) },
        onDismiss = { confirmCanceledReport = false })
    if (pendingTaskEndReviewJson != null) FlightSubmissionConfirmation(
        stringResource(R.string.task_review_end_title), stringResource(R.string.task_review_end_message),
        stringResource(R.string.task_review_use_recorded_end), onConfirm = {
            pendingTaskEndReviewJson?.let { applyTaskReview(Json.decodeFromString(it), useRecordedEnds = true) }
        }, onDismiss = { pendingTaskEndReviewJson = null })
    switchToFlight?.let { switch ->
        FlightSubmissionConfirmation(stringResource(R.string.sequence_switch_title), stringResource(R.string.sequence_switch_message),
            stringResource(R.string.sequence_switch_confirm), onConfirm = {
                switchToFlight = null
                mediaSession.clear()
                workDrafts = FlightWorkDrafts(initialServices.services, initialTasks)
                resourceDraftJson = null
                resourceBaseJson = null
                resourceReviewedJson = null
                removeDeparture()
                validationAttempted = false
                saveError = null
                switch()
            }, onDismiss = { switchToFlight = null })
    }
    if (confirmDiscard) FlightFormDiscardDialog(stringResource(R.string.operations_discard_title),
        onDismiss = { confirmDiscard = false; openAfterDiscard = null }, onDiscard = {
            closeForm()
            openAfterDiscard?.let { (id, key) -> onOpenExistingFlight(id, key) }
        })
    val sectionToUpdate = updateSection
    val snapshotToUpdate = updateSnapshot
    if (sectionToUpdate != null && snapshotToUpdate != null) {
        val snapshot = remember(snapshotToUpdate) { Json.decodeFromString<FlightDetail>(snapshotToUpdate) }
        androidx.compose.runtime.key(sectionToUpdate, snapshotToUpdate) {
            FlightSubmissionUpdateForm(snapshot, sectionToUpdate.substringAfter(":"), sectionToUpdate.startsWith("arrival:"),
                aircraftTypes, loadCustomerLogo, pending, pendingDeparture, loadSignature, onReviewArrival,
                onSaveArrival, onSaveDeparture,
                onSaveWork = { reviewed, correction ->
                    if (correction.tasks.isNotEmpty()) onSaveTasks(reviewed, correction.tasks)
                    if (correction.services.isNotEmpty()) onSaveServices(reviewed, correction.services, null)
                    correction.resourceChange?.let {
                        onSaveResources(reviewed.copy(rowVersion = it.rowVersion), it.desired, it.reviewed)
                    }
                },
                onSaveBatch = onSaveActualBatch, onClose = { updateSection = null; updateSnapshot = null },
                connected = online, reviewMode = updateReviewMode, cachedReview = updateReviewCached,
                reviewBatch = reviewBatch, arrivalTimes = arrivalTimes,
                currentApprovalLocked = flight.isApprovalLocked, onSaveReviewed = ::saveReviewedSection, onDiscardReviewed = onDiscardReviewed,
                pendingReturns = pendingReturnsToRamp.filter { it.status == "pending" },
                pendingServices = pendingServices, pendingTasks = pendingTasks, pendingResources = pendingResources,
                resourcesLoaded = resourcesLoaded, catalogs = catalogs, latestFlight = flight)
        }
    }
    workUpdateSnapshot?.let { raw ->
        val snapshot = remember(raw) { Json.decodeFromString<FlightWorkUpdateSnapshot>(raw) }
        androidx.compose.runtime.key(raw) {
            FlightWorkSubmissionUpdateForm(snapshot, flight, catalogs,
                pendingServices.firstOrNull { it.serviceRecordId == snapshot.recordId },
                pendingTasks.firstOrNull { it.taskRecordId == snapshot.recordId },
                pendingInput?.takeIf { !snapshot.reviewMode || pending?.status == "pending" },
                pendingDepartureInput?.takeIf { !snapshot.reviewMode || pendingDeparture?.status == "pending" },
                loadCustomerLogo, if (snapshot.isService) onReviewServices else onReviewTasks,
                onSaveServices, onSaveTasks, { save -> onSaveBatch(null, save) }, loadServiceAttachment, loadPendingServiceAttachment,
                loadTaskAttachment, loadPendingTaskAttachment, onClose = { workUpdateSnapshot = null },
                onSaveReviewed = ::saveReviewedSection, onDiscardReviewed = onDiscardReviewed,
                connected = online, pendingServiceGraph = pendingServices, pendingTaskGraph = pendingTasks, reviewBatch = reviewBatch)
        }
    }
}

internal const val ActualExpansionMillis = 200

/** Removing a new actual clears its temporary fields; recorded submissions keep their correction rules. */
@Composable
private fun FlightActualFormCard(
    id: String,
    label: String,
    icon: ImageVector,
    time: String,
    description: String,
    enabled: Boolean,
    removable: Boolean,
    errorMessage: String?,
    showFields: Boolean = false,
    onOpen: () -> Unit,
    onRemove: () -> Unit,
    content: @Composable () -> Unit,
) {
    FlightFormFieldGroup {
        Column(Modifier.animateContentSize(animationSpec = tween(ActualExpansionMillis))) {
            if (time.isBlank() && !showFields) FlightFormValidation(errorMessage) {
                FlightWorkAddRow(label, enabled = enabled, onClick = onOpen)
            } else {
                if (removable) FlightWorkRemovableEntry(id, stringResource(R.string.work_remove_item, label),
                    onRemove = onRemove, compactDelete = true, enabled = enabled) {
                    FlightFormDateTimeField(time, label, description, enabled = enabled, errorMessage = errorMessage,
                        leadingPadding = 0.dp, onClick = onOpen)
                } else FlightFormDateTimeField(time, label, description, enabled = enabled, errorMessage = errorMessage,
                    leadingPadding = 0.dp,
                    leadingContent = { FlightActualTimeIcon(icon) }, onClick = onOpen)
                FlightFormDivider()
                content()
            }
        }
    }
}

/** Saved details retain their existing summary and physical column order. */
@Composable
internal fun FlightSavedDetailsCard(content: @Composable () -> Unit) {
    FlightFormFieldGroup(content)
}

@Composable
private fun FlightWorkShortcuts(active: Int, done: Int, navigate: (Boolean) -> Unit) {
    val colors = MaterialTheme.colorScheme
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(9.dp)) {
        for (completed in listOf(false, true)) {
            val count = if (completed) done else active
            val tint = when {
                count == 0 -> colors.onSurfaceVariant
                completed -> if (colors.isDark) Color(0xFF5ACD99) else Color(0xFF13724F)
                else -> if (colors.isDark) Color(0xFF80B5FF) else Color(0xFF2864B2)
            }
            Surface(onClick = { navigate(completed) }, enabled = count > 0, color = FlightFormGroupColor,
                shape = RoundedCornerShape(10.dp), modifier = Modifier.weight(1f)) {
                Row(Modifier.heightIn(min = 36.dp).padding(4.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp, Alignment.CenterHorizontally)) {
                    Icon(if (completed) Icons.Outlined.CheckCircleOutline else Icons.Outlined.Schedule, null, Modifier.size(15.dp), tint = tint)
                    val label = stringResource(if (completed) R.string.work_submitted_done else R.string.work_submitted_active)
                    Text("$label · $count",
                        color = tint, fontSize = 12.sp, lineHeight = 16.sp,
                        fontWeight = if (count > 0) FontWeight.Medium else FontWeight.Normal)
                }
            }
        }
    }
}

@Composable
private fun ArrivalFormMessage(message: String, error: Boolean = false) {
    InlineNotice(message, kind = if (error) InlineNoticeKind.Error else InlineNoticeKind.Info)
}

private data class ArrivalChoice(val id: String, val title: String, val subtitle: String)
