package com.nags.operations.ui.flights

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.FlightLand
import androidx.compose.material.icons.outlined.FlightTakeoff
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nags.operations.R
import com.nags.operations.ui.sync.SavedBatch
import com.nags.operations.ui.sync.SavedWorkNotice
import com.nags.operations.ui.sync.notice
import com.nags.operations.ui.sync.savedWork
import com.nags.operations.data.*
import com.nags.operations.data.db.entities.FlightReturnToRampPendingEntity
import com.nags.operations.ui.components.ConnectionNotice
import com.nags.operations.ui.components.CustomerLogo
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind
import com.nags.operations.ui.components.customerDisplayName
import com.nags.operations.ui.theme.LoadingIndicatorGray
import com.nags.operations.ui.theme.isDark
import com.nags.operations.ui.util.operationLocalTime
import java.time.LocalDateTime
import java.time.ZoneId
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf

internal data class PlanningReview(val bar: FlightReviewBar, val readOnly: Boolean, val edited: Boolean, val canSave: Boolean)

/** Flight details use the same normal Arrival/work editor and atomic local save as scheduled flights. */
@Composable
internal fun AdHocFlightEditor(viewModel: FlightsViewModel, initialFlight: FlightDetail, onClose: () -> Unit,
    onOpenExistingFlight: (String, String) -> Unit, initialNavigationKey: String? = null, progressStatus: FlightProgressStatus? = null,
    pendingReturnsToRamp: List<FlightReturnToRampPendingEntity>? = null, reviewBatch: SavedBatch? = null,
    fromSyncHub: Boolean = false, onFlightSaved: () -> Unit = {}) {
    val repository = checkNotNull(viewModel.adHocRepository)
    val current by viewModel.state.collectAsStateWithLifecycle()
    val customers by viewModel.adHocCustomers.collectAsStateWithLifecycle(initialValue = emptyList())
    val aircraft by viewModel.arrivalAircraftTypes.collectAsStateWithLifecycle(initialValue = emptyList())
    val catalogs by viewModel.operationsCatalogs.collectAsStateWithLifecycle(initialValue = FlightOperationsCatalogs())
    val arrivals by (viewModel.arrivals?.changes ?: flowOf(emptyList())).collectAsStateWithLifecycle(initialValue = emptyList())
    val departures by (viewModel.departures?.changes ?: flowOf(emptyList())).collectAsStateWithLifecycle(initialValue = emptyList())
    val services by (viewModel.services?.changes ?: flowOf(emptyList())).collectAsStateWithLifecycle(initialValue = emptyList())
    val pendingResources by viewModel.pendingFlightResources.collectAsStateWithLifecycle(initialValue = null)
    val tasks by (viewModel.tasks?.changes ?: flowOf(emptyList())).collectAsStateWithLifecycle(initialValue = emptyList())
    val observedReturns by (viewModel.returnsToRamp?.changes ?: flowOf(emptyList())).collectAsStateWithLifecycle(initialValue = emptyList())
    val returns = pendingReturnsToRamp ?: observedReturns
    val drafts by (viewModel.services?.drafts ?: flowOf(emptyList())).collectAsStateWithLifecycle(initialValue = emptyList())
    val pendingPlans by repository.pending.collectAsStateWithLifecycle(initialValue = emptyList())
    val context by repository.context.collectAsStateWithLifecycle(initialValue = null)
    val zone = remember(initialFlight.stationTimeZoneId) { ZoneId.of(initialFlight.stationTimeZoneId) }
    var customerId by rememberSaveable(initialFlight.id) { mutableStateOf(initialFlight.customerId) }
    val newFlight = initialFlight.rowVersion == LOCAL_ADHOC_VERSION
    val initialSta = operationLocalTime(initialFlight.scheduledArrivalUtc, zone)
    val initialStd = operationLocalTime(initialFlight.scheduledDepartureUtc, zone)
    var isFlight by rememberSaveable(initialFlight.id) { mutableStateOf(initialFlight.isFlight) }
    var customerCode by rememberSaveable(initialFlight.id) { mutableStateOf(initialFlight.customerCode.orEmpty()) }
    var arrivalNumber by rememberSaveable(initialFlight.id) { mutableStateOf(initialFlight.arrivalFlightNumber.orEmpty()) }
    var departureNumber by rememberSaveable(initialFlight.id) { mutableStateOf(initialFlight.departureFlightNumber.orEmpty()) }
    var aircraftTypeId by rememberSaveable(initialFlight.id) { mutableStateOf(initialFlight.aircraftTypeId) }
    // Keep the suggested times for switching to a flight, but start a new work order unscheduled.
    val unscheduled = newFlight && !initialFlight.isFlight && initialFlight.customerId.isBlank()
    var sta by rememberSaveable(initialFlight.id) { mutableStateOf(if (unscheduled) "" else initialSta) }
    var std by rememberSaveable(initialFlight.id) { mutableStateOf(if (unscheduled) "" else initialStd) }
    var staEdited by rememberSaveable(initialFlight.id) { mutableStateOf(false) }
    var stdEdited by rememberSaveable(initialFlight.id) { mutableStateOf(false) }
    var attempted by rememberSaveable(initialFlight.id) { mutableStateOf(false) }
    var picker by rememberSaveable(initialFlight.id) { mutableStateOf<String?>(null) }
    var initialized by rememberSaveable(initialFlight.id) { mutableStateOf(false) }
    LaunchedEffect(initialFlight.id) {
        if (!initialized) {
            repository.row(initialFlight.id)?.let { row ->
                val input = com.nags.operations.data.api.HttpClientFactory.json.decodeFromString<AdHocFlightInput>(row.inputJson)
                customerId = input.customerId
                customerCode = input.customerCode.orEmpty()
                arrivalNumber = input.arrivalFlightNumber.orEmpty()
                departureNumber = input.departureFlightNumber.orEmpty()
                if (input.aircraftTypeChanged || input.aircraftTypeId != null) aircraftTypeId = input.aircraftTypeId
                isFlight = input.isFlight
                sta = operationLocalTime(input.scheduledArrivalUtc, zone)
                std = operationLocalTime(input.scheduledDepartureUtc, zone)
            }
            initialized = true
        }
        try { repository.refreshContext() }
        catch (cancelled: CancellationException) { throw cancelled }
        catch (_: Exception) { /* Last authorized station context remains available offline. */ }
    }
    if (!initialized) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = LoadingIndicatorGray) }
        return
    }
    val pending = pendingPlans.firstOrNull { it.flightId == initialFlight.id }
    // Keep the submitted identity locked while Room moves from the local save to the server detail.
    var savedInForm by rememberSaveable(initialFlight.id) { mutableStateOf(false) }
    val operationalFlight = isFlight && (pending == null || pending.status == "pending") &&
        (savedInForm || initialFlight.arrivalSubmissions.isNotEmpty() ||
            arrivals.any { it.flightId == initialFlight.id && it.status == "pending" })
    val customer = customers.firstOrNull { it.id == customerId }
    fun planningTime(local: String, original: String?): String? =
        local.takeIf(String::isNotBlank)?.let { arrivalInputTime(it, original, zone) }
    val input = AdHocFlightInput(customerId, customerCode.ifEmpty { null }, arrivalNumber.ifEmpty { null },
        departureNumber.ifEmpty { null }, planningTime(sta, initialFlight.scheduledArrivalUtc),
        planningTime(std, initialFlight.scheduledDepartureUtc), isFlight, aircraftTypeId = aircraftTypeId)
    val aircraftModel = aircraft.firstOrNull { it.id == aircraftTypeId }?.model
        ?: initialFlight.aircraftTypeModel?.takeIf { aircraftTypeId != null && aircraftTypeId == initialFlight.aircraftTypeId }
    val baseline = initialFlight.adHocPlanningInput()
    val pendingDuplicate = remember(pending) { pending?.duplicateFlight }
    val rejectedInput = remember(pending) {
        if (pending != null && pending.status != "pending")
            com.nags.operations.data.api.HttpClientFactory.json.decodeFromString<AdHocFlightInput>(pending.inputJson).planningOnly()
        else null
    }
    val requestedInWindow = isWithinFlightPlanningWindow(input.scheduledArrivalUtc, input.scheduledDepartureUtc,
        java.time.Instant.now(), isFlight)
    val validSta = input.scheduledArrivalUtc?.isNotBlank() ?: !isFlight
    val validStd = (input.scheduledDepartureUtc?.isNotBlank() ?: !isFlight) &&
        (input.scheduledArrivalUtc.isNullOrBlank() || input.scheduledDepartureUtc.isNullOrBlank() ||
            parseFlightInstant(input.scheduledDepartureUtc) >= parseFlightInstant(input.scheduledArrivalUtc))
    val hasOperationalIntent = pendingResources?.any { it.flightId == initialFlight.id } == true || arrivals.any { it.flightId == initialFlight.id } || services.any { it.flightId == initialFlight.id } ||
        tasks.any { it.flightId == initialFlight.id } || departures.any { it.flightId == initialFlight.id }
    val scopeValid = context?.stationId == initialFlight.stationId && initialFlight.isInFlightWindow(java.time.Instant.now()) &&
        (initialFlight.rowVersion != LOCAL_ADHOC_VERSION || context?.canCreate == true)
    val reviewNumbers = pending?.requiresNumberReview == true
    val reviewAircraft = pending?.requiresAircraftReview == true
    val reviewDetails = reviewNumbers || reviewAircraft
    val canEditPlan = !operationalFlight && !initialFlight.isApprovalLocked && initialFlight.canEditFlightDetails && scopeValid
    val editable = canEditPlan && !hasOperationalIntent
    val numbersEditable = editable || canEditPlan && reviewNumbers
    val aircraftEditable = editable || canEditPlan && reviewAircraft
    val editorFlight = context?.takeIf { initialFlight.rowVersion == LOCAL_ADHOC_VERSION && it.stationId == initialFlight.stationId }
        ?.let { station -> initialFlight.copy(currentStaffMemberId = station.currentStaffMemberId,
            canSaveArrival = station.canSaveArrival, canSaveDeparture = station.canSaveDeparture,
            canSaveServices = station.canSaveServices, canSaveTasks = station.canSaveTasks, allowedServiceIds = station.allowedServiceIds,
            canSaveFlightResources = station.canSaveFlightResources) }
        ?: initialFlight
    val saveBase = editorFlight.copy(customerName = customer?.name ?: initialFlight.customerName,
        customerIataCode = if (customer != null) customer.iataCode else initialFlight.customerIataCode.takeIf { customerId == initialFlight.customerId },
        canEditFlightDetails = numbersEditable || aircraftEditable)
    val flight = saveBase.copy(customerId = customerId, customerCode = input.customerCode,
        aircraftTypeId = aircraftTypeId, aircraftTypeModel = aircraftModel,
        arrivalFlightNumber = input.arrivalFlightNumber, departureFlightNumber = input.departureFlightNumber,
        scheduledArrivalUtc = input.scheduledArrivalUtc?.takeIf(String::isNotBlank),
        scheduledDepartureUtc = input.scheduledDepartureUtc?.takeIf(String::isNotBlank),
        isFlight = isFlight, canSaveFlightResources = editorFlight.canSaveFlightResources && scopeValid,
        canSaveArrival = editorFlight.canSaveArrival && scopeValid, canSaveDeparture = editorFlight.canSaveDeparture && scopeValid,
        canSaveServices = editorFlight.canSaveServices && scopeValid, canSaveTasks = editorFlight.canSaveTasks && scopeValid)
    val customerError = if (!validArrivalId(customerId)) stringResource(R.string.adhoc_customer_required) else null
    val aircraftError = if (input.invalidAircraft(saveBase)) stringResource(R.string.adhoc_aircraft_required) else null
    val numberIssue = input.flightNumberError(saveBase.takeUnless { reviewNumbers })
    val numberError = when (numberIssue) {
        AdHocFlightNumberError.InvalidCode -> stringResource(R.string.adhoc_code_format)
        AdHocFlightNumberError.ArrivalRequired -> stringResource(R.string.adhoc_arrival_number_required)
        AdHocFlightNumberError.InvalidArrival -> stringResource(R.string.adhoc_arrival_number_format)
        AdHocFlightNumberError.InvalidDeparture -> stringResource(R.string.adhoc_departure_number_format)
        null -> null
    }
    val stationValidation = stringResource(R.string.adhoc_verify_station)
    val windowValidation = stringResource(R.string.adhoc_window_error)
    val reviewing = pending != null && pending.status != "pending" &&
        (reviewDetails || pending.hasCreationConflict || fromSyncHub || initialNavigationKey == "adhoc")
    val edited = reviewing && input.normalized() != rejectedInput
    val sameArrival = rejectedInput != null && rejectedInput.customerId == input.customerId &&
        rejectedInput.scheduledArrivalUtc == input.normalized().scheduledArrivalUtc
    val uploadUnknown = !reviewNumbers && pending?.attemptInputJson != null && !pending.attemptRejected
    val readOnly = reviewing && (!numbersEditable && !aircraftEditable || uploadUnknown)
    val issue = remember(pending, initialFlight, reviewing, sameArrival, current.isOnline) {
        if (reviewing) pending.savedWork().let { row ->
            row.copy(duplicate = row.duplicate?.takeIf { sameArrival }).notice(initialFlight, current.isOnline)
        } else null
    }
    val near = issue == SavedWorkNotice.Nearby
    val planning = if (!reviewing) null else PlanningReview(
        readOnly = readOnly, edited = edited, canSave = edited || near || reviewDetails,
        bar = FlightReviewBar(
            title = stringResource(if (isFlight) R.string.review_plan_flight else R.string.review_plan_order),
            action = stringResource(when {
                readOnly -> if (fromSyncHub) R.string.review_plan_back else R.string.review_done
                near && !edited && current.isOnline -> R.string.review_plan_check
                else -> R.string.review_plan_save
            }),
            icon = if (readOnly) Icons.AutoMirrored.Filled.ArrowBack else Icons.Filled.Check,
            tone = if (readOnly) ReviewTone.Neutral else ReviewTone.Success,
            hint = when {
                readOnly -> null
                issue == SavedWorkNotice.Duplicate -> stringResource(R.string.review_plan_exact)
                !edited && !near && !reviewDetails -> stringResource(R.string.review_plan_edit)
                else -> null
            }))
    FlightOperationsForm(flight, aircraft, viewModel::customerLogo, onClose, catalogs = catalogs.forStation(flight.stationId),
        online = current.isOnline, reviewBatch = reviewBatch, planningReview = planning,
        pending = arrivals.firstOrNull { it.flightId == flight.id }, pendingDeparture = departures.firstOrNull { it.flightId == flight.id },
        pendingServices = services.filter { it.flightId == flight.id }, pendingTasks = tasks.filter { it.flightId == flight.id },
        serviceFormDraft = drafts.firstOrNull { it.flightId == flight.id }, progressStatus = progressStatus,
        loadSignature = viewModel::departureSignature,
        onSaveArrival = { detail, value -> checkNotNull(viewModel.arrivals).save(detail, value) },
        onReviewArrival = { viewModel.reviewFlightInput(flight.id) }, onSaveDeparture = viewModel::saveDeparture,
        onSaveServices = viewModel::saveServices, onSaveTasks = viewModel::saveTasks,
        pendingResources = pendingResources?.firstOrNull { it.flightId == flight.id },
        resourcesLoaded = pendingResources != null, onSaveResources = viewModel.stageFlightResources,
        pendingReturnsToRamp = returns.filter { it.flightId == flight.id },
        onSaveReturnToRamp = viewModel::saveReturnToRamp,
        onSaveReviewedReturnToRamp = { latest, occurrence, change, value, preview ->
            checkNotNull(viewModel.returnsToRamp).saveReviewed(latest, occurrence, change, value, preview)
        },
        onDiscardReviewedReturnToRamp = { occurrence, change ->
            checkNotNull(viewModel.returnsToRamp).discardReviewed(flight.id, occurrence, change)
        },
        loadReturnToRampInput = { occurrence, change -> viewModel.returnsToRamp?.pendingInput(flight.id, occurrence, change) },
        loadReturnToRampSignature = { recorded, occurrence -> viewModel.returnToRampSignature(recorded, occurrence) },
        loadReturnToRampAttachment = { occurrence, kind, record, attachment, version ->
            viewModel.pendingReturnToRampAttachment(flight.id, occurrence, attachment) ?: if (version.isBlank()) null
            else if (kind == "services") viewModel.serviceAttachment(flight.id, record, attachment, version)
            else viewModel.taskAttachment(flight.id, record, attachment, version)
        },
        onReviewServices = { viewModel.reviewFlightInput(flight.id) }, onReviewTasks = { viewModel.reviewFlightInput(flight.id) },
        loadServiceAttachment = viewModel::serviceAttachment, loadPendingServiceAttachment = viewModel::pendingServiceAttachment,
        loadTaskAttachment = viewModel::taskAttachment, loadPendingTaskAttachment = viewModel::pendingTaskAttachment,
        onSaveBatch = { confirmation, saveSections ->
            repository.save(saveBase, input.copy(arrivalWarningConfirmation = confirmation), reviewNumbers, aircraftModel, saveSections)
        },
        onSaveActualBatch = viewModel::saveOperationBatch,
        onFlightSaved = {
            savedInForm = true
            onFlightSaved()
        },
        onSaveReviewed = viewModel::saveReviewed, onDiscardReviewed = { viewModel.discardReviewed(flight.id, it) },
        initialNavigationKey = initialNavigationKey,
        pendingDuplicate = pendingDuplicate?.takeIf { if (reviewing) sameArrival else input.normalized() == rejectedInput },
        onOpenExistingFlight = onOpenExistingFlight,
        identityHasChanges = !operationalFlight && (newFlight || input != baseline || pending != null),
        identityValidation = { attempted = true; if (!scopeValid) stationValidation
            else customerError ?: numberError ?: aircraftError ?: input.validationMessage(saveBase, reviewNumbers)
                ?: if (!requestedInWindow) windowValidation else null },
        identityContent = if (!reviewing && (operationalFlight || !initialFlight.canEditFlightDetails && !newFlight)) null else { { onSwitchToFlight ->
            Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (!current.isOnline && planning?.canSave == true && !readOnly && issue != SavedWorkNotice.Duplicate) {
                    ConnectionNotice(stringResource(R.string.review_offline_save_hint))
                }
                if (issue != null && (readOnly || issue != SavedWorkNotice.Duplicate && issue != SavedWorkNotice.Nearby)) {
                    val reason = readOnly && !issue.locked
                    FlightReviewIntro(stringResource(if (reason) R.string.review_plan_saved else issue.title),
                        stringResource(if (reason) R.string.review_plan_locked else issue.detail),
                        if (readOnly) Icons.Outlined.Lock else Icons.Outlined.WarningAmber,
                        if (readOnly) ReviewTone.Danger else ReviewTone.Warning)
                }
                if (readOnly) {
                    FlightReviewLocalHeading(pending.savedAtUtc, zone, false, readOnly = true)
                    FlightFormFieldGroup {
                        ActualValueRow(stringResource(R.string.adhoc_customer), flight.customerName)
                        FlightFormDivider()
                        AdHocNumberRow(input, enabled = false)
                        FlightFormDivider()
                        ActualValueRow(stringResource(R.string.adhoc_scheduled_aircraft_type), aircraftModel ?: "—")
                        FlightFormDivider()
                        ActualValueRow(stringResource(R.string.flights_card_sta), flight.scheduledArrivalUtc?.let { actualFormTime(it, zone) } ?: "—")
                        FlightFormDivider()
                        ActualValueRow(stringResource(R.string.flights_card_std), flight.scheduledDepartureUtc?.let { actualFormTime(it, zone) } ?: "—")
                    }
                } else {
                    FlightFormSectionTitle(stringResource(if (isFlight) R.string.adhoc_flight_details else R.string.adhoc_work_order_details), first = true)
                    FlightFormFieldGroup {
                        if (newFlight && pending == null) {
                            fun switchOrder(value: Boolean) {
                                isFlight = value
                                if (!staEdited) sta = if (value) initialSta else ""
                                if (!stdEdited) std = if (value) initialStd else ""
                            }
                            AdHocFlightToggle(isFlight, editable) { value ->
                                if (value) onSwitchToFlight { switchOrder(true) } else switchOrder(false)
                            }
                            FlightFormDivider()
                        }
                        AdHocCustomerRow(customerId, flight.customerName, flight.customerIataCode, viewModel::customerLogo,
                            editable, customerError.takeIf { attempted }, onChoose = { picker = "customer" },
                            onClear = { customerId = ""; customerCode = "" })
                        FlightFormDivider()
                        FlightFormValidation(numberError.takeIf { attempted }, registerError = numbersEditable) {
                            AdHocNumberRow(input, numbersEditable, numberIssue, onCode = { customerCode = it },
                                onArrival = { arrivalNumber = it }, onDeparture = { departureNumber = it })
                        }
                    }
                    FlightFormSectionTitle(stringResource(R.string.adhoc_schedule),
                        trailing = {
                            elapsedLabel(input.scheduledArrivalUtc, input.scheduledDepartureUtc)?.let { duration ->
                                val description = stringResource(R.string.adhoc_ground_duration, duration)
                                Row(Modifier.semantics(mergeDescendants = true) { contentDescription = description },
                                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                                    Icon(Icons.Outlined.Schedule, null, Modifier.size(14.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                                    Text(duration, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.Medium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
                        })
                    FlightFormFieldGroup {
                        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                            val required = input.requiresAircraft(saveBase)
                            Box(Modifier.weight(1f)) {
                                FlightFormChoiceRow(stringResource(R.string.adhoc_aircraft_type),
                                    aircraftModel ?: stringResource(when {
                                        aircraftTypeId != null -> R.string.flights_card_aircraft_unavailable
                                        required -> R.string.flight_form_required_field
                                        else -> R.string.arrival_optional
                                    }),
                                    stringResource(R.string.adhoc_scheduled_aircraft_type), isPlaceholder = aircraftTypeId == null,
                                    enabled = aircraftEditable, errorMessage = aircraftError.takeIf { attempted },
                                    onClick = { picker = "scheduledAircraft" })
                            }
                            if (!required && aircraftEditable && aircraftTypeId != null) {
                                IconButton(onClick = { aircraftTypeId = null }) {
                                    Icon(Icons.Outlined.Close, stringResource(R.string.adhoc_clear_aircraft), Modifier.size(18.dp),
                                        tint = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
                        }
                        FlightFormDivider()
                        FlightFormDateTimeField(sta, stringResource(R.string.flights_card_sta), stringResource(R.string.adhoc_choose_sta),
                            enabled = editable, leadingIcon = Icons.Outlined.FlightLand,
                            errorMessage = if (attempted && !validSta) stringResource(R.string.adhoc_sta_invalid)
                                else if (attempted && input.validationMessage(saveBase) == null && !requestedInWindow) stringResource(R.string.adhoc_window_hint) else null,
                            onClick = { picker = "sta" })
                        FlightFormDivider()
                        FlightFormDateTimeField(std, stringResource(R.string.flights_card_std), stringResource(R.string.adhoc_choose_std),
                            enabled = editable, leadingIcon = Icons.Outlined.FlightTakeoff,
                            errorMessage = if (attempted && !validStd) stringResource(R.string.adhoc_std_invalid) else null,
                            onClick = { picker = "std" })
                    }
                }
            }
        } },
        identityNote = {
            if (!reviewing && pendingDuplicate == null) pending?.let { InlineNotice(it.error ?: stringResource(R.string.adhoc_pending_details),
                kind = if (it.status == "pending") InlineNoticeKind.Info else InlineNoticeKind.Warning) }
            if (!scopeValid) InlineNotice(stringResource(R.string.adhoc_retained_scope_notice), kind = InlineNoticeKind.Warning)
        })
    if (picker == "customer") FlightWorkPicker(stringResource(R.string.adhoc_customer), stringResource(R.string.adhoc_search_customers), stringResource(R.string.adhoc_customers_empty),
        customers.map { FlightWorkChoice(it.id, it.name, it.iataCode.orEmpty()) }, customerId,
        onSelect = { selected ->
            if (selected != customerId) {
                customerId = selected
                customerCode = customers.firstOrNull { it.id == selected }?.iataCode.orEmpty().trim().uppercase(Locale.ROOT)
            }
        }, onDismiss = { picker = null }, loadCustomerLogo = viewModel::customerLogo)
    if (picker == "scheduledAircraft" && aircraftEditable && !readOnly) {
        FlightWorkPicker(stringResource(R.string.adhoc_scheduled_aircraft_type), stringResource(R.string.arrival_search_aircraft),
            stringResource(R.string.arrival_no_aircraft), aircraft.map {
                FlightWorkChoice(it.id, it.model, it.manufacturer, groupKey = it.manufacturer, groupTitle = it.manufacturer)
            }, aircraftTypeId, onSelect = { aircraftTypeId = it }, onDismiss = { picker = null })
    }
    if (picker == "sta" || picker == "std") {
        val arrival = picker == "sta"
        val value = if (arrival) sta else std
        val openedAt = rememberSaveable(initialFlight.id, picker) { LocalDateTime.now(zone).withSecond(0).withNano(0) }
        val initial = value.takeIf(String::isNotBlank)?.let(LocalDateTime::parse) ?: openedAt
        FlightFormDateTimeSheet(initial, openedAt.year, zone,
            onValueChange = {
                if (arrival) { sta = it.toString(); staEdited = true }
                else { std = it.toString(); stdEdited = true }
            }, onDismiss = { picker = null },
            title = stringResource(if (arrival) R.string.adhoc_scheduled_arrival else R.string.adhoc_scheduled_departure),
            station = initialFlight.stationIata,
            onClear = if (isFlight || value.isBlank()) null else { {
                if (arrival) { sta = ""; staEdited = true }
                else { std = ""; stdEdited = true }
            } })
    }
}

@Composable
private fun AdHocNumberRow(input: AdHocFlightInput, enabled: Boolean, issue: AdHocFlightNumberError? = null,
    onCode: (String) -> Unit = {}, onArrival: (String) -> Unit = {}, onDeparture: (String) -> Unit = {}) {
    val arrivalFocus = remember { FocusRequester() }
    val departureFocus = remember { FocusRequester() }
    val scale = LocalDensity.current.fontScale.coerceIn(1f, 1.3f)
    val numberWidth = 52.dp * scale
    Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp),
        horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.adhoc_flight_no), Modifier.weight(1f),
            style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        NumberChip(Modifier.width(48.dp * scale), stringResource(R.string.adhoc_customer_code),
            stringResource(R.string.adhoc_code_hint), input.customerCode, enabled,
            code = true, invalid = issue == AdHocFlightNumberError.InvalidCode,
            nextFocus = arrivalFocus, onChange = onCode)
        NumberChip(Modifier.width(numberWidth).focusRequester(arrivalFocus), stringResource(R.string.adhoc_arrival_number),
            stringResource(R.string.adhoc_arrival_hint), input.arrivalFlightNumber, enabled, required = input.isFlight,
            invalid = issue == AdHocFlightNumberError.ArrivalRequired || issue == AdHocFlightNumberError.InvalidArrival,
            nextFocus = departureFocus, onChange = onArrival)
        NumberChip(Modifier.width(numberWidth).focusRequester(departureFocus), stringResource(R.string.adhoc_departure_number),
            stringResource(R.string.adhoc_departure_hint), input.departureFlightNumber, enabled,
            invalid = issue == AdHocFlightNumberError.InvalidDeparture, onChange = onDeparture)
    }
}

@Composable
private fun NumberChip(modifier: Modifier, label: String, hint: String, value: String?, enabled: Boolean, invalid: Boolean,
    required: Boolean = false, code: Boolean = false, nextFocus: FocusRequester? = null, onChange: (String) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val caption = if (enabled && required) "$label *" else label
    val limit = if (code) CUSTOMER_CODE_MAX_LENGTH else FLIGHT_NUMBER_MAX_LENGTH
    var advance by remember { mutableStateOf(false) }
    // Wait for recomposition so losing focus cannot undo a just-typed or pasted value.
    LaunchedEffect(advance) {
        if (advance && enabled && value?.length == limit) nextFocus?.requestFocus()
        advance = false
    }
    BasicTextField(value.orEmpty(), { next ->
        val valid = if (code) isCustomerCodeInput(next) else isFlightNumberInput(next)
        if (valid) {
            onChange(if (code) next.uppercase(Locale.ROOT) else next)
            advance = nextFocus != null && next.length == limit && value.orEmpty().length < limit
        }
    }, enabled = enabled, singleLine = true, modifier = modifier.heightIn(min = 48.dp)
        .flightFormValidationFocus(enabled && invalid).flightFormEditableFocus().semantics { contentDescription = caption },
        textStyle = MaterialTheme.typography.bodyMedium.copy(fontSize = 13.5.sp, lineHeight = 17.sp,
            fontWeight = FontWeight.Medium, color = colors.onSurface, textAlign = TextAlign.Center, textDirection = TextDirection.Ltr),
        cursorBrush = SolidColor(colors.primary),
        keyboardOptions = KeyboardOptions(capitalization = if (code) KeyboardCapitalization.Characters else KeyboardCapitalization.None,
            keyboardType = if (code) KeyboardType.Ascii else KeyboardType.Number,
            imeAction = if (nextFocus == null) ImeAction.Done else ImeAction.Next),
        keyboardActions = KeyboardActions(onNext = { nextFocus?.requestFocus() },
            onDone = { focus.clearFocus(); keyboard?.hide() }),
        decorationBox = { field ->
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                Box(Modifier.fillMaxWidth().padding(start = if (code) 8.dp else 0.dp)
                    .background(FlightFormPillColor, RoundedCornerShape(8.dp))
                    .heightIn(min = 30.dp).padding(horizontal = 4.dp, vertical = 3.dp), contentAlignment = Alignment.Center) {
                    if (value.isNullOrEmpty()) {
                        Text(if (!enabled) "—" else if (required) "$hint *" else hint,
                            fontSize = 12.sp, lineHeight = 15.sp, maxLines = 1, color = colors.onSurfaceVariant)
                    }
                    field()
                }
            }
        })
}

@Composable
private fun AdHocFlightToggle(checked: Boolean, enabled: Boolean, onChange: (Boolean) -> Unit) {
    val dark = MaterialTheme.colorScheme.isDark
    val track by animateColorAsState(
        if (checked) { if (dark) Color(0xFF30D158) else Color(0xFF32BD5A) }
        else if (dark) Color(0xFF454B55) else Color(0xFFD6DAE0),
        tween(160), label = "Is Flight track")
    val thumb by animateDpAsState(if (checked) 18.dp else 0.dp, tween(160), label = "Is Flight thumb")
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
        .toggleable(checked, enabled = enabled, role = Role.Switch, onValueChange = onChange)
        .padding(horizontal = 14.dp).alpha(if (enabled) 1f else 0.45f),
        verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.flight_is_flight), Modifier.weight(1f),
            style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium)
        Box(Modifier.size(45.dp, 27.dp).background(track, CircleShape).padding(2.dp)) {
            Box(Modifier.offset { IntOffset(thumb.roundToPx(), 0) }.size(23.dp).background(Color.White, CircleShape))
        }
    }
}

@Composable
private fun AdHocCustomerRow(id: String, name: String, code: String?, load: (String) -> Flow<ByteArray?>,
    enabled: Boolean, error: String?, onChoose: () -> Unit, onClear: () -> Unit) {
    val description = stringResource(R.string.adhoc_choose_customer)
    if (id.isBlank()) {
        FlightFormChoiceRow(stringResource(R.string.adhoc_customer), stringResource(R.string.adhoc_select_customer),
            description, isPlaceholder = true, enabled = enabled, errorMessage = error, onClick = onChoose)
        return
    }
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    FlightFormValidation(error, registerError = enabled) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            FlightFormFieldSurface(onClick = { focus.clearFocus(); keyboard?.hide(); onChoose() }, enabled = enabled,
                modifier = Modifier.weight(1f).heightIn(min = 50.dp).flightFormValidationFocus(enabled)
                    .semantics { contentDescription = description }) {
                FlightCustomerLabel(id, name, code, load,
                    Modifier.padding(start = 14.dp, end = if (enabled) 0.dp else 14.dp))
            }
            if (enabled) IconButton(onClick = { focus.clearFocus(); keyboard?.hide(); onClear() }) {
                Icon(Icons.Outlined.Close, stringResource(R.string.adhoc_clear_customer), Modifier.size(18.dp),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

@Composable
internal fun FlightCustomerLabel(id: String, name: String, code: String?, load: (String) -> Flow<ByteArray?>,
    modifier: Modifier = Modifier, selected: Boolean = false) {
    val colors = MaterialTheme.colorScheme
    Row(modifier.padding(vertical = 7.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        CustomerLogo(id, load, Modifier.size(33.dp), customerName = name)
        Text(customerDisplayName(name), Modifier.weight(1f), color = colors.onSurface,
            fontSize = 14.sp, lineHeight = 19.sp, fontWeight = FontWeight.Medium)
        if (!code.isNullOrBlank()) {
            val tag = if (selected) colors.primary.copy(alpha = 0.1f) else FlightFormPillColor
            Text(code, Modifier.background(tag, RoundedCornerShape(6.dp)).padding(horizontal = 7.dp, vertical = 3.dp),
                color = if (selected) colors.primary else colors.onSurfaceVariant,
                fontSize = 11.5.sp, lineHeight = 15.sp, letterSpacing = 0.3.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}
