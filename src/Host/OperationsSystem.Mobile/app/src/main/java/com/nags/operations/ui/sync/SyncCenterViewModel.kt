package com.nags.operations.ui.sync

import com.nags.operations.data.userMessage

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.nags.operations.data.CatalogSyncStatus
import com.nags.operations.data.FlightSyncStatus
import com.nags.operations.data.PendingFlightResources
import com.nags.operations.data.SharedCatalog
import com.nags.operations.data.db.entities.FlightOperationsBatchEntity
import com.nags.operations.data.network.NetworkMonitor
import com.nags.operations.data.realtime.RealtimeChannelState
import com.nags.operations.data.repo.SharedCatalogsRepository
import com.nags.operations.data.repo.FlightsRepository
import com.nags.operations.data.sync.SyncTarget
import com.nags.operations.ui.util.parseOffsetDateTime
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.CancellationException
import com.nags.operations.data.FlightDetail

/** Owner-scoped saved work, cache readiness and live connection diagnostics. */
class SyncCenterViewModel internal constructor(
    statuses: Flow<List<CatalogSyncStatus>>,
    val isSyncing: StateFlow<Boolean>,
    val isOnline: StateFlow<Boolean>,
    val realtimeState: StateFlow<RealtimeChannelState>,
    val lastRealtimeEventAt: StateFlow<Long?>,
    private val requestRefresh: () -> Unit,
    coroutineScope: CoroutineScope? = null,
    private val clock: () -> Long = System::currentTimeMillis,
    flightStatuses: Flow<FlightSyncStatus> = flowOf(FlightSyncStatus()),
    private val arrivals: com.nags.operations.data.repo.FlightArrivalsRepository? = null,
    private val departures: com.nags.operations.data.repo.FlightDeparturesRepository? = null,
    private val cancellations: com.nags.operations.data.repo.FlightCancellationsRepository? = null,
    private val services: com.nags.operations.data.repo.FlightServicesRepository? = null,
    private val tasks: com.nags.operations.data.repo.FlightTasksRepository? = null,
    private val adHoc: com.nags.operations.data.repo.AdHocFlightsRepository? = null,
    offlineSearchStatuses: Flow<FlightSyncStatus> = flowOf(FlightSyncStatus()),
    private val returnsToRamp: com.nags.operations.data.repo.FlightReturnsToRampRepository? = null,
    flightPreparing: Flow<Boolean> = flowOf(false),
    pendingFlightResources: Flow<List<PendingFlightResources>> = flowOf(emptyList()),
    private val retryFlightResources: suspend (String) -> Unit = {},
    private val discardFlightResources: suspend (String) -> Unit = {},
    private val flightCache: FlightsRepository? = null,
    private val catalogCache: SharedCatalogsRepository? = null,
    operationBatches: Flow<List<FlightOperationsBatchEntity>> = flowOf(emptyList()),
) : ViewModel() {
    constructor(
        catalogs: SharedCatalogsRepository,
        flights: FlightsRepository,
        networkMonitor: NetworkMonitor,
        realtimeState: StateFlow<RealtimeChannelState>,
        lastRealtimeEventAt: StateFlow<Long?>,
        refreshCatalogs: () -> Unit,
        syncing: StateFlow<Boolean>,
        arrivalRepository: com.nags.operations.data.repo.FlightArrivalsRepository,
        departureRepository: com.nags.operations.data.repo.FlightDeparturesRepository,
        cancellationRepository: com.nags.operations.data.repo.FlightCancellationsRepository? = null,
        serviceRepository: com.nags.operations.data.repo.FlightServicesRepository? = null,
        taskRepository: com.nags.operations.data.repo.FlightTasksRepository? = null,
        adHocRepository: com.nags.operations.data.repo.AdHocFlightsRepository? = null,
        offlineSearchStatuses: Flow<FlightSyncStatus> = flowOf(FlightSyncStatus()),
        returnToRampRepository: com.nags.operations.data.repo.FlightReturnsToRampRepository? = null,
        pendingFlightResources: Flow<List<PendingFlightResources>> = flowOf(emptyList()),
        retryFlightResources: suspend (String) -> Unit = {},
        discardFlightResources: suspend (String) -> Unit = {},
        operationBatches: Flow<List<FlightOperationsBatchEntity>> = flowOf(emptyList()),
    ) : this(
        statuses = catalogs.observeStatus(),
        isSyncing = syncing,
        isOnline = networkMonitor.isOnline,
        realtimeState = realtimeState,
        lastRealtimeEventAt = lastRealtimeEventAt,
        requestRefresh = refreshCatalogs,
        flightStatuses = flights.syncStatus,
        arrivals = arrivalRepository,
        departures = departureRepository,
        cancellations = cancellationRepository,
        services = serviceRepository,
        tasks = taskRepository, adHoc = adHocRepository, offlineSearchStatuses = offlineSearchStatuses,
        returnsToRamp = returnToRampRepository,
        flightPreparing = flights.isSyncing,
        pendingFlightResources = pendingFlightResources,
        retryFlightResources = retryFlightResources, discardFlightResources = discardFlightResources,
        flightCache = flights, catalogCache = catalogs,
        operationBatches = operationBatches,
    )

    private val scope = coroutineScope ?: viewModelScope
    val nowTick: StateFlow<Long> = flow {
        while (true) {
            emit(clock())
            delay(1_000L)
        }
    }.stateIn(scope, SharingStarted.WhileSubscribed(5_000L), clock())

    // This reports searchable membership, not fully downloaded media readiness.
    val offlineSearchStatus = offlineSearchStatuses.stateIn(scope, SharingStarted.WhileSubscribed(5_000L), FlightSyncStatus())

    val rows: StateFlow<List<SyncRowState>> = combine(statuses, flightStatuses, nowTick, flightPreparing, ::mobileSyncRows)
        .stateIn(scope, SharingStarted.WhileSubscribed(5_000L), mobileSyncRows(emptyList(), FlightSyncStatus(), clock()))

    val adHocActionError = kotlinx.coroutines.flow.MutableStateFlow<String?>(null)
    fun retryAdHoc(id: String, arrivalWarningConfirmation: String? = null) { scope.launch {
        try { adHoc?.retry(id, arrivalWarningConfirmation); adHocActionError.value = null }
        catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
        catch (failure: Exception) { adHocActionError.value = failure.userMessage() }
    } }
    fun discardAdHoc(id: String) { scope.launch {
        try { adHoc?.discard(id); adHocActionError.value = null }
        catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
        catch (failure: Exception) { adHocActionError.value = failure.userMessage() }
    } }

    val resourceActionError = kotlinx.coroutines.flow.MutableStateFlow<String?>(null)
    fun retryResources(id: String) = resourceAction { retryFlightResources(id) }
    fun discardResources(id: String) = resourceAction { discardFlightResources(id) }
    private fun resourceAction(action: suspend () -> Unit) = scope.launch {
        try { action(); resourceActionError.value = null }
        catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
        catch (failure: Exception) { resourceActionError.value = failure.userMessage() }
    }

    val arrivalActionError = kotlinx.coroutines.flow.MutableStateFlow<String?>(null)
    val serviceActionFailed = kotlinx.coroutines.flow.MutableStateFlow(false)
    fun retryService(flightId: String, recordId: String) = serviceAction { services?.retry(flightId, recordId) }
    fun discardService(flightId: String, recordId: String) = serviceAction { services?.discard(flightId, recordId); requestRefresh() }
    private fun serviceAction(action: suspend () -> Unit) = scope.launch {
        try { serviceActionFailed.value = false; action() }
        catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
        catch (_: Exception) { serviceActionFailed.value = true }
    }
    val taskActionFailed = kotlinx.coroutines.flow.MutableStateFlow(false)
    fun retryTask(flightId: String, recordId: String) = taskAction { tasks?.retry(flightId, recordId) }
    fun discardTask(flightId: String, recordId: String) = taskAction { tasks?.discard(flightId, recordId); requestRefresh() }
    private fun taskAction(action: suspend () -> Unit) = scope.launch {
        try { taskActionFailed.value = false; action() }
        catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
        catch (_: Exception) { taskActionFailed.value = true }
    }
    val returnToRampActionFailed = kotlinx.coroutines.flow.MutableStateFlow(false)
    fun retryReturnToRamp(flightId: String, occurrenceId: String) = returnToRampAction { returnsToRamp?.retry(flightId, occurrenceId) }
    fun discardReturnToRamp(flightId: String, occurrenceId: String) = returnToRampAction {
        returnsToRamp?.discard(flightId, occurrenceId); requestRefresh()
    }
    private fun returnToRampAction(action: suspend () -> Unit) = scope.launch {
        try { returnToRampActionFailed.value = false; action() }
        catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
        catch (_: Exception) { returnToRampActionFailed.value = true }
    }
    val cancellationActionFailed = kotlinx.coroutines.flow.MutableStateFlow(false)
    fun retryCancellation(id: String) = cancellationAction { cancellations?.retry(id) }
    fun discardCancellation(id: String) = cancellationAction { cancellations?.discard(id); requestRefresh() }
    private fun cancellationAction(action: suspend () -> Unit) = scope.launch {
        try { cancellationActionFailed.value = false; action() }
        catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
        catch (_: Exception) { cancellationActionFailed.value = true }
    }
    val departureActionFailed = kotlinx.coroutines.flow.MutableStateFlow(false)

    fun retryDeparture(id: String) = departureAction { departures?.retry(id) }
    fun discardDeparture(id: String) = departureAction { departures?.discard(id); requestRefresh() }
    private fun departureAction(action: suspend () -> Unit) = scope.launch {
        try { departureActionFailed.value = false; action() }
        catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
        catch (_: Exception) { departureActionFailed.value = true }
    }

    fun retryArrival(id: String) = arrivalAction { arrivals?.retry(id) }
    fun discardArrival(id: String) = arrivalAction { arrivals?.discard(id); requestRefresh() }
    private fun arrivalAction(action: suspend () -> Unit) = scope.launch {
        try { arrivalActionError.value = null; action() }
        catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
        catch (_: Exception) { arrivalActionError.value = "Could not update the saved arrival. Please try again." }
    }

    // Project all eight queues independently of the current flight list or its filters.
    internal val savedWork: StateFlow<List<SavedWork>?> = combine(listOf(
        (adHoc?.pending ?: flowOf(emptyList())).map { rows -> rows.map { it.savedWork() } },
        pendingFlightResources.map { rows -> rows.map { it.savedWork() } },
        (arrivals?.changes ?: flowOf(emptyList())).map { rows -> rows.map { it.savedWork() } },
        (services?.changes ?: flowOf(emptyList())).map { rows -> rows.map { it.savedWork() } },
        (tasks?.changes ?: flowOf(emptyList())).map { rows -> rows.map { it.savedWork() } },
        (departures?.changes ?: flowOf(emptyList())).map { rows -> rows.map { it.savedWork() } },
        (returnsToRamp?.changes ?: flowOf(emptyList())).map { rows -> rows.map { it.savedWork() } },
        (cancellations?.changes ?: flowOf(emptyList())).map { rows -> rows.map { it.savedWork() } },
    )) { groups -> groups.flatMap { it } }
        .combine(operationBatches.map { rows -> rows.associate { it.flightId to it.savedBatch() } }) { rows, batches ->
            rows.map { row -> row.withBatch(batches[row.flightId]) }
        }.flowOn(Dispatchers.Default)
        .stateIn(scope, SharingStarted.WhileSubscribed(5_000L), null)

    internal val serviceNames = (catalogCache?.servicesFlow() ?: flowOf(emptyList()))
        .map { rows -> rows.associate { it.id.lowercase() to it.name } }.flowOn(Dispatchers.Default)
        .stateIn(scope, SharingStarted.WhileSubscribed(5_000L), emptyMap())
    internal val chapterNames = (catalogCache?.ataChaptersFlow() ?: flowOf(emptyList()))
        .map { rows -> rows.associate { it.id.lowercase() to "${it.code} · ${it.title}" } }.flowOn(Dispatchers.Default)
        .stateIn(scope, SharingStarted.WhileSubscribed(5_000L), emptyMap())

    internal fun customerLogo(id: String): Flow<ByteArray?> = flightCache?.customerLogo(id) ?: flowOf(null)
    internal fun cachedDetail(id: String): Flow<FlightDetail?> = (flightCache?.cacheChanges ?: flowOf())
        .onStart { emit(Unit) }.map {
            try { flightCache?.cachedFlightForDisplay(id) }
            catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) { null } // A missing display snapshot must never hide the queued work.
        }

    internal fun retry(row: SavedWork) {
        if (!row.canRetry(isOnline.value) || row !in savedWork.value.orEmpty()) return
        when (row.section) {
            SavedSection.AdHoc -> retryAdHoc(row.flightId, row.duplicate?.arrivalWarningConfirmation)
            SavedSection.Resources -> retryResources(row.flightId)
            SavedSection.Arrival -> retryArrival(row.flightId)
            SavedSection.Service -> retryService(row.flightId, checkNotNull(row.recordId))
            SavedSection.Task -> retryTask(row.flightId, checkNotNull(row.recordId))
            SavedSection.Departure -> retryDeparture(row.flightId)
            SavedSection.Return -> retryReturnToRamp(row.flightId, checkNotNull(row.recordId))
            SavedSection.Cancellation -> retryCancellation(row.flightId)
        }
    }

    internal fun discard(row: SavedWork) {
        if (!row.canDiscard || row !in savedWork.value.orEmpty()) return
        when (row.section) {
            SavedSection.AdHoc -> discardAdHoc(row.flightId)
            SavedSection.Resources -> discardResources(row.flightId)
            SavedSection.Arrival -> discardArrival(row.flightId)
            SavedSection.Service -> discardService(row.flightId, checkNotNull(row.recordId))
            SavedSection.Task -> discardTask(row.flightId, checkNotNull(row.recordId))
            SavedSection.Departure -> discardDeparture(row.flightId)
            SavedSection.Return -> discardReturnToRamp(row.flightId, checkNotNull(row.recordId))
            SavedSection.Cancellation -> discardCancellation(row.flightId)
        }
    }

    fun refreshNow() {
        if (isOnline.value && !isSyncing.value) requestRefresh()
    }
}

data class SyncRowState(
    val target: SyncTarget,
    val rowCount: Int,
    val lastSyncedAt: Long?,
    val lastDurationMs: Long?,
    val lastError: String?,
    val ageMs: Long?,
    val permissionDenied: Boolean,
    val isPreparing: Boolean = false,
)

/** Offline readiness requires both search membership and flight details. Previews download separately. */
internal fun offlineDataPrepared(rows: List<SyncRowState>, offlineSearch: FlightSyncStatus): Boolean =
    offlineSearch.lastSuccessUtc != null && offlineSearch.error == null && !offlineSearch.permissionDenied &&
        rows.isNotEmpty() && rows.all { it.lastSyncedAt != null && it.lastError == null && !it.permissionDenied && !it.isPreparing }

/** Preserve the reference catalog order after the basic Flights card. */
private val catalogDisplayOrder = listOf(
    SharedCatalog.AtaChapters,
    SharedCatalog.Services,
    SharedCatalog.Tools,
    SharedCatalog.Materials,
    SharedCatalog.GeneralSupports,
    SharedCatalog.Customers,
    SharedCatalog.AircraftTypes,
    SharedCatalog.StationStaff,
)

internal fun catalogSyncRows(statuses: List<CatalogSyncStatus>, now: Long): List<SyncRowState> {
    val byCatalog = statuses.associateBy { it.kind }
    return catalogDisplayOrder.map { kind ->
        val status = byCatalog[kind]
        val lastSyncedAt = status?.lastSuccessUtc?.let { value ->
            runCatching { parseOffsetDateTime(value).toInstant().toEpochMilli() }.getOrNull()
        }
        SyncRowState(
            target = SyncTarget.Catalog(kind),
            rowCount = status?.itemCount ?: 0,
            lastSyncedAt = lastSyncedAt,
            lastDurationMs = status?.lastDurationMs,
            lastError = status?.error,
            ageMs = lastSyncedAt?.let { (now - it).coerceAtLeast(0L) },
            permissionDenied = status?.permissionDenied ?: false,
        )
    }
}

internal fun mobileSyncRows(statuses: List<CatalogSyncStatus>, flights: FlightSyncStatus, now: Long,
    flightPreparing: Boolean = false): List<SyncRowState> {
    val syncedAt = flights.lastSuccessUtc?.let { value ->
        runCatching { parseOffsetDateTime(value).toInstant().toEpochMilli() }.getOrNull()
    }
    // An active attempt writes an interruption marker before touching offline data.
    val preparing = flightPreparing && !flights.permissionDenied
    val flightRow = SyncRowState(
        target = SyncTarget.Flights,
        rowCount = flights.itemCount,
        lastSyncedAt = syncedAt,
        lastDurationMs = flights.lastDurationMs,
        lastError = flights.error.takeUnless { preparing },
        ageMs = syncedAt?.let { (now - it).coerceAtLeast(0L) },
        permissionDenied = flights.permissionDenied,
        isPreparing = preparing,
    )
    return listOf(flightRow) + catalogSyncRows(statuses, now)
}
