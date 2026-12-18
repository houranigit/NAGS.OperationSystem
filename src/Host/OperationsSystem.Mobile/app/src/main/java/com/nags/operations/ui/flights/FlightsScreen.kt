package com.nags.operations.ui.flights

import com.nags.operations.ui.theme.LoadingIndicatorGray
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.unit.Velocity
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.runtime.produceState
import com.nags.operations.ui.components.NagsLogo
import com.nags.operations.data.FlightListItem

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PagerState
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.FlightTakeoff
import androidx.compose.material.icons.outlined.Handyman
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.pulltorefresh.PullToRefreshDefaults
import androidx.compose.material3.pulltorefresh.rememberPullToRefreshState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.repeatOnLifecycle
import java.util.UUID
import com.nags.operations.data.hasOwnCancellation
import com.nags.operations.data.hasOwnWork
import com.nags.operations.data.ownCancellation
import com.nags.operations.data.cancellationEditable
import com.nags.operations.data.userMessage
import com.nags.operations.R
import com.nags.operations.data.FlightCategory
import com.nags.operations.data.FlightDiscoverySource
import androidx.compose.ui.platform.LocalLocale
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.notifications.NotificationOpenRequest
import com.nags.operations.ui.components.EmptyState
import com.nags.operations.ui.components.ConnectionNotice
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind
import com.nags.operations.ui.components.FlightListCard
import com.nags.operations.ui.components.rememberPagerTapTransition
import com.nags.operations.ui.invite.InviteEmployeesDialog
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import kotlinx.coroutines.delay
import kotlinx.serialization.json.Json
import kotlin.math.abs
import kotlin.math.roundToInt
import java.time.Instant

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun FlightsScreen(
    viewModel: FlightsViewModel,
    feed: FlightFeed = FlightFeed.Station,
    onCreateAdHoc: () -> Unit = {},
    onHistoryBack: () -> Unit = {},
    onListAtTop: () -> Unit = {},
    onExternalReviewClosed: (() -> Unit)? = null,
    notificationOpenRequest: NotificationOpenRequest? = null,
    onNotificationHandled: (String?) -> Unit = {},
    stationTabs: PagerState? = null,
    bottomContentPadding: Dp = 80.dp,
    discoverySource: FlightDiscoverySource? = null,
    onOpenExistingFlight: (String, String) -> Unit,
    externalPendingFlightId: String? = null,
    externalPendingNavigationKey: String? = null,
    onExternalPendingHandled: () -> Unit = {},
    interactionEnabled: Boolean = true,
    onPublishShare: (suspend (FlightDetail, String, String?, List<String>) -> Unit)? = null,
    onSharePublished: () -> Unit = {},
    customFeed: (@Composable ((String) -> Unit, (String, String) -> Unit, Map<String, SavedChange>) -> Unit)? = null,
) {
    val observedState by viewModel.state.collectAsStateWithLifecycle()
    val pendingReturns by (viewModel.returnsToRamp?.changes ?: kotlinx.coroutines.flow.flowOf(emptyList()))
        .collectAsStateWithLifecycle(initialValue = emptyList())
    val state = observedState.copy(detail = observedState.detail?.withPendingReturns(pendingReturns))
    var pendingNavigationFlightId by rememberSaveable { mutableStateOf<String?>(null) }
    var pendingNavigationKey by rememberSaveable { mutableStateOf<String?>(null) }
    val keyboard = LocalSoftwareKeyboardController.current
    val focusManager = LocalFocusManager.current
    val savedChanges = rememberSavedChanges(viewModel)
    val pagerState = stationTabs ?: rememberPagerState { 1 }
    val tabCount = pagerState.pageCount
    val tabTap = stationTabs?.let { rememberPagerTapTransition(it) }
    // A newly visible pager neighbor can start its cache read during the swipe.
    // Do not restart that read when the page settles and its controls become active.
    LifecycleResumeEffect(viewModel) {
        if (customFeed == null) viewModel.refreshSilently()
        onPauseOrDispose { }
    }
    LaunchedEffect(notificationOpenRequest) {
        val request = notificationOpenRequest ?: return@LaunchedEffect
        if (request.flightId != null) {
            viewModel.openFlight(request.flightId)
        } else {
            viewModel.refreshSilently()
            onNotificationHandled(request.notificationId)
        }
    }
    LaunchedEffect(notificationOpenRequest, state.detail, state.detailError, state.permissionDenied, state.lastUnavailableFlightId) {
        val request = notificationOpenRequest ?: return@LaunchedEffect
        val current = viewModel.state.value
        if (request.flightId != null && (current.permissionDenied || current.lastUnavailableFlightId == request.flightId ||
            (request.flightId == current.selectedFlightId && (current.detail != null || current.detailError != null)))) {
            onNotificationHandled(request.notificationId)
        }
    }

    fun closeFlight() {
        pendingNavigationFlightId = null
        pendingNavigationKey = null
        notificationOpenRequest?.let { request ->
            if (request.flightId == state.selectedFlightId) onNotificationHandled(request.notificationId)
        }
        viewModel.closeFlight()
        onExternalReviewClosed?.invoke()
    }

    fun openPending(flightId: String, targetKey: String) {
        keyboard?.hide()
        focusManager.clearFocus()
        pendingNavigationFlightId = flightId
        pendingNavigationKey = targetKey
        viewModel.openFlight(flightId)
    }
    LaunchedEffect(viewModel, externalPendingFlightId, externalPendingNavigationKey) {
        val flightId = externalPendingFlightId
        val targetKey = externalPendingNavigationKey
        if (flightId != null && targetKey != null) {
            val page = ExistingFlightPage.fromKey(targetKey)
            if (page != null) viewModel.openFlight(flightId)
            else openPending(flightId, targetKey)
            onExternalPendingHandled()
        }
    }
    val cacheNotice = when {
        !state.isOnline && state.isUsingCachedList -> stringResource(R.string.flights_cached_list)
        !state.isOnline -> stringResource(R.string.flights_offline_hint)
        state.isUsingCachedList && !state.isRefreshing -> stringResource(R.string.flights_cached_list_online)
        else -> null
    }
    if (customFeed != null) customFeed(viewModel::openFlight, ::openPending, savedChanges)
    else {
        val preferences = rememberFeedPreferences(viewModel, feed, state)
        val subject = LocalFlightUserId.current
        val index = pagerState.currentPage
        val tab = FlightCategory.entries.getOrNull(index - 1)
        val selected = preferences.selections[index].value
        val operations = preferences.operations
        // Keep each tab's lazy layout alive across edits so matching cards can move in place.
        val listStates = key(state.stationId, state.permissionDenied) { List(tabCount) { rememberLazyListState() } }
        var query by rememberSaveable(subject, state.permissionDenied) { mutableStateOf("") }
        var beforeSearch by rememberSaveable(state.stationId, state.permissionDenied) {
            mutableStateOf(emptyList<Pair<Int, Int>>())
        }
        val activeQuery = if (state.isSearchOpen) query else ""
        var filtersVisible by remember(state.stationId, feed, index) { mutableStateOf(false) }
        var now by remember { mutableStateOf(Instant.now()) }
        val owner = LocalLifecycleOwner.current
        LaunchedEffect(owner) {
            owner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
                while (true) {
                    now = Instant.now()
                    delay(60_000L - now.toEpochMilli() % 60_000L)
                }
            }
        }
        val rows = remember(state.items, savedChanges) {
            state.items.map { savedChanges[it.id]?.project(it) ?: it }
        }
        val reportStatuses = remember(rows, now) { rows.associate { it.id to it.cardReportStatus(now = now) } }
        fun visible(page: Int, filters: FlightFilters, search: String): List<FlightListItem> {
            val category = FlightCategory.entries.getOrNull(page - 1)
            return rows.filter { flight ->
                (category == null || flight.feedCategory == category) &&
                    flight.matchesFeedQuery(search) &&
                    filters.matches(flight, subject, operations, reportStatuses.getValue(flight.id), savedChanges[flight.id])
            }
        }
        val listState = listStates[index]
        val motionScale = rememberCoroutineScope().coroutineContext[MotionDurationScale]
        var resultChange by remember(preferences, listState, interactionEnabled) {
            mutableStateOf<ResultChange?>(null)
        }
        DisposableEffect(preferences, listState, interactionEnabled) {
            onDispose {
                // A tab switch can interrupt the exit before the old tab's position is restored.
                resultChange?.takeIf { it.previous != null }?.let { it.moveToResults(listState) }
            }
        }
        val change = resultChange
        LaunchedEffect(change) {
            if (change == null) return@LaunchedEffect
            // Give the old rows a measured frame with their animation modifiers attached.
            if (change.crossfade) change.opacity.animateTo(0f, tween(100)) else withFrameNanos { }
            change.moveToResults(listState)
            // Start the entrance clock after composing the new rows, even for a large result set.
            withFrameNanos { }
            change.opacity.animateTo(1f, tween(180, delayMillis = if (change.crossfade) 0 else 70,
                easing = LinearOutSlowInEasing))
            resultChange = null
        }
        fun updateResults(text: String = query, filters: FlightFilters = preferences.selections[index].value) {
            val current = FeedCriteria(query.trim(), preferences.selections[index].value)
            query = text
            val term = text.trim()
            val filtersChanged = filters != current.filters
            if (filtersChanged) preferences.apply(index, filters)
            if (current.term.equals(term, ignoreCase = true) && !filtersChanged) return

            // Search is shared across categories. Clearing it restores each tab independently.
            val pending = resultChange
            val previous = pending?.previous ?: current
            if (current.term.isEmpty() && term.isNotEmpty() && previous.term.isEmpty()) {
                beforeSearch = listStates.map { it.firstVisibleItemIndex to it.firstVisibleItemScrollOffset }
            }
            val restore = if (term.isEmpty() && current.term.isNotEmpty()) beforeSearch else emptyList()
            if (current.term != term) listStates.forEachIndexed { page, list ->
                if (page != index) {
                    val (item, offset) = restore.getOrNull(page) ?: (0 to 0)
                    list.requestScrollToItem(item, offset)
                }
            }
            val destination = if (filtersChanged) 0 to 0 else restore.getOrNull(index) ?: (0 to 0)
            if (interactionEnabled && (feed == FlightFeed.Me || feed == FlightFeed.Station) &&
                motionScale?.scaleFactor != 0f) {
                // Edits during the exit share that exit and reveal only the latest query.
                if (pending?.previous == null || pending.position != destination) {
                    resultChange = ResultChange(previous, listState, destination)
                }
            } else {
                resultChange = null
                listState.requestScrollToItem(destination.first, destination.second)
            }
        }
        fun closeSearch(filters: FlightFilters = preferences.selections[index].value) {
            keyboard?.hide()
            focusManager.clearFocus()
            updateResults("", filters)
            viewModel.closeSearch()
        }
        BackHandler(enabled = interactionEnabled && state.isSearchOpen && state.selectedFlightId == null) { closeSearch() }
        LaunchedEffect(state.isSearchOpen) {
            if (!state.isSearchOpen && query.isNotEmpty()) updateResults("")
        }
        val applyFilters: (FlightFilters) -> Unit = { filters ->
            filtersVisible = false
            updateResults(filters = filters)
        }
        if (filtersVisible) FlightFilterSheet(tab, selected, operations,
            count = { visible(index, it, activeQuery).size }, onApply = applyFilters, onClose = { filtersVisible = false })
        val header = rememberFeedHeader(listState, state.isSearchOpen, feed == FlightFeed.Station, interactionEnabled, onListAtTop)
        Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).imePadding().nestedScroll(header)) {
            Column(header.placement(listState.isScrollInProgress)) {
                FeedHeading(feed, state.isSearchOpen, activeQuery, selected, interactionEnabled,
                    preferences.ready, viewModel::openSearch, { closeSearch() }, { updateResults(it) },
                    { filtersVisible = true }, onHistoryBack, onCreateAdHoc)
                Column(Modifier.nestedScroll(FilterRowScroll)) {
                    if (tabTap != null) {
                        FlightsPageTabs(pagerState, tabTap.select, enabled = interactionEnabled)
                        if (!state.isSearchOpen) HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                    }
                    AnimatedVisibility(visible = !state.isSearchOpen && feed != FlightFeed.NonFlights) {
                        key(index) { QuickStatuses(tab, selected, applyFilters) }
                    }
                }
            }
            if (cacheNotice != null) key(state.stationId) {
                ConnectionNotice(cacheNotice, Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                    offline = !state.isOnline)
            }
            HorizontalPager(state = pagerState, userScrollEnabled = tabCount > 1, overscrollEffect = null,
                modifier = Modifier.weight(1f).fillMaxWidth().clipToBounds().then(tabTap?.modifier ?: Modifier)) { page ->
                val transition = change.takeIf { page == index }
                val filters = transition?.previous?.filters ?: preferences.selections[page].value
                val search = transition?.previous?.term ?: activeQuery.trim()
                val items = remember(rows, page, filters, search, reportStatuses, subject, operations, savedChanges) {
                    visible(page, filters, search)
                }
                val category = FlightCategory.entries.getOrNull(page - 1)
                    ?: if (feed == FlightFeed.NonFlights) FlightCategory.NonFlights else FlightCategory.MyFlights
                FlightListPage(state.copy(items = items, category = category, search = search),
                    viewModel, listStates[page], bottomContentPadding, interactionEnabled && page == pagerState.settledPage,
                    onPendingClick = ::openPending, feed = feed, cardNow = now, savedChanges = savedChanges,
                    resultChange = transition,
                    filtering = filters.active || search.isNotBlank(),
                    scheduledTab = feed == FlightFeed.Station && page == 1,
                    onClearFilters = { closeSearch(FlightFilters()) })
            }
        }
    }
    if (state.selectedFlightId != null) key(state.selectedFlightId) {
        var sheetNow by remember { mutableStateOf(Instant.now()) }
        val sheetLifecycleOwner = LocalLifecycleOwner.current
        LaunchedEffect(sheetLifecycleOwner) {
            sheetLifecycleOwner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
                while (true) {
                    sheetNow = Instant.now()
                    delay(60_000L - sheetNow.toEpochMilli() % 60_000L)
                }
            }
        }
        // These subscriptions outlive the editor so a completed disk save updates the sheet immediately.
        val pendingResources by viewModel.pendingFlightResources.collectAsStateWithLifecycle(initialValue = null)
        val arrivalRows by (viewModel.arrivals?.changes ?: kotlinx.coroutines.flow.flowOf(emptyList()))
            .collectAsStateWithLifecycle(initialValue = null)
        val departureRows by (viewModel.departures?.changes ?: kotlinx.coroutines.flow.flowOf(emptyList()))
            .collectAsStateWithLifecycle(initialValue = null)
        val pendingCancellations by (viewModel.cancellations?.changes ?: kotlinx.coroutines.flow.flowOf(emptyList()))
            .collectAsStateWithLifecycle(initialValue = null)
        val serviceRows by (viewModel.services?.changes ?: kotlinx.coroutines.flow.flowOf(emptyList()))
            .collectAsStateWithLifecycle(initialValue = null)
        val taskRows by (viewModel.tasks?.changes ?: kotlinx.coroutines.flow.flowOf(emptyList()))
            .collectAsStateWithLifecycle(initialValue = null)
        val pendingArrivals = arrivalRows.orEmpty()
        val pendingDepartures = departureRows.orEmpty()
        val pendingServices = serviceRows.orEmpty()
        val pendingTasks = taskRows.orEmpty()
        val serviceFormDrafts by (viewModel.services?.drafts ?: kotlinx.coroutines.flow.flowOf(emptyList()))
            .collectAsStateWithLifecycle(initialValue = emptyList())
        val pendingCancellation = pendingCancellations?.firstOrNull { it.flightId == state.selectedFlightId }
        val aircraftTypes by viewModel.arrivalAircraftTypes.collectAsStateWithLifecycle(initialValue = emptyList())
        val sheetCatalogs by viewModel.operationsCatalogs.collectAsStateWithLifecycle(initialValue = FlightOperationsCatalogs())
        val actualsStaff by viewModel.actualsStaff.collectAsStateWithLifecycle(initialValue = emptyList())
        val currentUserName by viewModel.currentUserDisplayName.collectAsStateWithLifecycle(initialValue = null)
        val actuals = state.detail?.actualDetails(
            pendingArrival = pendingArrivals.firstOrNull { it.flightId == state.selectedFlightId },
            pendingDeparture = pendingDepartures.firstOrNull { it.flightId == state.selectedFlightId },
            aircraftTypes = aircraftTypes, stationStaff = actualsStaff, currentUserName = currentUserName,
            youLabel = stringResource(R.string.flight_actuals_you))
        val progressStatus = state.detail?.progressStatus(
            pendingArrival = pendingArrivals.firstOrNull { it.flightId == state.selectedFlightId },
            pendingDeparture = pendingDepartures.firstOrNull { it.flightId == state.selectedFlightId },
            pendingCancellation = pendingCancellation) ?: FlightProgressStatus.Draft
        val ownsWork = state.detail?.hasOwnWork() == true || pendingArrivals.any { it.flightId == state.selectedFlightId } ||
            pendingDepartures.any { it.flightId == state.selectedFlightId } ||
            pendingServices.any { it.flightId == state.selectedFlightId } || pendingTasks.any { it.flightId == state.selectedFlightId } ||
            pendingResources?.any { it.flightId == state.selectedFlightId } == true || state.detail?.hasWorkOrderResources == true ||
            state.detail?.services?.isNotEmpty() == true || state.detail?.tasks?.isNotEmpty() == true
        val ownsCancellation = state.detail?.hasOwnCancellation() == true || pendingCancellation != null
        var shareOpen by rememberSaveable { mutableStateOf(false) }
        val sharingFlight = state.detail
        var confirmRevert by rememberSaveable { mutableStateOf(false) }
        var revertError by rememberSaveable { mutableStateOf<String?>(null) }
        var reverting by remember { mutableStateOf(false) }
        val cancellationScope = rememberCoroutineScope()
        if (confirmRevert) FlightSubmissionConfirmation(stringResource(R.string.cancellation_revert),
            stringResource(R.string.cancellation_revert_message), stringResource(R.string.cancellation_revert), onConfirm = {
                confirmRevert = false
                state.detail?.let { detail ->
                    reverting = true; revertError = null
                    cancellationScope.launch {
                        try {
                            val reviewed = if (pendingCancellation != null && pendingCancellation.status != "pending") viewModel.reviewArrival(detail.id) else detail
                            viewModel.revertCancellation(reviewed)
                        } catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
                        catch (error: Exception) { revertError = error.userMessage() }
                        finally { reverting = false }
                    }
                }
            }, onDismiss = { confirmRevert = false })
        if (revertError != null) androidx.compose.material3.AlertDialog(onDismissRequest = { revertError = null },
            title = { Text(stringResource(R.string.cancellation_revert_failed)) }, text = { Text(revertError.orEmpty()) },
            confirmButton = { TextButton(onClick = { revertError = null }) { Text(stringResource(R.string.flights_cancel)) } })
        var recordingForm by rememberSaveable { mutableStateOf<String?>(null) }
        // A reopened form starts from durable data; only rotation restores the same editor session.
        var recordingFormSessionId by rememberSaveable { mutableStateOf(UUID.randomUUID().toString()) }
        // The open form owns a stable snapshot, including across activity recreation.
        // Background detail updates must not replace the form's original snapshot.
        var recordingFlightSnapshot by rememberSaveable { mutableStateOf<String?>(null) }
        var recordingInitialNavigationKey by rememberSaveable { mutableStateOf<String?>(null) }
        val recordingFlight = remember(recordingFlightSnapshot) {
            recordingFlightSnapshot?.let { Json.decodeFromString<FlightDetail>(it) }
        }
        val recordingFormState = rememberSaveableStateHolder()
        fun openRecordingForm(kind: String, initialNavigationKey: String? = null) {
            recordingInitialNavigationKey = initialNavigationKey
            recordingFlightSnapshot = state.detail?.let { Json.encodeToString(it) }
            recordingFormSessionId = UUID.randomUUID().toString()
            recordingForm = kind
        }
        // The editor remembers its initial inputs. An unloaded queue is not a missing arrival.
        val reviewLoaded = if (pendingNavigationKey == "cancellation") pendingCancellations != null
            else arrivalRows != null && departureRows != null && serviceRows != null && taskRows != null
        LaunchedEffect(state.detail, pendingNavigationFlightId, pendingNavigationKey, reviewLoaded) {
            if (reviewLoaded && state.detail?.id == pendingNavigationFlightId && pendingNavigationKey != null) {
                val target = pendingNavigationKey
                openRecordingForm(if (target == "cancellation") "cancellation" else "operations", target)
                pendingNavigationFlightId = null
                pendingNavigationKey = null
            }
        }
        val sheetListItem = state.items.firstOrNull { it.id == state.selectedFlightId }
        val sheetWork = remember(state.detail, pendingServices, pendingTasks, sheetCatalogs) {
            state.detail?.let { detail ->
                flightSheetWorkItems(detail, pendingServices, pendingTasks, sheetCatalogs.forStation(detail.stationId))
            }.orEmpty()
        }
        val sheetReportStatus = state.detail?.formCardSummary(sheetListItem, emptyList())?.cardReportStatus(
            localArrival = pendingArrivals.any { it.flightId == state.selectedFlightId },
            localDeparture = pendingDepartures.any { it.flightId == state.selectedFlightId },
            localCancellation = pendingCancellation?.keepsCancellationOnCard() == true,
            now = sheetNow,
        ) ?: FlightCardReportStatus.Scheduled
        val change = savedChanges[state.selectedFlightId]
        val savedResources = pendingResources?.firstOrNull { it.flightId == state.selectedFlightId }
        val projected = state.detail?.withSavedResources(savedResources?.change?.desired, sheetCatalogs)
        FlightDetailsSheet(state = state.copy(detail = projected),
            pendingResources = savedResources,
            syncTarget = change?.target, syncStatus = change?.status, syncError = change?.error,
            onSyncClick = { openRecordingForm(if (it == "cancellation") "cancellation" else "operations", it) },
            stationStaff = projected?.let { sheetCatalogs.forStation(it.stationId).stationStaff }.orEmpty(),
            actuals = actuals, reportStatus = sheetReportStatus, listItem = sheetListItem, workItems = sheetWork,
            pendingCancellation = pendingCancellation,
            showCancellation = !ownsWork && !ownsCancellation && state.detail?.cancellationEditable() == true,
            showOperations = !ownsCancellation || state.detail?.isApprovalLocked == true,
            showShare = onPublishShare != null && state.detail?.canShowShareAction(ownsCancellation) == true,
            onShare = { shareOpen = true },
            showRevertCancellation = !reverting && state.detail?.let { !it.isApprovalLocked && it.canSaveCancellation } == true &&
                (state.detail.ownCancellation() != null || pendingCancellation?.operation == "save") &&
                (pendingCancellation?.operation != "revert" || pendingCancellation.status != "pending"),
            showReviewCancellation = pendingCancellation?.operation == "save" && pendingCancellation.status != "pending",
            onRevertCancellation = {
                if (pendingCancellation?.operation == "revert" && pendingCancellation.status != "pending")
                    openRecordingForm("cancellation") else confirmRevert = true
            }, onClose = ::closeFlight,
            onRetry = { viewModel.openFlight(state.selectedFlightId) },
            onInvite = viewModel::openInvitations,
            onDeleteFlight = viewModel::deleteFlight,
            onOperations = { openRecordingForm("operations") },
            onCanceled = { openRecordingForm("cancellation") },
            loadCustomerLogo = viewModel::customerLogo)
        if (shareOpen && sharingFlight != null && onPublishShare != null) FlightShareBottomSheet(
            flight = sharingFlight, stationStaff = sheetCatalogs.forStation(sharingFlight.stationId).stationStaff,
            online = state.isOnline,
            onDismiss = { shareOpen = false }, onPublish = { requestFlight, id, message, recipients ->
                onPublishShare(requestFlight, id, message, recipients)
                onSharePublished()
            })
        // An ordinary silent detail refresh must not replace an open form or discard its edits.
        val flight = recordingFlight ?: state.detail
        val activeForm = recordingForm
        if (activeForm != null && flight != null) {
            val activeFormKey = "$activeForm:$recordingFormSessionId"
            recordingFormState.SaveableStateProvider(activeFormKey) {
                val closeForm = {
                    recordingForm = null
                    recordingFlightSnapshot = null
                    recordingInitialNavigationKey = null
                    recordingFormState.removeState(activeFormKey)
                    if (onExternalReviewClosed != null) closeFlight()
                }
                if (activeForm == "operations") {
                    val catalogs by viewModel.operationsCatalogs.collectAsStateWithLifecycle(initialValue = FlightOperationsCatalogs())
                    val batch by remember(viewModel, flight.id) { viewModel.reviewBatch(flight.id) }.collectAsStateWithLifecycle(initialValue = null)
                    if ((state.detail ?: flight).isAdHocFlight && viewModel.adHocRepository != null) {
                        AdHocFlightEditor(viewModel, state.detail ?: flight, closeForm,
                            onOpenExistingFlight = { id, key -> closeFlight(); onOpenExistingFlight(id, key) },
                            initialNavigationKey = recordingInitialNavigationKey, progressStatus = progressStatus, reviewBatch = batch,
                            pendingReturnsToRamp = pendingReturns.filter { it.flightId == flight.id })
                    } else FlightOperationsForm(state.detail ?: flight, aircraftTypes, viewModel::customerLogo, onClose = closeForm, catalogs = catalogs.forStation(flight.stationId),
                        listItem = state.items.firstOrNull { it.id == flight.id },
                        initialNavigationKey = recordingInitialNavigationKey,
                        online = state.isOnline, reviewBatch = batch,
                        pending = pendingArrivals.firstOrNull { it.flightId == flight.id },
                        pendingDeparture = pendingDepartures.firstOrNull { it.flightId == flight.id },
                        pendingServices = pendingServices.filter { it.flightId == flight.id },
                        serviceFormDraft = serviceFormDrafts.firstOrNull { it.flightId == flight.id },
                        onSaveServices = viewModel::saveServices,
                        pendingTasks = pendingTasks.filter { it.flightId == flight.id },
                        onSaveTasks = viewModel::saveTasks,
                        pendingResources = pendingResources?.firstOrNull { it.flightId == flight.id },
                        resourcesLoaded = pendingResources != null, onSaveResources = viewModel.stageFlightResources,
                        pendingReturnsToRamp = pendingReturns.filter { it.flightId == flight.id },
                        onSaveReturnToRamp = viewModel::saveReturnToRamp,
                        onSaveReviewedReturnToRamp = { latest, occurrence, change, input, preview ->
                            checkNotNull(viewModel.returnsToRamp).saveReviewed(latest, occurrence, change, input, preview)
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

                        onReviewTasks = { viewModel.reviewFlightInput(flight.id) },
                        loadTaskAttachment = viewModel::taskAttachment,
                        loadPendingTaskAttachment = viewModel::pendingTaskAttachment,
                        onSaveBatch = { _, save -> viewModel.saveOperationBatch(save) },
                        onReviewServices = { viewModel.reviewFlightInput(flight.id) },
                        loadServiceAttachment = viewModel::serviceAttachment,
                        loadPendingServiceAttachment = viewModel::pendingServiceAttachment,
                        progressStatus = progressStatus,
                        loadSignature = viewModel::departureSignature,
                        onSaveArrival = { detail, input -> checkNotNull(viewModel.arrivals).save(detail, input) },
                        onReviewArrival = { viewModel.reviewFlightInput(flight.id) },
                        onSaveDeparture = viewModel::saveDeparture,
                        onSaveReviewed = viewModel::saveReviewed,
                        onDiscardReviewed = { target -> viewModel.discardReviewed(flight.id, target) })
                } else {
                    FlightCancellationForm(state.detail ?: flight, viewModel::customerLogo, onClose = closeForm, progressStatus = progressStatus,
                        pending = pendingCancellation, onSave = viewModel::saveCancellation,
                        online = state.isOnline, onRevert = viewModel::revertCancellation,
                        onReview = { viewModel.reviewArrival(flight.id) },
                        reportStatus = sheetReportStatus,
                        listItem = state.items.firstOrNull { it.id == flight.id })
                }
            }
        }
    }
    if (state.isInvitationOpen) InviteEmployeesDialog(state, viewModel)

}

private data class FeedCriteria(val term: String, val filters: FlightFilters)

private class ResultChange(criteria: FeedCriteria, listState: LazyListState, val position: Pair<Int, Int>) {
    var previous by mutableStateOf<FeedCriteria?>(criteria)
        private set
    val crossfade = listState.canScrollBackward || position.first != 0 || position.second != 0
    val visibleKeys = listState.layoutInfo.visibleItemsInfo.mapTo(mutableSetOf()) { it.key }
    val opacity = Animatable(if (crossfade) 1f else 0f)

    fun moveToResults(listState: LazyListState) {
        listState.requestScrollToItem(position.first, position.second)
        previous = null
    }
}

private fun LazyItemScope.resultMotion(change: ResultChange?, key: String): Modifier {
    if (change == null) return Modifier
    // Rows that used to be far below the viewport should fade in where they land.
    // An explicit scroll reset also discards the lazy layout's previous positions.
    if (change.crossfade || (change.previous == null && key !in change.visibleKeys)) {
        return Modifier.graphicsLayer { alpha = change.opacity.value }
    }
    return Modifier.animateItem(
        fadeOutSpec = tween(110),
        fadeInSpec = null,
        placementSpec = tween(250, easing = FastOutSlowInEasing),
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun FlightListPage(
    state: FlightsUiState,
    viewModel: FlightsViewModel,
    listState: LazyListState,
    bottomContentPadding: Dp,
    active: Boolean,
    onPendingClick: (flightId: String, navigationKey: String) -> Unit,
    feed: FlightFeed,
    cardNow: Instant,
    savedChanges: Map<String, SavedChange>,
    resultChange: ResultChange?,
    filtering: Boolean,
    scheduledTab: Boolean,
    onClearFilters: () -> Unit,
) {
    val aircraft by viewModel.arrivalAircraftTypes.collectAsStateWithLifecycle(initialValue = emptyList())
    // Only the settled feed can prefetch; tab selection does not reset its scroll position.
    val currentState by rememberUpdatedState(state)
    val keyboard = LocalSoftwareKeyboardController.current
    val focusManager = LocalFocusManager.current
    LaunchedEffect(viewModel, listState, active) {
        if (!active) return@LaunchedEffect
        snapshotFlow {
            nextFlightPageToLoad(currentState, currentState.category.ordinal, currentState.items.size,
                listState.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: -1)
        }.distinctUntilChanged().collect { page ->
            if (page != null) viewModel.loadMore()
        }
    }
    val onRefresh: () -> Unit = { if (active) viewModel.refresh() }
    val onLoadMore: () -> Unit = { if (active) viewModel.loadMore() }
    val feedRows = remember(state.items, feed) {
        flightDiscoveryRows(state.items, state.items.size > 1, history = feed == FlightFeed.History)
    }
    val refreshState = rememberPullToRefreshState()
    PullToRefreshBox(isRefreshing = state.showRefreshIndicator, state = refreshState,
        indicator = {
            PullToRefreshDefaults.Indicator(
                modifier = Modifier.align(Alignment.TopCenter),
                isRefreshing = state.showRefreshIndicator, state = refreshState,
                containerColor = MaterialTheme.colorScheme.surface,
                color = LoadingIndicatorGray,
            )
        }, onRefresh = onRefresh,
        modifier = if (active) Modifier.fillMaxSize() else Modifier.fillMaxSize().clearAndSetSemantics { }) {
        when {
            !state.hasLoadedList && state.items.isEmpty() && (state.isLoading || state.isRefreshing ||
                (state.hasMore && state.error == null && state.loadMoreError == null)) ->
                FlightListSkeleton(Modifier.fillMaxSize())
            state.error != null && state.items.isEmpty() -> Box(Modifier.fillMaxSize().verticalScroll(rememberScrollState()), contentAlignment = Alignment.Center) {
                InlineNotice(message = if (state.permissionDenied) stringResource(R.string.flights_view_forbidden) else state.error,
                    modifier = Modifier.padding(16.dp), kind = InlineNoticeKind.Error, onRetry = onRefresh)
            }
            state.items.isEmpty() && state.loadMoreError != null -> Box(Modifier.fillMaxSize().verticalScroll(rememberScrollState()), contentAlignment = Alignment.Center) {
                InlineNotice(message = state.loadMoreError, modifier = Modifier.padding(16.dp),
                    kind = InlineNoticeKind.Error, onRetry = onLoadMore)
            }
            else -> LazyColumn(
                state = listState,
                contentPadding = PaddingValues(top = if (state.items.size == 1) 10.dp else 0.dp, bottom = bottomContentPadding),
                modifier = Modifier.fillMaxSize(),
            ) {
                val emptyKey = if (filtering) "no-matches" else "empty-flights"
                if (state.items.isEmpty()) item(key = emptyKey, contentType = "empty") {
                    EmptyState(modifier = resultMotion(resultChange, emptyKey), icon = when {
                        filtering -> Icons.Outlined.Search
                        feed == FlightFeed.History -> Icons.Outlined.History
                        state.category == FlightCategory.NonFlights -> Icons.Outlined.Handyman
                        else -> Icons.Outlined.FlightTakeoff
                    },
                        title = stringResource(if (filtering) R.string.feed_no_results
                            else if (scheduledTab) R.string.feed_no_scheduled
                            else if (feed == FlightFeed.History) R.string.flight_history_empty
                            else when (state.category) {
                                FlightCategory.PerLanding -> R.string.flights_per_landing_empty
                                FlightCategory.AdHoc -> R.string.flights_adhoc_empty
                                FlightCategory.NonFlights -> R.string.flights_non_flights_empty
                                FlightCategory.MyFlights -> R.string.flights_empty
                            }),
                        message = when {
                            filtering -> ""
                            feed == FlightFeed.History -> stringResource(R.string.flight_history_empty_hint)
                            feed == FlightFeed.Me -> stringResource(R.string.feed_me_empty_hint)
                            else -> ""
                        },
                        actionLabel = if (filtering) stringResource(R.string.feed_clear_search_and_filters) else null,
                        onAction = onClearFilters)
                }
                state.error?.let { error ->
                    item(key = "list-error") {
                        InlineNotice(error, kind = InlineNoticeKind.Error, onRetry = onRefresh, modifier = Modifier.padding(12.dp))
                    }
                }
                feedRows.forEach { row ->
                    if (row is FlightDiscoveryFeedRow.Heading) {
                        stickyHeader(key = row.key, contentType = "date") {
                            val today = cardNow.atZone(ZoneId.of(row.stationTimeZoneId)).toLocalDate()
                            val label = when (row.date) {
                                null -> stringResource(R.string.feed_no_date)
                                today -> stringResource(R.string.feed_today)
                                today.minusDays(1) -> stringResource(R.string.feed_yesterday)
                                else -> row.date.format(DateTimeFormatter.ofPattern("d MMM yyyy", LocalLocale.current.platformLocale))
                            }
                            Text(label, resultMotion(resultChange, row.key).fillMaxWidth().background(MaterialTheme.colorScheme.background)
                                .padding(start = 15.dp, end = 15.dp, top = 3.dp, bottom = 9.dp),
                                fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurface,
                                fontSize = 13.sp, lineHeight = 18.sp)
                        }
                    } else item(key = row.key, contentType = "flight") {
                        val flight = (row as FlightDiscoveryFeedRow.Flight).flight
                        val change = savedChanges[flight.id]
                        val pendingLabel = when (change?.status) {
                            "review" -> stringResource(R.string.flight_card_needs_review)
                            "revert" -> stringResource(R.string.flight_card_revert_pending)
                            "pending" -> stringResource(R.string.flight_card_pending_sync)
                            else -> null
                        }
                        val navigateToPending: (() -> Unit)? = change?.let { saved -> {
                            if (active) onPendingClick(flight.id, saved.target)
                        } }
                        val detail by produceState<FlightDetail?>(null, viewModel, flight, state.listAsOfUtc, state.selectedFlightId == flight.id) {
                            value = viewModel.cachedCardDetail(flight.id)?.takeIf { it.stationId == state.stationId }
                        }
                        val arrival = remember(detail, change?.arrival, aircraft) {
                            detail?.formArrivalSummary(change?.arrival, aircraft)
                        }
                        val cardDetail = remember(detail, change) { change?.cardDetail(detail) ?: detail }
                        FlightListCard(flight = flight, now = cardNow, detail = cardDetail,
                            modifier = resultMotion(resultChange, row.key).padding(horizontal = 12.dp).padding(bottom = 9.dp),
                            arrivalAtUtc = arrival?.ata, arrivalAircraft = arrival?.aircraftTypeModel.takeIf { change?.arrival != null },
                            pendingSyncLabel = pendingLabel, hasSyncError = change?.status == "review",
                            onReviewClick = navigateToPending, onPendingClick = navigateToPending,
                            onClick = {
                                if (active) {
                                    keyboard?.hide()
                                    focusManager.clearFocus()
                                    viewModel.openFlight(flight.id)
                                }
                            }, loadCustomerLogo = viewModel::customerLogo)
                    }
                }
                if (state.isLoadingMore && state.items.isNotEmpty()) {
                    item(key = "loading-flights") { FlightCardSkeleton() }
                }
                state.loadMoreError?.let { error ->
                    item(key = "paging-error") {
                        InlineNotice(error, kind = InlineNoticeKind.Error, onRetry = onLoadMore)
                    }
                }
            }
        }
    }
}

@Composable
private fun FeedHeading(
    feed: FlightFeed, searching: Boolean, query: String, filters: FlightFilters,
    interactionEnabled: Boolean, canFilter: Boolean,
    openSearch: () -> Unit, closeSearch: () -> Unit, onQuery: (String) -> Unit,
    openFilters: () -> Unit, onBack: () -> Unit, onCreate: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val title = stringResource(when (feed) {
        FlightFeed.Me -> R.string.feed_my_flights
        FlightFeed.Station -> R.string.flights_title
        FlightFeed.NonFlights -> R.string.feed_non_flights
        FlightFeed.History -> R.string.home_nav_my_work
    })
    @Composable
    fun Title() {
        Row(Modifier.fillMaxWidth().height(48.dp).padding(start = if (feed == FlightFeed.History) 2.dp else 15.dp),
            verticalAlignment = Alignment.CenterVertically) {
            if (feed == FlightFeed.History) {
                IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.account_back), tint = colors.primary) }
            } else {
                NagsLogo(Modifier.size(if (LocalConfiguration.current.screenWidthDp < 360) 28.dp else 32.dp), tint = colors.primary)
                Spacer(Modifier.width(8.dp))
            }
            Text(title, Modifier.weight(1f), fontSize = 26.sp, fontWeight = FontWeight.Bold,
                autoSize = TextAutoSize.StepBased(18.sp, 26.sp, 1.sp),
                letterSpacing = (-.8).sp, maxLines = 1, overflow = TextOverflow.Ellipsis, color = colors.onSurface)
            if (feed != FlightFeed.History) {
                val nonFlight = feed == FlightFeed.NonFlights
                Box(Modifier.padding(end = if (nonFlight) 13.dp else 0.dp), contentAlignment = Alignment.Center) {
                    FlightHeaderSurface(Modifier.width(42.dp))
                    IconButton(onClick = onCreate, enabled = !searching && interactionEnabled, modifier = Modifier.size(48.dp)) {
                        Icon(Icons.Default.Add, stringResource(if (nonFlight) R.string.hub_nonflight_create
                            else R.string.home_create_adhoc), modifier = Modifier.size(26.dp), tint = colors.onSurface)
                    }
                }
            }
        }
    }
    if (feed == FlightFeed.NonFlights) {
        Title()
        return
    }
    FlightTabSearchHeader(isSearchOpen = searching, query = query, onQueryChange = onQuery,
        onOpenSearch = openSearch, onCloseSearch = closeSearch, autoFocusOnOpen = interactionEnabled,
        interactionEnabled = interactionEnabled, showDividers = false, searchSurface = colors.surface,
        placeholder = stringResource(R.string.feed_search),
        trailing = {
            val active = filters.statuses.size > 1 || filters.roles.isNotEmpty() || filters.sync.isNotEmpty() || filters.operations.isNotEmpty()
            IconButton(onClick = openFilters, enabled = canFilter) {
                Box {
                    Icon(Icons.Outlined.Tune, stringResource(R.string.feed_filters),
                        tint = if (active) colors.primary else colors.onSurface)
                    if (active) Box(Modifier.align(Alignment.TopEnd).size(7.dp).background(colors.primary, CircleShape))
                }
            }
        }, tabs = { Title() })
}

// Dragging a strip never changes the top-level page, even at its horizontal limits.
private object FilterRowScroll : NestedScrollConnection {
    override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource) = Offset(available.x, 0f)
    override suspend fun onPostFling(consumed: Velocity, available: Velocity) = Velocity(available.x, 0f)
}

@Composable
private fun FlightsPageTabs(
    pagerState: PagerState,
    onSelectTab: (Int) -> Unit,
    enabled: Boolean = true,
) {
    val labels = listOf(stringResource(R.string.feed_all), stringResource(R.string.flights_tab_my),
        stringResource(R.string.flights_tab_per_landing), stringResource(R.string.flights_tab_adhoc),
        stringResource(R.string.flights_tab_non_flights))
    val activeInk = MaterialTheme.colorScheme.primary
    val inactiveInk = MaterialTheme.colorScheme.onSurfaceVariant
    val tabBounds = remember(labels) { mutableStateMapOf<Int, Rect>() }
    // Recompose color at bounded swipe steps; draw the marker at exact swipe progress.
    val textPositionSteps by remember(pagerState) {
        derivedStateOf {
            ((pagerState.currentPage + pagerState.currentPageOffsetFraction) * 100).roundToInt()
        }
    }
    val tabPadding = with(LocalDensity.current) { 5.dp.toPx() }
    val tabRequesters = remember(labels) { List(labels.size) { BringIntoViewRequester() } }
    LaunchedEffect(pagerState.settledPage) { tabRequesters[pagerState.settledPage].bringIntoView() }
    Column {
        BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = 8.dp)) {
            val maximumTabWidth = maxWidth.coerceIn(48.dp, 160.dp)
            Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).widthIn(min = maxWidth).selectableGroup()
                .drawBehind {
                    val tabPosition = (pagerState.currentPage + pagerState.currentPageOffsetFraction)
                        .coerceIn(0f, labels.lastIndex.toFloat())
                    val firstIndex = tabPosition.toInt()
                    val first = tabBounds[firstIndex] ?: return@drawBehind
                    val next = tabBounds[(firstIndex + 1).coerceAtMost(labels.lastIndex)] ?: first
                    val fraction = tabPosition - firstIndex
                    val left = first.left + (next.left - first.left) * fraction
                    val right = first.right + (next.right - first.right) * fraction
                    drawRect(activeInk, Offset(left, size.height - 2.dp.toPx()), Size(right - left, 2.dp.toPx()))
                }, horizontalArrangement = Arrangement.SpaceBetween) {
                labels.forEachIndexed { index, label ->
                    val selected = index == pagerState.currentPage
                    val emphasis = (1f - abs(textPositionSteps / 100f - index)).coerceIn(0f, 1f)
                    Box(Modifier.bringIntoViewRequester(tabRequesters[index]).onGloballyPositioned { coordinates ->
                            val left = coordinates.positionInParent().x + tabPadding
                            tabBounds[index] = Rect(left, 0f, left + coordinates.size.width - 2 * tabPadding, 0f)
                        }
                        .selectable(selected = selected, enabled = enabled, onClick = { onSelectTab(index) }, role = Role.Tab)
                        .widthIn(min = 48.dp, max = maximumTabWidth)
                        .padding(horizontal = 5.dp)
                        .heightIn(min = 42.dp), contentAlignment = Alignment.Center) {
                        // Keep the label's measured width stable throughout the swipe.
                        Text(label, style = MaterialTheme.typography.bodyMedium.copy(fontSize = 12.5.sp, letterSpacing = (-.18).sp),
                            fontWeight = FontWeight.SemiBold, color = Color.Transparent, maxLines = 1,
                            softWrap = false, overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.clearAndSetSemantics { })
                        Text(label, style = MaterialTheme.typography.bodyMedium.copy(fontSize = 12.5.sp, letterSpacing = (-.18).sp),
                            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                            color = lerp(inactiveInk, activeInk, emphasis), maxLines = 1,
                            softWrap = false, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }
}
