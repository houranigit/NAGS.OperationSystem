package com.nags.operations.ui.flights

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.hoverable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsHoveredAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.pulltorefresh.PullToRefreshDefaults
import androidx.compose.material3.pulltorefresh.rememberPullToRefreshState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.input.key.*
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLocale
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupProperties
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.nags.operations.AppGraph
import com.nags.operations.R
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightDiscoverySource
import com.nags.operations.data.FlightSharePost
import com.nags.operations.ui.AppViewModelFactory
import com.nags.operations.ui.components.ConnectionNotice
import com.nags.operations.ui.components.EmptyState
import com.nags.operations.ui.components.FlightListCard
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind
import com.nags.operations.ui.components.NagsLogo
import com.nags.operations.ui.components.flightStatusColors
import com.nags.operations.ui.theme.LoadingIndicatorGray
import java.time.Instant
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged

/** Requests use the same flight details and work forms as the station feed. */
@Composable
internal fun SharedFlightsScreen(graph: AppGraph, factory: AppViewModelFactory, subject: String?,
    bottomContentPadding: Dp, interactionEnabled: Boolean, onOpenExistingFlight: (String, String) -> Unit,
) {
    val shares: SharedFlightsViewModel = viewModel(key = "shared:$subject", factory = factory)
    val detailFactory = remember(factory) { factory.forDiscovery(FlightDiscoverySource.Search) }
    val flights: FlightsViewModel = viewModel(key = "shared-flight:$subject", factory = detailFactory)
    LifecycleResumeEffect(shares) {
        shares.refresh(false)
        onPauseOrDispose { }
    }
    val context by graph.adHocFlights.context.collectAsStateWithLifecycle(initialValue = null)
    FlightsScreen(viewModel = flights, discoverySource = FlightDiscoverySource.Search,
        onOpenExistingFlight = onOpenExistingFlight,
        interactionEnabled = interactionEnabled, bottomContentPadding = bottomContentPadding,
        onPublishShare = { flight, id, message, recipients -> graph.sharedFlightsRepository.publish(flight, id, message, recipients) },
        onSharePublished = { shares.refresh(false) },
        customFeed = { openFlight, openPending, changes ->
            Column(Modifier.fillMaxSize()) {
                Row(Modifier.fillMaxWidth().heightIn(min = 54.dp).padding(horizontal = 15.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    NagsLogo(Modifier.size(32.dp), tint = MaterialTheme.colorScheme.primary)
                    Text(stringResource(R.string.dock_requests), fontWeight = FontWeight.Bold, fontSize = 26.sp,
                        letterSpacing = (-0.8).sp, color = MaterialTheme.colorScheme.onSurface)
                }
                SharedFlightsFeed(shares, bottomContentPadding, interactionEnabled, flights, changes,
                    currentStaff = context?.currentStaffMemberId, onOpenFlight = openFlight, onPending = openPending)
            }
        })
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SharedFlightsFeed(viewModel: SharedFlightsViewModel, bottomContentPadding: Dp, enabled: Boolean,
    flights: FlightsViewModel, changes: Map<String, SavedChange>, currentStaff: String?,
    onOpenFlight: (String) -> Unit, onPending: (String, String) -> Unit,
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val aircraft by flights.arrivalAircraftTypes.collectAsStateWithLifecycle(initialValue = emptyList())
    var now by remember { mutableStateOf(Instant.now()) }
    val lifecycle = LocalLifecycleOwner.current
    LaunchedEffect(lifecycle, viewModel) {
        lifecycle.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            now = Instant.now()
            while (true) {
                delay(30_000)
                now = Instant.now()
                viewModel.expire()
            }
        }
    }
    val listState = androidx.compose.runtime.key(state.stationId) { rememberLazyListState() }
    val currentState by rememberUpdatedState(state)
    LaunchedEffect(viewModel, listState) {
        snapshotFlow {
            val current = currentState
            val last = listState.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: -1
            if (current.loaded && current.hasMore && current.error == null && current.moreError == null &&
                !current.loading && !current.refreshing && !current.loadingMore &&
                (current.items.isEmpty() || last >= current.items.size - 3)) current.page else null
        }.distinctUntilChanged().collect { if (it != null) viewModel.loadMore() }
    }
    val refresh = rememberPullToRefreshState()
    val colors = MaterialTheme.colorScheme
    PullToRefreshBox(isRefreshing = state.refreshing, state = refresh, onRefresh = { viewModel.refresh() },
        modifier = Modifier.fillMaxSize().background(colors.background),
        indicator = {
            PullToRefreshDefaults.Indicator(isRefreshing = state.refreshing, state = refresh,
                modifier = Modifier.align(Alignment.TopCenter), color = LoadingIndicatorGray)
        }) {
        LazyColumn(state = listState, modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 12.dp, end = 12.dp, top = 8.dp, bottom = bottomContentPadding),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (!state.online || state.fromCache && !state.loading && !state.refreshing) item(key = "cached") {
                ConnectionNotice(stringResource(if (state.online) R.string.flight_shares_cached
                    else R.string.connection_requests), offline = !state.online)
            }
            state.error?.let { error -> item(key = "error") {
                InlineNotice(error, kind = InlineNoticeKind.Error, onRetry = { viewModel.refresh() })
            } }
            if (state.loading && !state.loaded && state.items.isEmpty()) items(3, key = { "loading:$it" }) {
                FlightShareSkeleton()
            }
            else if (state.loaded && state.items.isEmpty()) item(key = "empty") {
                EmptyState(icon = Icons.Outlined.Share,
                    title = stringResource(R.string.flight_shares_empty),
                    message = stringResource(R.string.flight_shares_empty_hint))
            }
            items(state.items, key = { it.id }) { post ->
                val change = changes[post.flightId]
                val flight = change?.project(post.flight) ?: post.flight
                val detail by produceState<FlightDetail?>(null, flights, post.flight, state.stationId) {
                    value = flights.cachedCardDetail(post.flightId)?.takeIf { it.stationId == state.stationId }
                }
                val arrival = remember(detail, change?.arrival, aircraft) {
                    detail?.formArrivalSummary(change?.arrival, aircraft)
                }
                val review = change?.let { saved -> { if (enabled) onPending(post.flightId, saved.target) } }
                val label = when (change?.status) {
                    "review" -> stringResource(R.string.flight_card_needs_review)
                    "revert" -> stringResource(R.string.flight_card_revert_pending)
                    "pending" -> stringResource(R.string.flight_card_pending_sync)
                    else -> null
                }
                val cardDetail = remember(detail, change) { change?.cardDetail(detail) ?: detail }
                FlightShareEntry(post, now, currentStaff) {
                    FlightListCard(flight, onClick = { if (enabled) onOpenFlight(post.flightId) },
                        now = now, loadCustomerLogo = flights::customerLogo, compact = true, detail = cardDetail,
                        arrivalAtUtc = arrival?.ata, arrivalAircraft = arrival?.aircraftTypeModel.takeIf { change?.arrival != null },
                        pendingSyncLabel = label, hasSyncError = change?.status == "review",
                        onReviewClick = review, onPendingClick = review)
                }
            }
            if (state.loadingMore) item(key = "paging") {
                FlightShareSkeleton()
            }
            state.moreError?.let { error -> item(key = "paging-error") {
                InlineNotice(error, kind = InlineNoticeKind.Error, onRetry = viewModel::loadMore)
            } }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun FlightShareEntry(post: FlightSharePost, now: Instant, currentStaff: String?, card: @Composable () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val tone = flightStatusColors(post.flight.cardReportStatus(now = now)).foreground
    val sender = if (post.authorStaffMemberId.equals(currentStaff, true)) stringResource(R.string.requests_you)
        else post.authorFullName
    val you = stringResource(R.string.requests_to_you)
    val recipients = post.recipients.map { if (it.staffMemberId.equals(currentStaff, true)) you else it.fullName }
    val station = (post.stationName?.takeIf { it.isNotBlank() } ?: post.flight.stationIataCode)
        .trim().replace(Regex("""\s+"""), "_")
    Column {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(9.dp)) {
            Box(Modifier.size(33.dp).background(tone.copy(alpha = 0.14f), CircleShape), contentAlignment = Alignment.Center) {
                Text(com.nags.operations.ui.components.avatarInitials(post.authorFullName), fontSize = 12.sp,
                    lineHeight = 16.sp, fontWeight = FontWeight.SemiBold, color = tone)
            }
            Column(Modifier.weight(1f)) {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                    Text(sender, Modifier.alignByBaseline(), fontSize = 14.sp, lineHeight = 18.sp,
                        fontWeight = FontWeight.SemiBold, color = colors.onSurface)
                    Text("·  " + shareTimestamp(post, now), Modifier.alignByBaseline(),
                        fontSize = 11.5.sp, lineHeight = 16.sp, color = colors.onSurfaceVariant)
                }
                val audience = if (post.isStationWide) stringResource(R.string.flight_shares_with_station, station)
                    else stringResource(R.string.flight_shares_with_employee, recipients.firstOrNull().orEmpty())
                val emphasis = if (post.isStationWide) "@$station" else recipients.firstOrNull().orEmpty()
                FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(buildAnnotatedString {
                        append(audience)
                        val start = audience.indexOf(emphasis)
                        if (start >= 0) addStyle(SpanStyle(fontWeight = FontWeight.SemiBold,
                            color = if (post.isStationWide) colors.tertiary else colors.onSurface), start, start + emphasis.length)
                    }, fontSize = 12.sp, lineHeight = 17.sp, color = colors.onSurfaceVariant)
                    if (!post.isStationWide && recipients.size > 1) OtherRecipients(recipients.drop(1))
                }
                post.message?.takeIf { it.isNotBlank() }?.let {
                    Box(Modifier.padding(top = 7.dp)) { ExpandableShareMessage(it) }
                }
                Box(Modifier.padding(top = 8.dp)) { card() }
            }
        }
        HorizontalDivider(Modifier.padding(top = 14.dp), thickness = 0.7.dp, color = colors.outlineVariant)
    }
}

@Composable
private fun OtherRecipients(names: List<String>) {
    val interactions = remember { MutableInteractionSource() }
    val hovered by interactions.collectIsHoveredAsState()
    var open by remember(names) { mutableStateOf(false) }
    var focused by remember { mutableStateOf(false) }
    var dismissed by remember { mutableStateOf(false) }
    LaunchedEffect(hovered, focused) { if (!hovered && !focused) dismissed = false }
    Box {
        Text(pluralStringResource(R.plurals.request_other_recipients, names.size, names.size),
            Modifier.hoverable(interactions).onFocusChanged { focused = it.isFocused }
                .onPreviewKeyEvent { event ->
                    if (event.key == Key.Escape) { open = false; dismissed = true; true } else false
                }.clickable { open = !open; dismissed = !open },
            color = MaterialTheme.colorScheme.onSurface, fontWeight = FontWeight.SemiBold,
            fontSize = 12.sp, lineHeight = 17.sp)
        if (open || (hovered || focused) && !dismissed) {
            Popup(alignment = Alignment.TopCenter, offset = IntOffset(0, with(LocalDensity.current) { 20.dp.roundToPx() }),
                onDismissRequest = { open = false; dismissed = true },
                properties = PopupProperties(focusable = open)) {
                Surface(shape = RoundedCornerShape(12.dp), color = MaterialTheme.colorScheme.inverseSurface,
                    contentColor = MaterialTheme.colorScheme.inverseOnSurface, shadowElevation = 3.dp) {
                    Text(names.joinToString(", "), modifier = Modifier.widthIn(max = 268.dp).heightIn(max = 200.dp)
                        .verticalScroll(rememberScrollState()).padding(12.dp),
                        fontSize = 13.sp, lineHeight = 18.sp)
                }
            }
        }
    }
}

@Composable
private fun shareTimestamp(post: FlightSharePost, now: Instant): String {
    val age = sharePostAge(post.createdAtUtc, now)
    return when (age.kind) {
        ShareAgeKind.JustNow -> stringResource(R.string.flight_shares_just_now)
        ShareAgeKind.Minutes -> pluralStringResource(R.plurals.flight_shares_minutes_ago, age.count, age.count)
        ShareAgeKind.Hours -> pluralStringResource(R.plurals.flight_shares_hours_ago, age.count, age.count)
        ShareAgeKind.Days -> pluralStringResource(R.plurals.flight_shares_days_ago, age.count, age.count)
        ShareAgeKind.Date -> {
            val locale = LocalLocale.current.platformLocale
            remember(post.createdAtUtc, post.flight.stationTimeZoneId, locale) {
                runCatching { OffsetDateTime.parse(post.createdAtUtc).atZoneSameInstant(ZoneId.of(post.flight.stationTimeZoneId))
                    .format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale)) }.getOrDefault("")
            }
        }
    }
}
