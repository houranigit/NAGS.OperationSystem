package com.nags.operations.ui.home

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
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
import androidx.compose.ui.platform.LocalDensity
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
    var page by rememberSaveable(subject) { mutableIntStateOf(MePage) }
    var stationTab by rememberSaveable(subject) { mutableIntStateOf(0) }
    val savedPages = rememberSaveableStateHolder()
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    fun selectPage(next: Int) {
        if (page == next) return
        keyboard?.hide()
        focus.clearFocus()
        page = next
    }

    val feed = when (page) {
        MePage -> FlightFeed.Me
        StationPage -> FlightFeed.Station
        NonFlightsPage -> FlightFeed.NonFlights
        HistoryPage -> FlightFeed.History
        else -> null
    }
    val flights = if (feed != null) {
        val feedFactory = remember(factory, feed) { factory.forFeed(feed) }
        viewModel<FlightsViewModel>(key = "feed:$subject:$feed", factory = feedFactory)
    } else null
    val flightState = flights?.state?.collectAsStateWithLifecycle()?.value
    val searching = flightState?.isSearchOpen == true
    val showingFlight = flightState?.selectedFlightId != null
    val currentTab = if (page == StationPage) stationTab else 0
    var navigationScrollState by remember(subject, page, currentTab) { mutableStateOf(NavigationScrollState()) }
    val navigationScrollEnabled by rememberUpdatedState(!searching && !showingFlight)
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
    Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)
        .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Top))
        .navigationBarsPadding()) {
        // Leave inactive screens out of composition so only the visible feed handles Back, paging and refresh.
        val bottomSpace = if (page == HistoryPage || searching) 16.dp else 84.dp
        Box(Modifier.fillMaxSize().nestedScroll(navigationScrollConnection)) {
            savedPages.SaveableStateProvider("$subject:$page") {
                when (page) {
                    ProfilePage -> EmployeeProfile(profile, unread, onOpenNotifications, onOpenPassword,
                        onOpenNotificationSettings, { selectPage(HistoryPage) }, onOpenSyncCenter, onLogout)
                    RequestsPage -> SharedFlightsScreen(graph, factory, subject, bottomSpace,
                        interactionEnabled = true, onOpenExistingFlight = onOpenExistingFlight)
                    else -> if (feed != null && flights != null) {
                        FlightsScreen(
                            viewModel = flights, feed = feed,
                            selectedTab = currentTab, onSelectTab = { if (feed == FlightFeed.Station) stationTab = it },
                            onHistoryBack = { selectPage(ProfilePage) }, onCreateAdHoc = onCreateAdHoc,
                            bottomContentPadding = bottomSpace,
                            notificationOpenRequest = notificationOpenRequest.takeIf { feed == FlightFeed.Me },
                            onNotificationHandled = onNotificationHandled,
                            onOpenExistingFlight = onOpenExistingFlight,
                            externalPendingFlightId = externalPendingFlightId.takeIf { feed == FlightFeed.Station },
                            externalPendingNavigationKey = externalPendingNavigationKey,
                            onExternalPendingHandled = onExternalPendingHandled,
                            onPublishShare = { flight, id, message, recipients ->
                                graph.sharedFlightsRepository.publish(flight, id, message, recipients)
                            },
                        )
                    }
                }
            }
        }
        if (!searching && page != HistoryPage) {
            MainBottomNavigation(selectedPage = page, onSelectPage = ::selectPage,
                displayName = profile.displayName ?: displayName, unreadNotifications = unread,
                collapseFraction = if (navigationScrollState.isCompact) 1f else 0f,
                modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 10.dp))
        }
    }
}
