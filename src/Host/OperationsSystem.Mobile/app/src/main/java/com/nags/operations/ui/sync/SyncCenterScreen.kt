package com.nags.operations.ui.sync

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.MutableTransitionState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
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
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nags.operations.BuildConfig
import com.nags.operations.R
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightSyncStatus
import com.nags.operations.data.SharedCatalog
import com.nags.operations.data.isArrivalWindowRejection
import com.nags.operations.data.realtime.RealtimeChannelState
import com.nags.operations.data.sync.SyncTarget
import com.nags.operations.ui.account.ProfilePageHeader
import com.nags.operations.ui.components.CustomerLogo
import com.nags.operations.ui.components.FlightNumberWithTypeBadge
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind
import com.nags.operations.ui.components.customerDisplayName
import com.nags.operations.ui.flights.ExistingFlightPage
import com.nags.operations.ui.flights.NearbyFlightPreview
import com.nags.operations.ui.theme.isDark
import com.nags.operations.ui.util.formatIsoTimeForDisplay
import com.nags.operations.ui.util.stationTimeZone
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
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
    val messages = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    // An action may move its row to another group or remove it from the list entirely.
    fun showFeedback(message: String, discardedKey: String?) {
        scope.launch {
            if (discardedKey != null) {
                withTimeoutOrNull(5_000) {
                    viewModel.savedWork.first { rows -> rows != null && rows.none { it.key == discardedKey } }
                } ?: return@launch
            }
            messages.showSnackbar(message)
        }
    }
    Scaffold(snackbarHost = { SyncActionErrors(viewModel, messages) }, topBar = {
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
                        Column(Modifier.fillMaxWidth().animateItem(fadeInSpec = tween(170),
                            placementSpec = tween(235), fadeOutSpec = tween(135))
                            .background(colors.surface, RoundedCornerShape(top, top, bottom, bottom))) {
                            if (i > 0) SyncDivider()
                            SavedRow(row, viewModel, online, review && i == 0, ::showFeedback, onOpenAdHoc, onReviewFlight)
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
private fun SyncActionErrors(viewModel: SyncCenterViewModel, messages: SnackbarHostState) {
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
    initiallyExpanded: Boolean,
    showFeedback: (String, String?) -> Unit,
    onOpenAdHoc: (String) -> Unit,
    onReviewFlight: (String, String) -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    var expanded by rememberSaveable(row.key, row.needsReview) { mutableStateOf(initiallyExpanded) }
    val reveal = remember { BringIntoViewRequester() }
    val visibility = remember(row.key) { MutableTransitionState(expanded) }
    visibility.targetState = expanded
    var revealOnOpen by remember { mutableStateOf(false) }
    LaunchedEffect(visibility.isIdle, expanded) {
        if (revealOnOpen && expanded && visibility.isIdle) {
            revealOnOpen = false
            reveal.bringIntoView()
        }
    }
    var confirming by remember(row) { mutableStateOf(false) }
    val flight by remember(viewModel, row.flightId, row.revision) {
        viewModel.cachedDetail(row.flightId)
    }.collectAsStateWithLifecycle(initialValue = null)
    val customer = customerDisplayName(flight?.customerName.orEmpty())
    // Old work rows can retain a pre-upgrade label. Only an Ad Hoc draft has its own structured identity.
    val number = row.number?.takeIf { row.section == SavedSection.AdHoc } ?: flight?.flightNumber
        ?: if (flight?.isFlight ?: row.isFlight) "—" else stringResource(R.string.flight_non_flight)
    val section = sectionLabel(row, flight)
    val extra = entryLabel(row, flight, viewModel)
    val time = savedStart(row, flight)
    val lines = if (expanded) Int.MAX_VALUE else 1
    val longName = expanded && customer.length > 25
    val tint = workTint(row.needsReview)
    val title = listOfNotNull(number, section, extra, time).filter(String::isNotBlank).joinToString(" · ")
    val angle by animateFloatAsState(if (expanded) 180f else 0f, tween(170), label = "Queue disclosure")
    val easing = CubicBezierEasing(.19f, .76f, .27f, 1f)
    Column(Modifier.fillMaxWidth().bringIntoViewRequester(reveal).padding(horizontal = 14.dp)) {
        Row(Modifier.fillMaxWidth().heightIn(min = 60.dp).clickable(role = Role.Button) {
            revealOnOpen = !expanded
            expanded = !expanded
        }.padding(vertical = 10.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(9.dp)) {
            CustomerLogo(flight?.customerId, viewModel::customerLogo,
                Modifier.size(34.dp).align(if (longName) Alignment.Top else Alignment.CenterVertically), customer.ifBlank { number })
            Column(Modifier.weight(1f)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        FlightNumberWithTypeBadge(number, flight?.isPerLanding == true, flight?.isAdHocFlight == true,
                            style = MaterialTheme.typography.bodyMedium.copy(fontSize = 15.sp, fontWeight = FontWeight.Bold),
                            isFlight = flight?.isFlight == true, floating = true)
                        if (!longName && customer.isNotBlank()) Text(customer, style = MaterialTheme.typography.bodySmall,
                            maxLines = lines, overflow = TextOverflow.Ellipsis, color = colors.onSurfaceVariant)
                    }
                    Column(Modifier.weight(if (longName) 1.44f else .85f), horizontalAlignment = Alignment.End) {
                        Text(section, color = if (expanded) tint else colors.onSurface, fontSize = 13.sp,
                            fontWeight = FontWeight.Medium, textAlign = TextAlign.End, lineHeight = 17.sp)
                        if (extra.isNotBlank()) Text(extra, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant,
                            maxLines = lines, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.End)
                        if (time != null && expanded) Text(time, fontSize = 11.sp, lineHeight = 16.sp,
                            color = colors.onSurfaceVariant, textAlign = TextAlign.End)
                    }
                }
                if (longName) Text(customer, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
            }
            Icon(Icons.Default.ExpandMore, stringResource(if (expanded) R.string.sync_hub_collapse else R.string.sync_hub_expand),
                Modifier.size(18.dp).rotate(angle), tint = colors.onSurfaceVariant)
        }
        AnimatedVisibility(visibleState = visibility,
            enter = expandVertically(tween(235, easing = easing), expandFrom = Alignment.Top) + fadeIn(tween(180)),
            exit = shrinkVertically(tween(235, easing = easing), shrinkTowards = Alignment.Top) + fadeOut(tween(150))) {
            Column(Modifier.fillMaxWidth().padding(bottom = 11.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                val reason = row.notice(flight, online)
                val arrivalAction = when (reason) {
                    SavedWorkNotice.ArrivalMissing -> R.string.review_record_arrival
                    SavedWorkNotice.ArrivalReview -> R.string.review_arrival
                    else -> null
                }
                SavedReason(row, flight, online, tint, onReviewFlight, reason)
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(7.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    if (arrivalAction != null) {
                        WorkAction(stringResource(arrivalAction), row.canReview, primary = true,
                            modifier = Modifier.weight(1.45f), endIcon = Icons.AutoMirrored.Outlined.ArrowForward) {
                            onReviewFlight(row.flightId, "arrival")
                        }
                    }
                    if (row.showReview) {
                        val label = when {
                            arrivalAction != null -> R.string.hub_view
                            row.uploadUnconfirmed && row.canReview -> R.string.work_submitted_view_details
                            row.section == SavedSection.Arrival && row.needsReview && row.error.isArrivalWindowRejection() -> R.string.review_check_time
                            row.needsReview -> R.string.hub_review
                            else -> R.string.hub_view
                        }
                        WorkAction(stringResource(label), row.canReview, primary = arrivalAction == null, modifier = Modifier.weight(1f),
                            endIcon = if (row.canReview) Icons.AutoMirrored.Outlined.ArrowForward else Icons.Outlined.Lock) {
                            if (row.section == SavedSection.AdHoc) onOpenAdHoc(row.flightId)
                            else onReviewFlight(row.flightId, row.navigationKey)
                        }
                    }
                    if (row.showRetry) {
                        val proceed = row.duplicate?.arrivalWarningConfirmation != null
                        val retryMessage = stringResource(R.string.hub_retry_requested, number)
                        WorkAction(stringResource(if (proceed) R.string.adhoc_proceed_anyway else R.string.hub_retry_upload),
                            row.canRetry(online), primary = !row.showReview, modifier = Modifier.weight(1.45f),
                            startIcon = if (proceed) null else Icons.Outlined.Sync) {
                            viewModel.retry(row)
                            expanded = false
                            showFeedback(retryMessage, null)
                        }
                    }
                    IconButton(onClick = { confirming = true }, enabled = row.canDiscard,
                        colors = IconButtonDefaults.iconButtonColors(contentColor = colors.error)) {
                        Icon(Icons.Outlined.DeleteOutline, stringResource(R.string.hub_discard_action, title), Modifier.size(19.dp))
                    }
                }
            }
        }
    }
    if (confirming) DiscardSavedWorkDialog(row, viewModel, flight, title,
        onDismiss = { confirming = false },
        onDiscard = { message ->
            confirming = false
            viewModel.discard(row)
            showFeedback(message, row.key)
        })
}

@Composable
private fun SavedReason(row: SavedWork, flight: FlightDetail?, online: Boolean, tint: Color,
    onReviewFlight: (String, String) -> Unit, reason: SavedWorkNotice) {
    val colors = MaterialTheme.colorScheme
    val duplicate = row.duplicate
    val resource = reason == SavedWorkNotice.Resources || reason == SavedWorkNotice.Removal
    val text = when {
        reason == SavedWorkNotice.ArrivalMissing || reason == SavedWorkNotice.ArrivalReview -> stringResource(reason.detail)
        row.error.isArrivalWindowRejection() && row.section != SavedSection.Arrival -> stringResource(reason.detail)
        row.error.isArrivalWindowRejection() -> stringResource(R.string.review_check_ata)
        resource && !online -> stringResource(R.string.review_resources_offline)
        resource && flight?.canEditWorkOrderResources == false -> stringResource(R.string.review_resources_locked)
        duplicate != null && duplicate.message.isNotBlank() -> duplicate.message
        (row.status == "failed" || reason == SavedWorkNotice.Check) && !row.error.isNullOrBlank() -> row.error
        else -> stringResource(reason.detail)
    }
    val help = if (!online && !resource && row.needsReview && row.showRetry) " " + stringResource(R.string.hub_connect_retry) else ""
    val section = if (row.section == SavedSection.Task) stringResource(R.string.hub_task) else sectionLabel(row, flight)
    Row(Modifier.fillMaxWidth().background(colors.surfaceVariant, RoundedCornerShape(13.dp)).padding(12.dp),
        horizontalArrangement = Arrangement.spacedBy(9.dp)) {
        Icon(when {
            reason.locked -> Icons.Outlined.Lock
            row.needsReview -> Icons.Outlined.WarningAmber
            else -> Icons.Outlined.Sync
        }, null, Modifier.padding(top = 1.dp).size(16.dp), tint = tint)
        Column(Modifier.weight(1f)) {
            Text(stringResource(reason.title, section), fontWeight = FontWeight.SemiBold, fontSize = 13.sp, lineHeight = 18.sp)
            Text(text + help, modifier = Modifier.padding(top = 2.dp), color = colors.onSurfaceVariant, fontSize = 12.5.sp, lineHeight = 18.sp)
            val id = duplicate?.existingFlightId
            val destination = ExistingFlightPage.entries.firstOrNull { it.name == duplicate?.existingFlightCategory }
            if (!id.isNullOrBlank() && destination != null) {
                var preview by rememberSaveable(id) { mutableStateOf(false) }
                val label = duplicate.existingFlightNumber?.takeIf(String::isNotBlank)?.let {
                    stringResource(R.string.adhoc_open_existing_number, it)
                } ?: stringResource(R.string.adhoc_open_existing)
                Text(label, Modifier.clickable(role = Role.Button) {
                    if (duplicate.arrivalWarningConfirmation != null) preview = true else onReviewFlight(id, destination.navigationKey)
                }.padding(top = 8.dp, bottom = 5.dp), fontSize = 12.sp, lineHeight = 17.sp, color = colors.primary,
                    textDecoration = TextDecoration.Underline)
                if (preview) NearbyFlightPreview(id, onClose = { preview = false })
            }
        }
    }
}

@Composable
private fun WorkAction(label: String, enabled: Boolean, primary: Boolean, modifier: Modifier,
    startIcon: ImageVector? = null, endIcon: ImageVector? = null, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Button(onClick, modifier = modifier.heightIn(min = 42.dp), enabled = enabled, shape = RoundedCornerShape(12.dp),
        colors = ButtonDefaults.buttonColors(containerColor = if (primary) colors.primary else colors.surfaceVariant,
            contentColor = if (primary) colors.onPrimary else colors.onSurface,
            disabledContainerColor = colors.surfaceVariant, disabledContentColor = colors.onSurfaceVariant.copy(alpha = .68f)),
        contentPadding = PaddingValues(horizontal = 6.dp, vertical = 7.dp)) {
        if (startIcon != null) Icon(startIcon, null, Modifier.padding(end = 4.dp).size(15.dp))
        Text(label, Modifier.weight(1f, fill = false), fontSize = 13.sp, lineHeight = 16.sp,
            textAlign = TextAlign.Center, fontWeight = FontWeight.SemiBold)
        if (endIcon != null) Icon(endIcon, null, Modifier.padding(start = 4.dp).size(14.dp))
    }
}

@Composable
private fun DiscardSavedWorkDialog(row: SavedWork, viewModel: SyncCenterViewModel, flight: FlightDetail?,
    title: String, onDismiss: () -> Unit, onDiscard: (String) -> Unit) {
    val work by viewModel.savedWork.collectAsStateWithLifecycle()
    val members = work.orEmpty().filter { it.flightId == row.flightId && it.batch != null && it.batch == row.batch }
    val combined = row.batch != null && row.batch.revisions.size > 1
    val confirmed = stringResource(if (combined) R.string.hub_discarded_group else R.string.hub_discarded_one)
    val colors = MaterialTheme.colorScheme
    AlertDialog(onDismissRequest = onDismiss, shape = RoundedCornerShape(26.dp), containerColor = colors.surfaceVariant,
        title = { Text(stringResource(R.string.hub_discard_title), fontSize = 21.sp, fontWeight = FontWeight.Medium) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(title, fontWeight = FontWeight.SemiBold, color = colors.onSurface)
                Text(stringResource(if (combined) R.string.hub_discard_group else row.discardMessage))
                if (combined && members.any { it.key != row.key }) {
                    Text(stringResource(R.string.hub_also_discards), fontWeight = FontWeight.SemiBold, color = colors.onSurface)
                    members.filter { it.key != row.key }.forEach { peer ->
                        Text(listOf(sectionLabel(peer, flight), entryLabel(peer, flight, viewModel),
                            savedStart(peer, flight).orEmpty()).filter(String::isNotBlank).joinToString(" · "))
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = { onDiscard(confirmed) }, enabled = row.canDiscard) {
                Text(stringResource(R.string.flight_form_discard), color = colors.error)
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.flights_cancel)) }
        })
}

@Composable
private fun savedStart(row: SavedWork, flight: FlightDetail?): String? =
    remember(row.startedAt, flight?.stationTimeZoneId) {
        val zone = flight?.stationTimeZoneId
        if (row.startedAt == null || zone == null) null
        else runCatching { formatIsoTimeForDisplay(row.startedAt, stationTimeZone(zone)) }.getOrNull()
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
