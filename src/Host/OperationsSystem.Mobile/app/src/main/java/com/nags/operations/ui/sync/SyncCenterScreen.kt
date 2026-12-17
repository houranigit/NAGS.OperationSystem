package com.nags.operations.ui.sync

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nags.operations.BuildConfig
import com.nags.operations.R
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightSyncStatus
import com.nags.operations.data.SharedCatalog
import com.nags.operations.data.realtime.RealtimeChannelState
import com.nags.operations.data.sync.SyncTarget
import com.nags.operations.ui.account.ProfilePageHeader
import com.nags.operations.ui.components.CustomerLogo
import com.nags.operations.ui.components.FlightNumberWithTypeBadge
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind
import com.nags.operations.ui.components.customerDisplayName
import com.nags.operations.ui.flights.DuplicateFlightNotice
import com.nags.operations.ui.theme.isDark
import com.nags.operations.ui.util.formatIsoTimeForDisplay
import com.nags.operations.ui.util.stationTimeZone
import java.text.SimpleDateFormat
import java.util.Date

@Composable
fun SyncCenterScreen(
    viewModel: SyncCenterViewModel,
    onBack: () -> Unit,
    onOpenAdHoc: (String) -> Unit = {},
    onReviewFlight: (String, String) -> Unit = { _, _ -> },
) {
    val rows by viewModel.rows.collectAsStateWithLifecycle()
    val offlineSearch by viewModel.offlineSearchStatus.collectAsStateWithLifecycle()
    val isSyncing by viewModel.isSyncing.collectAsStateWithLifecycle()
    val online by viewModel.isOnline.collectAsStateWithLifecycle()
    val work by viewModel.savedWork.collectAsStateWithLifecycle()
    val groups = remember(work) { work.orEmpty().partition { it.needsReview } }
    var showReview by rememberSaveable { mutableStateOf(false) }
    var showPending by rememberSaveable { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme
    Scaffold(snackbarHost = { SyncActionErrors(viewModel) }, topBar = {
        ProfilePageHeader(stringResource(R.string.profile_sync_hub), onBack) {
            val tint = if (online) syncGreen() else colors.onSurfaceVariant
            Box(Modifier.size(7.dp).background(tint, CircleShape))
            Text(stringResource(if (online) R.string.sync_center_online else R.string.sync_center_offline),
                Modifier.padding(start = 6.dp), fontSize = 13.sp, fontWeight = FontWeight.Medium, color = tint)
        }
    }) { insets ->
        Box(Modifier.fillMaxSize().padding(insets), contentAlignment = Alignment.TopCenter) {
            LazyColumn(Modifier.widthIn(max = 640.dp).fillMaxWidth(),
                contentPadding = PaddingValues(start = 14.dp, end = 14.dp, top = 10.dp, bottom = 24.dp)) {
                item(key = "sync-overview") {
                    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(17.dp)).background(colors.surface)) {
                        SyncOverview(rows, offlineSearch, isSyncing, online, viewModel::refreshNow)
                        SyncDivider()
                        ConnectionDetails(viewModel, online)
                    }
                }
                if (work?.isEmpty() == true) item(key = "saved-empty") {
                    Text(stringResource(R.string.sync_hub_no_saved_work),
                        Modifier.padding(start = 4.dp, top = 14.dp), style = MaterialTheme.typography.bodySmall,
                        color = colors.onSurfaceVariant)
                }
                listOf(groups.first, groups.second).forEachIndexed { index, entries ->
                    if (entries.isEmpty()) return@forEachIndexed
                    val review = index == 0
                    val showAll = if (review) showReview else showPending
                    item(key = "group-$review") {
                        SavedHeading(review, entries.size, showAll) {
                            if (review) showReview = !showReview else showPending = !showPending
                        }
                    }
                    val visible = if (showAll) entries else entries.take(3)
                    itemsIndexed(visible, key = { _, row -> row.key }) { i, row ->
                        val top = if (i == 0) 17.dp else 0.dp
                        val bottom = if (i == visible.lastIndex) 17.dp else 0.dp
                        Column(Modifier.fillMaxWidth().background(colors.surface, RoundedCornerShape(top, top, bottom, bottom))) {
                            if (i > 0) SyncDivider()
                            SavedRow(row, viewModel, online, onOpenAdHoc, onReviewFlight)
                        }
                    }
                }
                item(key = "offline-heading") {
                    Text(stringResource(R.string.sync_hub_offline_data),
                        Modifier.padding(start = 3.dp, top = 18.dp, bottom = 8.dp).semantics { heading() },
                        style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
                }
                item(key = "offline-data") {
                    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(17.dp)).background(colors.surface)) {
                        OtherStationFlights(offlineSearch)
                        rows.forEach { row ->
                            SyncDivider()
                            SyncRowCard(row)
                        }
                    }
                }
                item(key = "app-version") { AppVersionFooter(BuildConfig.VERSION_NAME, BuildConfig.VERSION_CODE) }
            }
        }
    }
}

@Composable
private fun SyncActionErrors(viewModel: SyncCenterViewModel) {
    val adHoc by viewModel.adHocActionError.collectAsStateWithLifecycle()
    val resource by viewModel.resourceActionError.collectAsStateWithLifecycle()
    val arrival by viewModel.arrivalActionError.collectAsStateWithLifecycle()
    val service by viewModel.serviceActionFailed.collectAsStateWithLifecycle()
    val task by viewModel.taskActionFailed.collectAsStateWithLifecycle()
    val departure by viewModel.departureActionFailed.collectAsStateWithLifecycle()
    val returns by viewModel.returnToRampActionFailed.collectAsStateWithLifecycle()
    val cancellation by viewModel.cancellationActionFailed.collectAsStateWithLifecycle()
    val errors = listOfNotNull(adHoc, resource, arrival,
        if (service) stringResource(R.string.service_sync_action_failed) else null,
        if (task) stringResource(R.string.task_sync_action_failed) else null,
        if (departure) stringResource(R.string.departure_sync_action_failed) else null,
        if (returns) stringResource(R.string.rtr_sync_action_failed) else null,
        if (cancellation) stringResource(R.string.cancellation_sync_action_failed) else null)
    // Keep action failures visible even when the employee is deep in an expanded queue.
    val messages = remember { SnackbarHostState() }
    LaunchedEffect(errors) {
        errors.distinct().forEach { messages.showSnackbar(it, withDismissAction = true, duration = SnackbarDuration.Long) }
    }
    SnackbarHost(messages)
}

@Composable
private fun SyncDivider() = HorizontalDivider(Modifier.padding(horizontal = 14.dp),
    thickness = .6.dp, color = MaterialTheme.colorScheme.outlineVariant)

@Composable
private fun syncGreen() = if (MaterialTheme.colorScheme.isDark) Color(0xFF76DCB2) else Color(0xFF10724E)

@Composable
private fun workTint(review: Boolean) = when {
    review -> MaterialTheme.colorScheme.error
    MaterialTheme.colorScheme.isDark -> Color(0xFFFFC777)
    else -> Color(0xFF9A5707)
}

@Composable
private fun SavedHeading(review: Boolean, count: Int, showAll: Boolean, onExpand: () -> Unit) {
    val tint = workTint(review)
    Row(Modifier.fillMaxWidth().padding(start = 3.dp, top = 5.dp).heightIn(min = 46.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(if (review) Icons.Outlined.WarningAmber else Icons.Outlined.Sync, null, Modifier.size(18.dp), tint = tint)
        Text(stringResource(if (review) R.string.flight_card_needs_review else R.string.flight_card_pending_sync),
            Modifier.semantics { heading() }, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
        Text(count.toString(), Modifier.background(tint.copy(alpha = .10f), CircleShape)
            .padding(horizontal = 7.dp, vertical = 2.dp),
            style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.SemiBold, color = tint)
        Spacer(Modifier.weight(1f))
        if (count > 3) TextButton(onClick = onExpand, contentPadding = PaddingValues(horizontal = 3.dp)) {
            Text(stringResource(if (showAll) R.string.hub_show_less else R.string.hub_view_all),
                fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
            Icon(if (showAll) Icons.Default.ExpandLess else Icons.Default.ExpandMore, null, Modifier.size(16.dp))
        }
    }
}

@Composable
private fun SavedRow(
    row: SavedWork,
    viewModel: SyncCenterViewModel,
    online: Boolean,
    onOpenAdHoc: (String) -> Unit,
    onReviewFlight: (String, String) -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    var expanded by rememberSaveable(row.key) { mutableStateOf(false) }
    var confirming by remember(row) { mutableStateOf(false) }
    val flight by remember(viewModel, row.flightId, row.revision) {
        viewModel.cachedDetail(row.flightId)
    }.collectAsStateWithLifecycle(initialValue = null)
    val customer = customerDisplayName(flight?.customerName.orEmpty())
    val number = row.number?.takeIf { it.isNotBlank() } ?: flight?.flightNumber?.takeIf { it.isNotBlank() }
        ?: stringResource(R.string.flight_non_flight)
    val section = sectionLabel(row, flight)
    val extra = entryLabel(row, flight, viewModel)
    val time = remember(row.startedAt, flight?.stationTimeZoneId) {
        val zone = flight?.stationTimeZoneId
        if (row.startedAt == null || zone == null) null
        else runCatching { formatIsoTimeForDisplay(row.startedAt, stationTimeZone(zone)) }.getOrNull()
    }
    val lines = if (expanded) Int.MAX_VALUE else 1
    Row(Modifier.fillMaxWidth().heightIn(min = 60.dp).clickable(role = Role.Button) { expanded = !expanded }
        .padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(9.dp)) {
        CustomerLogo(flight?.customerId, viewModel::customerLogo, Modifier.size(34.dp), customer.ifBlank { number })
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            FlightNumberWithTypeBadge(number, flight?.isPerLanding == true, flight?.isAdHocFlight == true,
                style = MaterialTheme.typography.bodyMedium.copy(fontSize = 15.sp, fontWeight = FontWeight.Bold),
                isFlight = flight?.isFlight == true, floating = true)
            if (customer.isNotBlank()) Text(customer, style = MaterialTheme.typography.bodySmall,
                maxLines = lines, overflow = TextOverflow.Ellipsis, color = colors.onSurfaceVariant)
        }
        Column(Modifier.weight(.78f), horizontalAlignment = Alignment.End) {
            Text(section, fontSize = 13.sp, fontWeight = FontWeight.Medium, textAlign = TextAlign.End, lineHeight = 17.sp)
            if (extra.isNotBlank()) Text(extra, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant,
                maxLines = lines, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.End)
            if (time != null && (expanded || extra.isBlank())) Text(time, style = MaterialTheme.typography.bodySmall,
                color = colors.onSurfaceVariant, textAlign = TextAlign.End)
        }
        Icon(if (expanded) Icons.Default.ExpandLess else Icons.Default.ExpandMore,
            stringResource(if (expanded) R.string.sync_hub_collapse else R.string.sync_hub_expand),
            Modifier.size(18.dp), tint = colors.onSurfaceVariant)
    }
    if (expanded) Column(Modifier.fillMaxWidth().padding(start = 14.dp, end = 14.dp, bottom = 8.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp)) {
        if (row.duplicate != null) DuplicateFlightNotice(row.duplicate, onReviewFlight)
        else Text(row.error?.takeIf(String::isNotBlank) ?: stringResource(row.fallbackMessage),
            Modifier.fillMaxWidth().background(workTint(row.needsReview).copy(alpha = .09f), RoundedCornerShape(12.dp))
                .padding(horizontal = 12.dp, vertical = 10.dp), fontSize = 12.5.sp, lineHeight = 18.sp)
        FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            if (row.showReview) WorkAction(stringResource(R.string.hub_review), row.canReview, primary = true) {
                if (row.section == SavedSection.AdHoc) onOpenAdHoc(row.flightId)
                else onReviewFlight(row.flightId, row.navigationKey)
            }
            WorkAction(stringResource(if (row.duplicate?.arrivalWarningConfirmation == null)
                R.string.arrival_sync_retry else R.string.adhoc_proceed_anyway), row.canRetry(online),
                primary = !row.showReview, retry = true) { viewModel.retry(row) }
            TextButton(onClick = { confirming = true }, enabled = row.canDiscard,
                colors = ButtonDefaults.textButtonColors(contentColor = colors.error)) {
                Text(stringResource(R.string.flight_form_discard), fontSize = 13.sp)
            }
        }
    }
    if (confirming) AlertDialog(onDismissRequest = { confirming = false },
        title = { Text(stringResource(R.string.hub_discard_title)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(listOfNotNull(number, section, extra, time).filter(String::isNotBlank).joinToString(" · "),
                    fontWeight = FontWeight.SemiBold)
                Text(stringResource(row.discardMessage))
            }
        },
        confirmButton = {
            TextButton(onClick = { confirming = false; viewModel.discard(row) }, enabled = row.canDiscard) {
                Text(stringResource(R.string.flight_form_discard), color = colors.error)
            }
        },
        dismissButton = {
            TextButton(onClick = { confirming = false }) { Text(stringResource(R.string.flights_cancel)) }
        })
}

@Composable
private fun WorkAction(label: String, enabled: Boolean, primary: Boolean, retry: Boolean = false, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Button(onClick, enabled = enabled, shape = RoundedCornerShape(12.dp),
        colors = ButtonDefaults.buttonColors(containerColor = if (primary) colors.primaryContainer else colors.background,
            contentColor = if (primary) colors.primary else colors.onSurface),
        contentPadding = PaddingValues(horizontal = 12.dp, vertical = 6.dp)) {
        if (retry) {
            Icon(Icons.Outlined.Sync, null, Modifier.size(15.dp))
            Spacer(Modifier.width(4.dp))
        }
        Text(label, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
private fun sectionLabel(row: SavedWork, flight: FlightDetail?): String {
    if (row.section == SavedSection.Return && row.sequence != null)
        return stringResource(R.string.hub_numbered_return, row.sequence)
    return stringResource(when (row.section) {
        SavedSection.AdHoc -> when {
            row.isEdit -> if (row.isFlight) R.string.hub_adhoc_edit else R.string.hub_nonflight_edit
            row.isFlight -> R.string.hub_adhoc_create
            else -> R.string.hub_nonflight_create
        }
        SavedSection.Resources -> R.string.hub_resources
        SavedSection.Arrival -> R.string.hub_arrival
        SavedSection.Service -> R.string.hub_service
        SavedSection.Task -> when (row.taskType ?: flight?.tasks?.find { it.id == row.recordId }?.taskType) {
            0 -> R.string.hub_major
            1 -> R.string.hub_minor
            else -> R.string.hub_task
        }
        SavedSection.Departure -> R.string.hub_departure
        SavedSection.Return -> R.string.hub_return
        SavedSection.Cancellation -> if (row.revert && !row.needsReview)
            R.string.flight_card_revert_pending else R.string.hub_cancel
    })
}

@Composable
private fun entryLabel(row: SavedWork, flight: FlightDetail?, viewModel: SyncCenterViewModel): String = when (row.section) {
    SavedSection.Service -> {
        val names by viewModel.serviceNames.collectAsStateWithLifecycle()
        val service = flight?.services?.find { it.id == row.recordId }
        val id = row.catalogId ?: service?.serviceId
        val name = names[id?.lowercase()] ?: service?.takeIf { it.serviceId == id }?.serviceName
            ?: flight?.plannedServices?.find { it.serviceId == id }?.name
        customerDisplayName(name.orEmpty())
    }
    SavedSection.Task -> {
        val chapters by viewModel.chapterNames.collectAsStateWithLifecycle()
        val task = flight?.tasks?.find { it.id == row.recordId }
        val id = row.catalogId ?: task?.ataChapterId
        chapters[id?.lowercase()] ?: task?.takeIf { it.ataChapterId == id }?.let {
            listOfNotNull(it.ataChapterCode, it.ataChapterTitle).joinToString(" · ")
        }.orEmpty()
    }
    else -> ""
}

@Composable
private fun SyncOverview(rows: List<SyncRowState>, offlineSearch: FlightSyncStatus,
    syncing: Boolean, online: Boolean, onRefresh: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val failed = rows.any { it.lastError != null || it.permissionDenied } ||
        offlineSearch.error != null || offlineSearch.permissionDenied
    val prepared = offlineDataPrepared(rows, offlineSearch)
    val lastSync = rows.firstOrNull { it.target == SyncTarget.Flights }?.lastSyncedAt
    val tint = when {
        failed -> colors.error
        prepared -> syncGreen()
        else -> colors.onSurfaceVariant
    }
    Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Icon(when {
            failed -> Icons.Outlined.ErrorOutline
            prepared -> Icons.Outlined.CloudDone
            else -> Icons.Outlined.CloudDownload
        }, null, Modifier.size(37.dp).background(tint.copy(alpha = .10f), CircleShape).padding(7.dp), tint = tint)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(stringResource(when {
                syncing -> R.string.sync_hub_syncing
                failed -> R.string.sync_hub_attention
                prepared -> R.string.hub_ready
                rows.any { it.lastSyncedAt != null } -> R.string.sync_hub_saved_available
                else -> R.string.sync_hub_prepare
            }), fontSize = 15.sp, fontWeight = FontWeight.SemiBold, lineHeight = 19.sp)
            Text(stringResource(R.string.hub_last_sync, if (lastSync != null) shortClock(lastSync)
                else stringResource(R.string.sync_center_never)), style = MaterialTheme.typography.bodySmall,
                color = colors.onSurfaceVariant)
        }
        Button(onRefresh, enabled = online && !syncing,
            contentPadding = PaddingValues(horizontal = 13.dp, vertical = 6.dp)) {
            if (syncing) CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
            else Icon(Icons.Default.Sync, null, Modifier.size(16.dp))
            Text(stringResource(if (syncing) R.string.sync_center_refreshing else R.string.sync_hub_sync_now),
                Modifier.padding(start = 6.dp), fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable
private fun ConnectionDetails(viewModel: SyncCenterViewModel, online: Boolean) {
    val state by viewModel.realtimeState.collectAsStateWithLifecycle()
    val lastEventAt by viewModel.lastRealtimeEventAt.collectAsStateWithLifecycle()
    val now by viewModel.nowTick.collectAsStateWithLifecycle()
    var expanded by rememberSaveable { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme
    val label = stringResource(when (state) {
        is RealtimeChannelState.Connected -> R.string.sync_center_connected
        is RealtimeChannelState.Connecting -> R.string.sync_center_connecting
        is RealtimeChannelState.Reconnecting -> R.string.sync_center_reconnecting
        is RealtimeChannelState.Disconnected -> R.string.sync_center_disconnected
    })
    Row(Modifier.fillMaxWidth().heightIn(min = 58.dp).clickable(role = Role.Button) { expanded = !expanded }
        .padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Icon(Icons.Outlined.Sensors, null, Modifier.size(20.dp), tint = colors.onSurfaceVariant)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(stringResource(R.string.sync_hub_live_updates), style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.Medium)
            val event = lastEventAt
            Text(if (event == null) stringResource(R.string.sync_center_awaiting_event)
                else stringResource(R.string.hub_last_event, shortClock(event)),
                style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        }
        Text(label, fontSize = 12.5.sp, color = if (state is RealtimeChannelState.Connected) syncGreen()
            else colors.onSurfaceVariant)
        ExpandIcon(expanded)
    }
    if (expanded) Column(Modifier.padding(start = 44.dp, end = 14.dp, bottom = 14.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(stringResource(R.string.sync_hub_last_live_update, formatLastEvent(lastEventAt, now)),
            style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        Text(stringResource(if (online) R.string.sync_hub_live_fallback else R.string.sync_hub_offline_waiting),
            style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
    }
}

@Composable
private fun ExpandIcon(expanded: Boolean) {
    Icon(if (expanded) Icons.Default.ExpandLess else Icons.Default.ExpandMore,
        stringResource(if (expanded) R.string.sync_hub_collapse else R.string.sync_hub_expand),
        Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
private fun OtherStationFlights(status: FlightSyncStatus) {
    val colors = MaterialTheme.colorScheme
    var expanded by rememberSaveable { mutableStateOf(false) }
    val success = status.lastSuccessUtc
    val failed = status.permissionDenied || status.error != null
    Row(Modifier.fillMaxWidth().heightIn(min = 58.dp).clickable(role = Role.Button) { expanded = !expanded }
        .padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Icon(Icons.Outlined.Search, null, Modifier.size(19.dp), tint = if (failed) colors.error else colors.onSurfaceVariant)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(stringResource(R.string.sync_hub_other_flights), style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.Medium)
            Text(when {
                status.permissionDenied -> stringResource(R.string.catalog_sync_denied)
                status.error != null -> stringResource(R.string.sync_hub_attention)
                success == null -> stringResource(R.string.sync_hub_search_prepare)
                else -> stringResource(R.string.hub_search_ready)
            }, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        }
        Text(status.itemCount.toString(), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
        ExpandIcon(expanded)
    }
    if (expanded) Column(Modifier.padding(start = 44.dp, end = 14.dp, bottom = 14.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp)) {
        val lastSuccess = remember(success) {
            success?.let { runCatching { java.time.OffsetDateTime.parse(it).toInstant().toEpochMilli() }.getOrNull() }
        }
        Text(stringResource(R.string.sync_hub_last_success,
            if (lastSuccess == null) stringResource(R.string.sync_center_never) else formatClock(lastSuccess)),
            style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        status.lastDurationMs?.let {
            Text(stringResource(R.string.sync_hub_last_duration, syncDuration(it)),
                style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        }
        if (failed) InlineNotice(stringResource(if (status.permissionDenied) R.string.catalog_sync_denied
            else R.string.sync_hub_flights_incomplete), kind = InlineNoticeKind.Error)
    }
}

private fun syncIcon(target: SyncTarget): ImageVector = when (target) {
    SyncTarget.Flights -> Icons.Outlined.FlightTakeoff
    is SyncTarget.Catalog -> when (target.catalog) {
        SharedCatalog.AircraftTypes -> Icons.Outlined.Flight
        SharedCatalog.Customers -> Icons.Outlined.Groups
        SharedCatalog.Services -> Icons.Outlined.Build
        SharedCatalog.Tools -> Icons.Outlined.Handyman
        SharedCatalog.Materials -> Icons.Outlined.Layers
        SharedCatalog.GeneralSupports -> Icons.Outlined.BusinessCenter
        SharedCatalog.AtaChapters -> Icons.Outlined.Assignment
        SharedCatalog.StationStaff -> Icons.Outlined.Person
    }
}

@Composable
private fun shortClock(timestamp: Long): String {
    val locale = LocalConfiguration.current.locales[0]
    return remember(timestamp, locale) { SimpleDateFormat("HH:mm", locale).format(Date(timestamp)) }
}

@Composable
private fun SyncRowCard(row: SyncRowState) {
    var expanded by rememberSaveable(row.target.storageKey) { mutableStateOf(row.lastError != null || row.permissionDenied) }
    LaunchedEffect(row.lastError, row.permissionDenied) { if (row.lastError != null || row.permissionDenied) expanded = true }
    val error = row.lastError != null || row.permissionDenied
    Column(Modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().heightIn(min = 58.dp).clickable(role = Role.Button) { expanded = !expanded }
            .padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Icon(when {
                error -> Icons.Default.ErrorOutline
                row.isPreparing -> Icons.Default.Sync
                row.lastSyncedAt == null -> Icons.Default.CloudOff
                else -> syncIcon(row.target)
            }, null, Modifier.size(18.dp), tint = if (error) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(stringResource(targetName(row.target)), style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.Medium)
                Text(when {
                    error -> stringResource(R.string.sync_hub_attention)
                    row.isPreparing -> stringResource(R.string.sync_hub_flights_preparing)
                    row.lastSyncedAt == null -> stringResource(R.string.sync_center_never)
                    else -> stringResource(R.string.sync_hub_updated, shortClock(row.lastSyncedAt))
                }, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Text(row.rowCount.toString(), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            Icon(if (expanded) Icons.Default.ExpandLess else Icons.Default.ExpandMore,
                stringResource(if (expanded) R.string.sync_hub_collapse else R.string.sync_hub_expand), Modifier.size(18.dp))
        }
        if (expanded) Column(Modifier.padding(start = 14.dp, end = 14.dp, bottom = 14.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))
            Text(pluralStringResource(R.plurals.sync_center_rows_cached, row.rowCount, row.rowCount),
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(stringResource(R.string.sync_hub_last_success, formatLastSync(row)), style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            row.lastDurationMs?.let { duration ->
                Text(stringResource(R.string.sync_hub_last_duration, syncDuration(duration)),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (error) InlineNotice(when {
                row.permissionDenied -> stringResource(R.string.catalog_sync_denied)
                row.target == SyncTarget.Flights -> stringResource(R.string.sync_hub_flights_incomplete)
                else -> row.lastError ?: stringResource(R.string.catalog_sync_failed)
            }, kind = InlineNoticeKind.Error)
        }
    }
}

@Composable
private fun AppVersionFooter(versionName: String, versionCode: Int) {
    Text(stringResource(R.string.sync_center_version, versionName, versionCode),
        Modifier.fillMaxWidth().padding(vertical = 12.dp), style = MaterialTheme.typography.labelSmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
}

@Composable
private fun formatClock(timestamp: Long): String {
    val locale = LocalConfiguration.current.locales[0]
    return remember(timestamp, locale) { SimpleDateFormat("MMM d, HH:mm", locale).format(Date(timestamp)) }
}

@Composable
private fun formatLastSync(row: SyncRowState): String {
    val timestamp = row.lastSyncedAt ?: return stringResource(R.string.sync_center_never)
    return "${formatClock(timestamp)} · ${humanizeAge(row.ageMs ?: 0L)}"
}

@Composable
private fun syncDuration(ms: Long): String = when {
    ms < 1_000L -> stringResource(R.string.sync_center_duration_ms, ms)
    ms < 60_000L -> stringResource(R.string.sync_hub_duration_seconds, ms / 1_000L)
    else -> stringResource(R.string.sync_hub_duration_minutes, ms / 60_000L, ms / 1_000L % 60L)
}

@Composable
private fun formatLastEvent(lastEventAt: Long?, now: Long): String = if (lastEventAt == null)
    stringResource(R.string.sync_center_awaiting_event) else "${formatClock(lastEventAt)} · ${humanizeAge((now - lastEventAt).coerceAtLeast(0L))}"

@Composable
private fun humanizeAge(ms: Long): String = when {
    ms < 60_000 -> stringResource(R.string.sync_center_just_now)
    ms < 3_600_000 -> stringResource(R.string.sync_center_minutes_ago, ms / 60_000)
    ms < 86_400_000 -> stringResource(R.string.sync_center_hours_ago, ms / 3_600_000)
    else -> stringResource(R.string.sync_center_days_ago, ms / 86_400_000)
}

private fun targetName(target: SyncTarget): Int = when (target) {
    SyncTarget.Flights -> R.string.flights_title
    is SyncTarget.Catalog -> catalogName(target.catalog)
}

private fun catalogName(kind: SharedCatalog): Int = when (kind) {
    SharedCatalog.AircraftTypes -> R.string.catalog_aircraft_types
    SharedCatalog.Customers -> R.string.catalog_customers
    SharedCatalog.Services -> R.string.catalog_services
    SharedCatalog.Tools -> R.string.catalog_tools
    SharedCatalog.Materials -> R.string.catalog_materials
    SharedCatalog.GeneralSupports -> R.string.catalog_general_supports
    SharedCatalog.AtaChapters -> R.string.catalog_ata_chapters
    SharedCatalog.StationStaff -> R.string.catalog_station_staff
}
