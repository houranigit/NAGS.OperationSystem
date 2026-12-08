package com.nags.operations.ui.flights

import com.nags.operations.ui.theme.LoadingIndicatorGray

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.Switch
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalLocale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nags.operations.data.*
import com.nags.operations.data.db.entities.FlightReturnToRampPendingEntity
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind
import java.time.LocalDate
import java.time.LocalDateTime
import com.nags.operations.ui.util.operationLocalTime
import java.time.ZoneId
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.flowOf

/** Flight details use the same normal Arrival/work editor and atomic local save as scheduled flights. */
@Composable
internal fun AdHocFlightEditor(viewModel: FlightsViewModel, initialFlight: FlightDetail, onClose: () -> Unit,
    initialNavigationKey: String? = null, progressStatus: FlightProgressStatus? = null,
    pendingReturnsToRamp: List<FlightReturnToRampPendingEntity>? = null) {
    val repository = checkNotNull(viewModel.adHocRepository)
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
    val planning by repository.pending.collectAsStateWithLifecycle(initialValue = emptyList())
    val context by repository.context.collectAsStateWithLifecycle(initialValue = null)
    val zone = remember(initialFlight.stationTimeZoneId) { ZoneId.of(initialFlight.stationTimeZoneId) }
    var customerId by rememberSaveable(initialFlight.id) { mutableStateOf(initialFlight.customerId) }
    val newFlight = initialFlight.rowVersion == LOCAL_ADHOC_VERSION
    val initialSta = operationLocalTime(initialFlight.scheduledArrivalUtc, zone)
    val initialStd = operationLocalTime(initialFlight.scheduledDepartureUtc, zone)
    var isFlight by rememberSaveable(initialFlight.id) { mutableStateOf(initialFlight.isFlight) }
    var flightNumber by rememberSaveable(initialFlight.id) { mutableStateOf(initialFlight.flightNumber.orEmpty()) }
    var sta by rememberSaveable(initialFlight.id) { mutableStateOf(initialSta) }
    var std by rememberSaveable(initialFlight.id) { mutableStateOf(initialStd) }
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
                flightNumber = input.flightNumber.orEmpty()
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
    val pending = planning.firstOrNull { it.flightId == initialFlight.id }
    val customer = customers.firstOrNull { it.id == customerId }
    fun planningTime(local: String, original: String?): String? =
        local.takeIf(String::isNotBlank)?.let { arrivalInputTime(it, original, zone) }
    val input = AdHocFlightInput(customerId, flightNumber, planningTime(sta, initialFlight.scheduledArrivalUtc),
        planningTime(std, initialFlight.scheduledDepartureUtc), isFlight).normalized()
    val baseline = initialFlight.adHocPlanningInput()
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
    val editable = !initialFlight.isApprovalLocked && initialFlight.canEditFlightDetails && !hasOperationalIntent && scopeValid
    val editorFlight = context?.takeIf { initialFlight.rowVersion == LOCAL_ADHOC_VERSION && it.stationId == initialFlight.stationId }
        ?.let { station -> initialFlight.copy(currentStaffMemberId = station.currentStaffMemberId,
            canSaveArrival = station.canSaveArrival, canSaveDeparture = station.canSaveDeparture,
            canSaveServices = station.canSaveServices, canSaveTasks = station.canSaveTasks, allowedServiceIds = station.allowedServiceIds,
            canSaveFlightResources = station.canSaveFlightResources) }
        ?: initialFlight
    val flight = editorFlight.copy(customerId = customerId, customerName = customer?.name ?: initialFlight.customerName,
        customerIataCode = customer?.iataCode ?: initialFlight.customerIataCode, flightNumber = input.flightNumber,
        scheduledArrivalUtc = input.scheduledArrivalUtc?.takeIf(String::isNotBlank),
        scheduledDepartureUtc = input.scheduledDepartureUtc?.takeIf(String::isNotBlank),
        isFlight = isFlight, canSaveFlightResources = editorFlight.canSaveFlightResources && scopeValid,
        canSaveArrival = editorFlight.canSaveArrival && scopeValid, canSaveDeparture = editorFlight.canSaveDeparture && scopeValid,
        canSaveServices = editorFlight.canSaveServices && scopeValid, canSaveTasks = editorFlight.canSaveTasks && scopeValid,
        canEditFlightDetails = editable)
    val stationValidation = stringResource(R.string.adhoc_verify_station)
    val windowValidation = stringResource(R.string.adhoc_window_error)
    FlightOperationsForm(flight, aircraft, viewModel::customerLogo, onClose, catalogs = catalogs.forStation(flight.stationId),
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
        onSaveBatch = { saveSections -> repository.save(editorFlight.copy(customerName = flight.customerName,
            customerIataCode = flight.customerIataCode, canEditFlightDetails = editable), input, saveSections) },
        onSaveReviewed = viewModel::saveReviewed, onDiscardReviewed = { viewModel.discardReviewed(flight.id, it) },
        initialNavigationKey = initialNavigationKey,
        identityHasChanges = initialFlight.rowVersion == LOCAL_ADHOC_VERSION || input != baseline || pending != null,
        identityValidation = { attempted = true; if (!scopeValid) stationValidation
            else input.validationMessage() ?: if (!requestedInWindow) windowValidation else null },
        identityContent = if (!initialFlight.canEditFlightDetails && initialFlight.rowVersion != LOCAL_ADHOC_VERSION) null else { {
            Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(stringResource(R.string.adhoc_flight_details), style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(horizontal = 14.dp))
                FlightFormFieldGroup {
                    if (newFlight && pending == null) {
                        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
                            .toggleable(value = isFlight, enabled = editable, role = Role.Switch, onValueChange = { value ->
                                isFlight = value
                                if (!staEdited) sta = if (value) initialSta else ""
                                if (!stdEdited) std = if (value) initialStd else ""
                            }).padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text(stringResource(R.string.flight_is_flight), Modifier.weight(1f),
                                style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Bold)
                            Switch(checked = isFlight, onCheckedChange = null, enabled = editable)
                        }
                        FlightFormDivider()
                    }
                    FlightFormChoiceRow(stringResource(R.string.adhoc_customer), (customer?.name ?: initialFlight.customerName).ifBlank { stringResource(R.string.flight_form_required_field) }, stringResource(R.string.adhoc_choose_customer),
                        isPlaceholder = customerId.isBlank(), enabled = editable,
                        errorMessage = if (attempted && !validArrivalId(customerId)) stringResource(R.string.adhoc_customer_required) else null,
                        onClick = { picker = "customer" })
                    FlightFormDivider()
                    FlightFormTextRow(stringResource(R.string.home_search_flight_number), flightNumber, { flightNumber = it.uppercase(Locale.ROOT) },
                        if (isFlight) stringResource(R.string.flight_form_required_field) else "",
                        enabled = editable, errorMessage = if (attempted && isFlight && flightNumber.isBlank()) stringResource(R.string.adhoc_flight_number_required)
                            else if (attempted && flightNumber.trim().length > 12) stringResource(R.string.adhoc_flight_number_length) else null)
                    FlightFormDivider()
                    FlightFormDateTimeField(sta, "STA", stringResource(R.string.adhoc_choose_sta), enabled = editable,
                        errorMessage = if (attempted && !validSta) stringResource(R.string.adhoc_sta_invalid)
                            else if (attempted && input.validationMessage() == null && !requestedInWindow) stringResource(R.string.adhoc_window_hint) else null,
                        onClear = if (isFlight) null else { { sta = ""; staEdited = true } },
                        onClick = { picker = "sta" })
                    FlightFormDivider()
                    FlightFormDateTimeField(std, "STD", stringResource(R.string.adhoc_choose_std), enabled = editable,
                        errorMessage = if (attempted && !validStd) stringResource(R.string.adhoc_std_invalid) else null,
                        onClear = if (isFlight) null else { { std = ""; stdEdited = true } },
                        onClick = { picker = "std" })
                }
            }
        } },
        identityNote = {
            AdHocFlightCreationNote(initialFlight, zone)
            pending?.let { InlineNotice(it.error ?: stringResource(R.string.adhoc_pending_details),
                kind = if (it.status == "pending") InlineNoticeKind.Info else InlineNoticeKind.Warning) }
            if (!scopeValid) InlineNotice(stringResource(R.string.adhoc_retained_scope_notice), kind = InlineNoticeKind.Warning)
        })
    if (picker == "customer") FlightWorkPicker(stringResource(R.string.adhoc_customer), stringResource(R.string.adhoc_search_customers), stringResource(R.string.adhoc_customers_empty),
        customers.map { FlightWorkChoice(it.id, it.name, it.iataCode.orEmpty()) }, customerId,
        onSelect = { customerId = it }, onDismiss = { picker = null })
    if (picker == "sta" || picker == "std") {
        val arrival = picker == "sta"
        val value = if (arrival) sta else std
        val initial = value.takeIf(String::isNotBlank)?.let(LocalDateTime::parse) ?: LocalDateTime.now(zone).withSecond(0).withNano(0)
        FlightFormDateTimeSheet(initial, LocalDate.now(zone).year,
            onValueChange = {
                if (arrival) { sta = it.toString(); staEdited = true }
                else { std = it.toString(); stdEdited = true }
            }, onDismiss = { picker = null })
    }
}

@Composable
private fun AdHocFlightCreationNote(flight: FlightDetail, zone: ZoneId) {
    if (flight.rowVersion == LOCAL_ADHOC_VERSION) return
    val name = flight.createdByDisplayName?.takeIf { it.isNotBlank() }
        ?.let { flightAttributionName(it, flight.createdByUserId) } ?: return
    val locale = LocalLocale.current.platformLocale
    val template = stringResource(R.string.flight_submission_timestamp)
    val timestamp = remember(flight.createdAtUtc, zone, locale, template) {
        runCatching {
            val at = parseFlightInstant(flight.createdAtUtc).atZone(zone)
            String.format(locale, template, at.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale)),
                at.format(DateTimeFormatter.ofPattern("HH:mm", locale)))
        }.getOrNull()
    }
    val prefix = stringResource(R.string.adhoc_created_by)
    val on = stringResource(R.string.flight_submission_note_on)
    Text(buildAnnotatedString {
        append(prefix)
        withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { append(name) }
        if (timestamp != null) {
            append(on)
            withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { append(timestamp) }
        }
        append(".")
    }, Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 4.dp),
        style = MaterialTheme.typography.bodySmall.copy(fontSize = 12.sp, lineHeight = 18.sp),
        color = MaterialTheme.colorScheme.onSurfaceVariant)
}
