package com.nags.operations.ui.flights

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.data.CancellationType
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightListItem
import com.nags.operations.data.LOCAL_ADHOC_VERSION
import com.nags.operations.data.PendingFlightResources
import com.nags.operations.data.SaveFlightCancellationRequest
import com.nags.operations.data.StaffCatalogItem
import com.nags.operations.data.db.entities.FlightCancellationPendingEntity
import com.nags.operations.data.ownCancellation
import com.nags.operations.data.userMessage
import com.nags.operations.ui.components.*
import com.nags.operations.ui.util.formatFlightScheduleForDisplay
import com.nags.operations.ui.util.formatIsoTimeForDisplay
import com.nags.operations.ui.util.stationTimeZone
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json

@Composable
internal fun FlightDetailsSheet(
    state: FlightsUiState,
    actuals: FlightActualDetails?,
    reportStatus: FlightCardReportStatus,
    listItem: FlightListItem?,
    workItems: List<FlightSheetWorkItem>,
    pendingCancellation: FlightCancellationPendingEntity?,
    showCancellation: Boolean,
    showOperations: Boolean,
    showShare: Boolean = false,
    onShare: () -> Unit = {},
    showRevertCancellation: Boolean,
    showReviewCancellation: Boolean,
    onRevertCancellation: () -> Unit,
    onClose: () -> Unit,
    onRetry: () -> Unit,
    onInvite: () -> Unit,
    onDeleteFlight: suspend (FlightDetail) -> Unit,
    onOperations: () -> Unit,
    onCanceled: () -> Unit,
    loadCustomerLogo: (String) -> Flow<ByteArray?>,
    previewOnly: Boolean = false,
    stationStaff: List<StaffCatalogItem> = emptyList(),
    syncTarget: String? = null,
    syncStatus: String? = null,
    syncError: String? = null,
    onSyncClick: ((String) -> Unit)? = null,
    pendingResources: PendingFlightResources? = null,
) {
    val exportableFlight = state.detail?.takeUnless { previewOnly || it.rowVersion == LOCAL_ADHOC_VERSION }
    val deletableFlight = exportableFlight?.takeIf { it.canDelete && state.isOnline && !it.fromCache && !state.isLoadingDetail }
    var deleteTarget by remember(state.selectedFlightId) { mutableStateOf<FlightDetail?>(null) }
    var exportOpen by rememberSaveable(state.selectedFlightId) { mutableStateOf(false) }
    FlightDetailsSheetFrame(onClose, onClose, recordId = state.detail?.id,
        isFlight = state.detail?.isFlight != false) { scroll, fillViewport ->
        key(state.selectedFlightId) {
            val flight = state.detail
            when {
                flight == null && state.isLoadingDetail -> Box(Modifier.fillMaxWidth().height(220.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator()
                }
                flight == null && state.detailError != null -> ErrorState(state.detailError, onRetry = onRetry)
                flight != null -> Column(Modifier.fillMaxWidth().padding(horizontal = 18.dp)) {
                    val zone = stationTimeZone(flight.stationTimeZoneId)
                    val regular = flight.isFlight && !flight.isPerLanding && !flight.isAdHocFlight
                    val canInvite = !previewOnly && regular && state.canInviteEmployees && !flight.isApprovalLocked
                    val inviteEnabled = state.isOnline && !flight.fromCache && !state.isInviting && !state.isLoadingDetail
                    FlightIdentity(flight, reportStatus, listItem, loadCustomerLogo, onClose)
                    Column(Modifier.fillMaxWidth().weight(1f, fill = fillViewport).verticalScroll(scroll).padding(bottom = 8.dp)) {
                        if (state.invitationSent) InlineNotice(stringResource(R.string.flights_invite_sent))
                        if (!state.isOnline || flight.fromCache && !state.isLoadingDetail) {
                            ConnectionNotice(stringResource(R.string.flights_cached_detail), offline = !state.isOnline)
                        }
                        if (syncStatus != null && syncTarget != null) {
                            SavedChangeBanner(syncTarget, syncStatus, syncError, workItems, onSyncClick)
                        }
                        FlightActualSummary(flight, actuals, zone)
                        FlightSheetCancellationTypes(flight, pendingCancellation)
                        FlightSheetWork(flight.id, workItems, zone)
                        FlightSheetResources(flight, zone, pendingResources)
                        FlightSheetReturnsToRamp(flight)
                        if (regular) FlightTeam(flight, stationStaff, canInvite, inviteEnabled, onInvite)
                        if (!flight.createdByDisplayName.isNullOrBlank()) Spacer(Modifier.height(10.dp))
                        FlightCreationNote(flight, zone)
                        state.detailError?.let { error ->
                            InlineErrorBanner(message = error, onRetry = onRetry, modifier = Modifier.padding(top = 8.dp))
                        }
                        if (deletableFlight != null) {
                            TextButton(onClick = { deleteTarget = deletableFlight }, modifier = Modifier.fillMaxWidth(),
                                colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)) {
                                Icon(Icons.Outlined.DeleteOutline, null, Modifier.size(20.dp))
                                Spacer(Modifier.width(8.dp))
                                Text(stringResource(if (flight.isFlight) R.string.flight_delete else R.string.non_flight_delete),
                                    fontWeight = FontWeight.SemiBold)
                            }
                        }
                    }
                    if (!previewOnly) {
                        val more = buildList {
                            if (canInvite) add(DetailAction(R.string.flights_invite_employees, Icons.Outlined.PersonAdd, inviteEnabled, onInvite))
                            if (exportableFlight != null) add(DetailAction(R.string.detail_export, Icons.Outlined.IosShare) { exportOpen = true })
                            if (showCancellation) add(DetailAction(if (flight.isFlight) R.string.detail_cancel_flight else R.string.detail_cancel_order,
                                Icons.Outlined.EventBusy, action = onCanceled))
                            if (showReviewCancellation) add(DetailAction(R.string.cancellation_review, Icons.Outlined.Edit, action = onCanceled))
                            if (showRevertCancellation) add(DetailAction(R.string.cancellation_revert, Icons.AutoMirrored.Outlined.Undo, action = onRevertCancellation))
                        }
                        DetailActions(flight.isFlight, showOperations, onOperations, showShare, onShare, more)
                    }
                }
            }
        }
    }
    if (exportOpen && exportableFlight != null) key(exportableFlight.id) {
        FlightWorkOrderExportDialog(exportableFlight, state.isOnline, onDismiss = { exportOpen = false })
    }
    deleteTarget?.let { reviewed ->
        FlightDeleteConfirmation(reviewed, enabled = deletableFlight?.rowVersion == reviewed.rowVersion,
            onDelete = onDeleteFlight, onDismiss = { deleteTarget = null })
    }
}

@Composable
private fun FlightDeleteConfirmation(flight: FlightDetail, enabled: Boolean, onDelete: suspend (FlightDetail) -> Unit,
    onDismiss: () -> Unit) {
    val scope = rememberCoroutineScope()
    var deleting by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf<String?>(null) }
    if (failure != null) {
        AlertDialog(onDismissRequest = onDismiss,
            title = { Text(stringResource(R.string.flight_delete_failed)) },
            text = { Text(failure.orEmpty()) },
            confirmButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.flight_form_close_picker)) } })
        return
    }
    val date = formatFlightScheduleForDisplay(flight.scheduledArrivalUtc, flight.scheduledDepartureUtc,
        flight.scheduledLocalDate, stationTimeZone(flight.stationTimeZoneId))
    val identity = listOfNotNull(flight.flightNumber?.takeIf { it.isNotBlank() }, flight.customerName, date).joinToString(" · ")
    AlertDialog(
        onDismissRequest = { if (!deleting) onDismiss() },
        containerColor = MaterialTheme.colorScheme.surface,
        tonalElevation = 0.dp,
        title = { Text(stringResource(if (flight.isFlight) R.string.flight_delete else R.string.non_flight_delete)) },
        text = {
            Text(if (enabled || deleting) stringResource(R.string.flight_delete_warning, identity)
                else stringResource(R.string.flight_delete_refresh))
        },
        confirmButton = {
            TextButton(enabled = enabled && !deleting, colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error),
                onClick = {
                    deleting = true
                    scope.launch {
                        try {
                            onDelete(flight)
                            onDismiss()
                        } catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
                        catch (error: Exception) { failure = error.userMessage() }
                        finally { deleting = false }
                    }
                }) {
                Text(stringResource(if (deleting) R.string.flight_deleting else R.string.work_delete))
            }
        },
        dismissButton = { TextButton(enabled = !deleting, onClick = onDismiss) { Text(stringResource(R.string.flights_cancel)) } },
    )
}

private data class DetailAction(val label: Int, val icon: ImageVector, val enabled: Boolean = true, val action: () -> Unit)

@Composable
private fun DetailActions(isFlight: Boolean, operate: Boolean, onOperations: () -> Unit,
    share: Boolean, onShare: () -> Unit, more: List<DetailAction>) {
    if (!operate && !share && more.isEmpty()) return
    var showMore by rememberSaveable { mutableStateOf(false) }
    HorizontalDivider()
    Row(Modifier.fillMaxWidth().padding(vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(9.dp),
        verticalAlignment = Alignment.CenterVertically) {
        if (operate) Button(onOperations, Modifier.weight(1f).heightIn(min = 48.dp), shape = RoundedCornerShape(15.dp),
            contentPadding = PaddingValues(horizontal = 9.dp)) {
            Text(stringResource(if (isFlight) R.string.detail_open_flight else R.string.detail_open_order),
                fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
            Spacer(Modifier.width(7.dp))
            Icon(Icons.AutoMirrored.Filled.ArrowForward, null, Modifier.size(19.dp))
        }
        if (share) DetailIcon(Icons.Outlined.Share, R.string.flight_share_title, onShare)
        if (more.size == 1 && more[0].label == R.string.detail_export) {
            DetailIcon(more[0].icon, more[0].label, more[0].action)
        } else if (more.isNotEmpty()) Box {
            DetailIcon(Icons.Outlined.MoreHoriz, R.string.detail_more) { showMore = true }
            DropdownMenu(expanded = showMore, onDismissRequest = { showMore = false },
                shape = RoundedCornerShape(17.dp), containerColor = MaterialTheme.colorScheme.surface) {
                more.forEach { choice ->
                    DropdownMenuItem(text = { Text(stringResource(choice.label)) },
                        leadingIcon = { Icon(choice.icon, null, Modifier.size(19.dp)) }, enabled = choice.enabled,
                        onClick = { showMore = false; choice.action() })
                }
            }
        }
    }
}

@Composable
private fun DetailIcon(icon: ImageVector, label: Int, onClick: () -> Unit) {
    IconButton(onClick, modifier = Modifier.size(48.dp).background(FlightFormGround, RoundedCornerShape(15.dp))) {
        Icon(icon, stringResource(label), Modifier.size(21.dp))
    }
}

@Composable
private fun FlightIdentity(flight: FlightDetail, status: FlightCardReportStatus, item: FlightListItem?,
    loadCustomerLogo: (String) -> Flow<ByteArray?>, onClose: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(bottom = 14.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        CustomerLogo(flight.customerId, loadCustomerLogo, Modifier.size(48.dp), flight.customerName)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), itemVerticalAlignment = Alignment.CenterVertically) {
                FlightNumberWithTypeBadge(flight.flightNumber?.takeIf { it.isNotBlank() }
                    ?: if (flight.isFlight) "—" else stringResource(R.string.flight_non_flight),
                    flight.isPerLanding, flight.isAdHocFlight,
                    MaterialTheme.typography.titleLarge.copy(fontSize = 24.sp, lineHeight = 29.sp,
                        letterSpacing = (-.7).sp, fontWeight = FontWeight.Bold),
                    showApprovalLock = flight.isApprovalLocked, isFlight = flight.isFlight)
                FlightStatusLabel(status, sequence = flight.returnToRamps.maxOfOrNull { it.sequence } ?: item?.latestReturnToRampSequence)
            }
            Text(customerDisplayName(flight.customerName), fontSize = 14.sp, lineHeight = 18.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        IconButton(onClose, Modifier.size(36.dp).background(FlightFormGround, CircleShape)) {
            Icon(Icons.Outlined.Close, stringResource(R.string.flight_sheet_close), Modifier.size(18.dp))
        }
    }
}

@Composable
private fun SavedChangeBanner(target: String, status: String, error: String?, items: List<FlightSheetWorkItem>,
    onClick: ((String) -> Unit)?) {
    val review = status == "review"
    val tint = flightStatusColors(if (review) FlightCardReportStatus.Canceled else FlightCardReportStatus.DueSoon)
    val label = stringResource(when (status) {
        "review" -> R.string.flight_card_needs_review
        "revert" -> R.string.flight_card_revert_pending
        else -> R.string.flight_card_pending_sync
    })
    val name = items.firstOrNull { it.key == target }?.let { workName(it) } ?: stringResource(when (target.substringBefore(':')) {
        "arrival" -> R.string.operations_arrival
        "departure" -> R.string.operations_departure
        "cancellation" -> R.string.detail_cancellation
        "resources" -> R.string.detail_resources
        "returns-to-ramp" -> R.string.detail_rtr
        "service" -> R.string.sheet_work_service
        "task" -> R.string.work_task
        else -> R.string.detail_adhoc
    })
    val message = error?.takeIf { it.isNotBlank() } ?: stringResource(when (status) {
        "review" -> R.string.detail_review
        "revert" -> R.string.detail_revert
        else -> R.string.detail_waiting
    })
    Surface(Modifier.fillMaxWidth().padding(bottom = 10.dp), shape = RoundedCornerShape(14.dp), color = tint.background) {
        Row(Modifier.fillMaxWidth().clickable(enabled = onClick != null, role = Role.Button) { onClick?.invoke(target) }
            .padding(12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(if (review) Icons.Outlined.WarningAmber else Icons.Outlined.Sync, null, Modifier.size(17.dp), tint = tint.foreground)
            Column(Modifier.weight(1f)) {
                Text("$label · $name", fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = tint.foreground)
                Text(message, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurface)
            }
            if (onClick != null) Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(18.dp), tint = tint.foreground)
        }
    }
}

@Composable
private fun FlightSheetGroup(content: @Composable ColumnScope.() -> Unit) {
    Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(16.dp), color = MaterialTheme.colorScheme.surface) {
        Column(Modifier.padding(12.dp), content = content)
    }
}

@Composable
private fun FlightSheetCancellationTypes(flight: FlightDetail, pending: FlightCancellationPendingEntity?) {
    val pendingInput = remember(pending?.inputJson) {
        pending?.inputJson?.let { runCatching { Json.decodeFromString<SaveFlightCancellationRequest>(it) }.getOrNull() }
    }
    val ownReport = flight.ownCancellation()
    val youLabel = stringResource(R.string.flight_actuals_you)
    val reports = buildList {
        flight.cancellationSubmissions.filterNot { pendingInput != null && it.id == ownReport?.id }.forEach {
            add(it.submittedByEmployee.fullName to it.cancellationType)
        }
        if (pendingInput != null) add(youLabel to
            (pendingInput.cancellationType ?: ownReport?.cancellationType ?: CancellationType.Unplanned))
    }
    if (reports.isEmpty()) return

    FlightSheetGroup {
        Text(stringResource(R.string.cancellation_type), style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        reports.forEach { (submitter, type) ->
            val typeLabel = stringResource(type.labelResource)
            Text(if (reports.size == 1 || submitter.isBlank()) typeLabel else "$submitter · $typeLabel",
                Modifier.padding(top = 4.dp), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable
internal fun FlightScheduleTimeGroup(flight: FlightDetail, labelStyle: TextStyle, valueStyle: TextStyle, modifier: Modifier = Modifier,
    captionStyle: TextStyle = MaterialTheme.typography.bodySmall.copy(fontWeight = FontWeight.Medium),
) {
    Column(modifier.width(IntrinsicSize.Max), horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        val hasScheduleTimes = flight.isFlight || flight.scheduledArrivalUtc != null || flight.scheduledDepartureUtc != null
        if (hasScheduleTimes) FlightScheduleTimes(flight, labelStyle, valueStyle)
        if (hasScheduleTimes || flight.scheduledLocalDate != null) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp, Alignment.End), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.CalendarMonth, null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(14.dp))
            Text(formatFlightScheduleForDisplay(flight.scheduledArrivalUtc, flight.scheduledDepartureUtc, flight.scheduledLocalDate, stationTimeZone(flight.stationTimeZoneId)),
                style = captionStyle, textAlign = TextAlign.End,
                color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun FlightScheduleTimes(flight: FlightDetail, labelStyle: TextStyle, timeStyle: TextStyle, modifier: Modifier = Modifier) {
    val timeGap = 8.dp
    val arrowSize = 18.dp
    // All schedule rows share the outer group's width; the arrow stays centered on the times.
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.flights_card_sta), Modifier.weight(1f), style = labelStyle,
                color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Spacer(Modifier.width(arrowSize + timeGap * 2))
            Text(stringResource(R.string.flights_card_std), Modifier.weight(1f), style = labelStyle, textAlign = TextAlign.End,
                color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(timeGap), verticalAlignment = Alignment.CenterVertically) {
            Text(formatIsoTimeForDisplay(flight.scheduledArrivalUtc, stationTimeZone(flight.stationTimeZoneId)), Modifier.weight(1f), style = timeStyle,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            Icon(Icons.AutoMirrored.Filled.ArrowForward, null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(arrowSize))
            Text(formatIsoTimeForDisplay(flight.scheduledDepartureUtc, stationTimeZone(flight.stationTimeZoneId)), Modifier.weight(1f), style = timeStyle, textAlign = TextAlign.End,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}
