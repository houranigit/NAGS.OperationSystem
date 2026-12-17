package com.nags.operations.ui.home

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.FlingBehavior
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.ScrollScope
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.scrollable
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PagerDefaults
import androidx.compose.foundation.pager.PagerState
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.layout.*
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.nags.operations.AppGraph
import com.nags.operations.data.notifications.NotificationOpenRequest
import com.nags.operations.ui.AppViewModelFactory
import com.nags.operations.ui.components.NotificationPermissionPrompt
import com.nags.operations.ui.flights.ExistingFlightPage
import com.nags.operations.ui.flights.FlightFeed
import com.nags.operations.ui.flights.FlightsScreen
import com.nags.operations.ui.flights.FlightsViewModel
import com.nags.operations.ui.flights.SharedFlightsScreen
import kotlin.math.abs
import kotlinx.coroutines.launch

internal const val MePage = 0
internal const val StationPage = 1
internal const val NonFlightsPage = 2
internal const val RequestsPage = 3
internal const val ProfilePage = 4
private const val HistoryPage = 5

@Composable
fun MainShellScreen(
    graph: AppGraph,
    factory: AppViewModelFactory,
    subject: String?,
    onCreateAdHoc: () -> Unit,
    onOpenNotifications: () -> Unit,
    onOpenSyncCenter: () -> Unit,
    onOpenPassword: () -> Unit,
    onOpenNotificationSettings: () -> Unit,
    onLogout: () -> Unit,
    onOpenExistingFlight: (String, String) -> Unit,
    externalPendingFlightId: String? = null,
    externalPendingNavigationKey: String? = null,
    onExternalPendingHandled: () -> Unit = {},
    notificationOpenRequest: NotificationOpenRequest? = null,
    onNotificationHandled: (String?) -> Unit = {},
) {
    val displayName by graph.tokenStore.displayNameFlow.collectAsStateWithLifecycle(initialValue = null)
    val unread by graph.notificationsRepository.observeUnreadCount().collectAsStateWithLifecycle(initialValue = 0)
    val headerFlow = remember(graph, subject) { observeMainHeader(graph) }
    val profile by headerFlow.collectAsStateWithLifecycle(initialValue = MainHeaderState(displayName = displayName))
    val mainPager = key(subject) { rememberPagerState { ProfilePage + 1 } }
    val pageScope = rememberCoroutineScope()
    var historyOpen by rememberSaveable(subject) { mutableStateOf(false) }
    val page = if (historyOpen) HistoryPage else mainPager.settledPage
    var stationTab by rememberSaveable(subject) { mutableIntStateOf(0) }
    val savedPages = rememberSaveableStateHolder()
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    fun selectPage(next: Int) {
        keyboard?.hide()
        focus.clearFocus()
        historyOpen = next == HistoryPage
        if (!historyOpen && (mainPager.currentPage != next || mainPager.currentPageOffsetFraction != 0f || mainPager.isScrollInProgress)) {
            pageScope.launch { mainPager.animateScrollToPage(next, animationSpec = tween(280)) }
        }
    }

    @Composable
    fun model(feed: FlightFeed): FlightsViewModel {
        val feedFactory = remember(factory, feed) { factory.forFeed(feed) }
        return viewModel(key = "feed:$subject:$feed", factory = feedFactory)
    }
    val flights = feedForPage(page)?.let { model(it) }
    val flightState = flights?.state?.collectAsStateWithLifecycle()?.value
    val searching = flightState?.isSearchOpen == true
    val showingFlight = flightState?.selectedFlightId != null
    val currentTab = if (page == StationPage) stationTab else 0
    var navigationScrollState by remember(subject, page, currentTab) { mutableStateOf(NavigationScrollState()) }
    val navigationScrollEnabled by rememberUpdatedState(!searching && !showingFlight && !historyOpen)
    val density = LocalDensity.current
    val navigationScrollConnection = remember(subject, page, currentTab, density) {
        object : NestedScrollConnection {
            private var userScrollStarted = false

            override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
                if (!navigationScrollEnabled) {
                    userScrollStarted = false
                    return Offset.Zero
                }
                if (abs(consumed.y) > abs(consumed.x)) {
                    if (source == NestedScrollSource.UserInput) userScrollStarted = true
                    // Restoration must not collapse the dock; only a user's scroll and its fling can do so.
                    if (userScrollStarted) {
                        navigationScrollState = navigationScrollState.onConsumedScroll(consumed.y / density.density)
                    }
                }
                return Offset.Zero
            }

            override suspend fun onPostFling(consumed: Velocity, available: Velocity): Velocity {
                if (userScrollStarted) navigationScrollState = navigationScrollState.settled(atTop = available.y > 0f)
                userScrollStarted = false
                return Velocity.Zero
            }
        }
    }
    val target = ExistingFlightPage.fromKey(externalPendingNavigationKey)
    LaunchedEffect(externalPendingFlightId, externalPendingNavigationKey) {
        if (externalPendingFlightId != null && externalPendingNavigationKey != null) {
            flights?.closeSearch()
            stationTab = target?.tab?.ordinal?.plus(1) ?: if (target == ExistingFlightPage.Search) 1 else 0
            selectPage(StationPage)
        }
    }
    LaunchedEffect(notificationOpenRequest) {
        if (notificationOpenRequest != null) {
            flights?.closeSearch()
            selectPage(MePage)
        }
    }
    BackHandler(enabled = !searching && !showingFlight && page != MePage) {
        when {
            page == HistoryPage -> selectPage(ProfilePage)
            page == StationPage && stationTab != 0 -> stationTab = 0
            else -> selectPage(MePage)
        }
    }
    NotificationPermissionPrompt()
    Box(Modifier.fillMaxSize().settlePageOnRelease(mainPager).background(MaterialTheme.colorScheme.background)
        .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Top))
        .navigationBarsPadding()) {
        @Composable
        fun Destination(destination: Int) {
            val active = page == destination
            val bottomSpace = if (destination == HistoryPage || active && searching) 16.dp else 84.dp
            when (destination) {
                ProfilePage -> EmployeeProfile(profile, unread, onOpenNotifications, onOpenPassword,
                    onOpenNotificationSettings, { selectPage(HistoryPage) }, onOpenSyncCenter, onLogout)
                RequestsPage -> SharedFlightsScreen(graph, factory, subject, bottomSpace,
                    interactionEnabled = active, onOpenExistingFlight = onOpenExistingFlight)
                else -> {
                    val feed = checkNotNull(feedForPage(destination))
                    FlightsScreen(
                        viewModel = model(feed), feed = feed, interactionEnabled = active,
                        selectedTab = if (feed == FlightFeed.Station) stationTab else 0,
                        onSelectTab = { if (feed == FlightFeed.Station) stationTab = it },
                        onHistoryBack = { selectPage(ProfilePage) }, onCreateAdHoc = onCreateAdHoc,
                        onListAtTop = { if (active) navigationScrollState = NavigationScrollState() },
                        bottomContentPadding = bottomSpace,
                        notificationOpenRequest = notificationOpenRequest.takeIf { active && feed == FlightFeed.Me },
                        onNotificationHandled = onNotificationHandled,
                        onOpenExistingFlight = onOpenExistingFlight,
                        externalPendingFlightId = externalPendingFlightId.takeIf { active && feed == FlightFeed.Station },
                        externalPendingNavigationKey = externalPendingNavigationKey,
                        onExternalPendingHandled = onExternalPendingHandled,
                        onPublishShare = { flight, id, message, recipients ->
                            graph.sharedFlightsRepository.publish(flight, id, message, recipients)
                        },
                    )
                }
            }
        }

        val pagingEnabled = !historyOpen && !searching && !showingFlight
        val fling = PagerDefaults.flingBehavior(mainPager)
        val defaults = PagerDefaults.pageNestedScrollConnection(mainPager, Orientation.Horizontal)
        val categoryHandoff = remember(mainPager, defaults) {
            object : NestedScrollConnection by defaults {
                override suspend fun onPostFling(consumed: Velocity, available: Velocity): Velocity {
                    // Only pass a category fling through when its drag already moved the main pager.
                    return if (abs(mainPager.currentPageOffsetFraction) > .0001f) Velocity.Zero
                    else defaults.onPostFling(consumed, available)
                }
            }
        }
        savedPages.SaveableStateProvider("$subject:main") {
            HorizontalPager(state = mainPager, key = { "$subject:$it" },
                userScrollEnabled = pagingEnabled, flingBehavior = fling,
                pageNestedScrollConnection = categoryHandoff,
                modifier = Modifier.fillMaxSize().nestedScroll(navigationScrollConnection)) { destination ->
                Destination(destination)
            }
        }
        if (historyOpen) {
            savedPages.SaveableStateProvider("$subject:history") { Destination(HistoryPage) }
        } else if (!searching) {
            MainBottomNavigation(selectedPage = mainPager.currentPage, onSelectPage = ::selectPage,
                displayName = profile.displayName ?: displayName, unreadNotifications = unread,
                collapseFraction = navigationScrollState.collapseFraction,
                modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 10.dp)
                    .scrollable(mainPager, Orientation.Horizontal, enabled = pagingEnabled,
                        reverseDirection = LocalLayoutDirection.current == LayoutDirection.Ltr,
                        flingBehavior = rememberDockFling(mainPager)))
        }
    }
}

// A nested drag can move the pager with raw deltas and finish without a fling.
// Wait for the normal fling to start before settling any leftover displacement.
@Composable
private fun Modifier.settlePageOnRelease(pager: PagerState): Modifier {
    var pressed by remember(pager) { mutableStateOf(false) }
    LaunchedEffect(pager) {
        snapshotFlow { !pressed && !pager.isScrollInProgress && abs(pager.currentPageOffsetFraction) > .0001f }
            .collect { unaligned ->
                if (!unaligned) return@collect
                withFrameNanos { }
                withFrameNanos { }
                if (!pressed && !pager.isScrollInProgress && abs(pager.currentPageOffsetFraction) > .0001f) {
                    launch { pager.animateScrollToPage(pager.currentPage, animationSpec = tween(180)) }
                }
            }
    }
    return pointerInput(pager) {
        awaitEachGesture {
            awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            pressed = true
            try {
                while (awaitPointerEvent(PointerEventPass.Initial).changes.any { it.pressed }) Unit
            } finally {
                pressed = false
            }
        }
    }
}

private fun feedForPage(page: Int): FlightFeed? = when (page) {
    MePage -> FlightFeed.Me
    StationPage -> FlightFeed.Station
    NonFlightsPage -> FlightFeed.NonFlights
    HistoryPage -> FlightFeed.History
    else -> null
}

/**
 * The dock is outside HorizontalPager's pointer detector. Its release must use the current
 * displacement, not the previous page gesture stored by PagerDefaults.flingBehavior.
 */
@Composable
private fun rememberDockFling(pager: PagerState): FlingBehavior {
    val density = LocalDensity.current.density
    return remember(pager, density) {
        object : FlingBehavior {
            override suspend fun ScrollScope.performFling(initialVelocity: Float): Float {
                val position = pager.currentPage + pager.currentPageOffsetFraction
                val destination = dockSnapPage(position, initialVelocity / density)
                val distance = (destination - position) * pager.layoutInfo.pageSize
                if (abs(distance) < 0.5f) return 0f
                var consumed = 0f
                animate(0f, distance, animationSpec = tween(210, easing = LinearOutSlowInEasing)) { value, _ ->
                    consumed += scrollBy(value - consumed)
                }
                return 0f
            }
        }
    }
}
