package com.nags.operations.ui.flights

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.outlined.CalendarMonth
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Group
import androidx.compose.material.icons.outlined.Layers
import androidx.compose.material.icons.outlined.LocationOn
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material.icons.outlined.EventBusy
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.IosShare
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import com.nags.operations.ui.components.InlineNotice
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.FirstBaseline
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import com.nags.operations.R
import com.nags.operations.data.CancellationType
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightListItem
import com.nags.operations.data.LOCAL_ADHOC_VERSION
import com.nags.operations.data.SaveFlightCancellationRequest
import com.nags.operations.data.db.entities.FlightCancellationPendingEntity
import com.nags.operations.data.ownCancellation
import com.nags.operations.data.userMessage
import com.nags.operations.ui.components.CustomerLogo
import com.nags.operations.ui.components.FlightAircraftOperationRow
import com.nags.operations.ui.components.FlightReportBadge
import com.nags.operations.ui.components.FlightNumberWithTypeBadge
import com.nags.operations.ui.components.FlightTypeBadgeOverlap
import com.nags.operations.ui.components.FlightApprovalLockWidth
import com.nags.operations.ui.components.flightTypeBadgeDiameter
import com.nags.operations.ui.components.flightReportLabel
import com.nags.operations.ui.components.flightReportBadgeTextStyle
import com.nags.operations.ui.components.ErrorState
import com.nags.operations.ui.components.InlineErrorBanner
import com.nags.operations.ui.components.InitialsAvatarStack
import com.nags.operations.ui.theme.AccentBlue
import com.nags.operations.ui.theme.AccentRed
import com.nags.operations.ui.theme.isDark
import com.nags.operations.ui.util.formatFlightScheduleForDisplay
import com.nags.operations.ui.util.stationTimeZone
import com.nags.operations.ui.util.formatIsoTimeForDisplay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json

@Composable
private fun detailFill() = if (MaterialTheme.colorScheme.isDark) MaterialTheme.colorScheme.surfaceContainerHighest
    else Color(0xFFF5F7FA)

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
) {
    val detailsTitle = stringResource(R.string.flights_details)
    val availableActions = buildList {
        if (showCancellation) add(FlightRecordingAction.Cancel)
        if (showReviewCancellation) add(FlightRecordingAction.Review)
        if (showRevertCancellation) add(FlightRecordingAction.Revert)
        if (showOperations) add(FlightRecordingAction.Operate)
    }
    val actionMetrics = flightActionMetrics()
    val exportableFlight = state.detail?.takeUnless { previewOnly || it.rowVersion == LOCAL_ADHOC_VERSION }
    val deletableFlight = exportableFlight?.takeIf { it.canDelete && state.isOnline && !it.fromCache && !state.isLoadingDetail }
    var deleteTarget by remember(state.selectedFlightId) { mutableStateOf<FlightDetail?>(null) }
    var exportOpen by rememberSaveable(state.selectedFlightId) { mutableStateOf(false) }
    var expandedAction by rememberSaveable(state.selectedFlightId) { mutableStateOf<FlightRecordingAction?>(null) }
    val headerActions = buildList {
        if (exportableFlight != null) add(FlightRecordingAction.Export)
        if (showShare) add(FlightRecordingAction.Share)
    }
    androidx.compose.runtime.LaunchedEffect(availableActions, headerActions) {
        if (expandedAction !in availableActions && expandedAction !in headerActions) expandedAction = null
    }
    var contentOrigin by remember(state.selectedFlightId) { mutableStateOf(Offset.Zero) }
    var expandedActionBounds by remember(state.selectedFlightId) { mutableStateOf<Rect?>(null) }
    val headerExportAction: (@Composable () -> Unit)? = if (exportableFlight != null) ({
        FlightRecordingActions(loading = false, availableActions = listOf(FlightRecordingAction.Export),
            metrics = actionMetrics, expandedAction = expandedAction?.takeIf { it == FlightRecordingAction.Export },
            onExpandedActionChange = { expandedAction = it; expandedActionBounds = null },
            onExpandedBoundsChange = { expandedActionBounds = it },
            onOperations = onOperations, onCanceled = onCanceled, onRevertCancellation = onRevertCancellation,
            onExport = { exportOpen = true }, centerFaceVertically = true, alignStart = true)
    }) else null
    val headerShareAction: (@Composable () -> Unit)? = if (showShare) ({
        FlightRecordingActions(loading = false, availableActions = listOf(FlightRecordingAction.Share),
            metrics = actionMetrics, expandedAction = expandedAction?.takeIf { it == FlightRecordingAction.Share },
            onExpandedActionChange = { expandedAction = it; expandedActionBounds = null },
            onExpandedBoundsChange = { expandedActionBounds = it },
            onOperations = onOperations, onCanceled = onCanceled, onRevertCancellation = onRevertCancellation,
            onShare = onShare, centerFaceVertically = true)
    }) else null
    FlightDetailsSheetFrame(onClose = onClose, onBack = {
        if (expandedAction != null) { expandedAction = null; expandedActionBounds = null }
        else onClose()
    }, leadingHeaderAction = headerExportAction, trailingHeaderAction = headerShareAction,
        headerActionWidth = actionMetrics.toolbarWidth, headerActionHeight = actionMetrics.touchHeight) { contentScroll ->
        key(state.selectedFlightId) {
            BackHandler(enabled = expandedAction != null) { expandedAction = null; expandedActionBounds = null }
            var staffExpanded by rememberSaveable { mutableStateOf(false) }
            var servicesExpanded by rememberSaveable { mutableStateOf(false) }
            val isPerLanding = state.detail?.isPerLanding
                ?: state.items.firstOrNull { it.id == state.selectedFlightId }?.isPerLanding ?: false
            val sharedStationFlight = isPerLanding || state.detail?.isAdHocFlight == true ||
                state.items.any { it.id == state.selectedFlightId && (it.isAdHocFlight || it.isMyAdHocFlight) }
            val actions: @Composable (Boolean) -> Unit = { loading ->
                FlightRecordingActions(loading = loading, availableActions = availableActions, metrics = actionMetrics,
                    expandedAction = expandedAction?.takeIf { it in availableActions },
                    onExpandedActionChange = { expandedAction = it; expandedActionBounds = null },
                    onExpandedBoundsChange = { expandedActionBounds = it },
                    onOperations = onOperations, onCanceled = onCanceled, onRevertCancellation = onRevertCancellation)
            }
            Column(Modifier.fillMaxSize().onGloballyPositioned { contentOrigin = it.positionInWindow() }
                .pointerInput(expandedAction) {
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                        val actionAtDown = expandedAction
                        val outsideAction = actionAtDown != null && expandedActionBounds?.contains(down.position + contentOrigin) == false
                        var isTap = true
                        do {
                            // Observe after children; their clicks and scrolling stay intact.
                            val event = awaitPointerEvent(PointerEventPass.Final)
                            if (event.changes.size > 1 || event.changes.any {
                                (it.position - down.position).getDistance() > viewConfiguration.touchSlop
                            }) isTap = false
                        } while (event.changes.any { it.pressed })
                        if (isTap && outsideAction && expandedAction == actionAtDown) { expandedAction = null; expandedActionBounds = null }
                    }
                }.semantics { paneTitle = detailsTitle }) {
                Column(Modifier.fillMaxWidth().weight(1f).verticalScroll(contentScroll)
                    .padding(start = 12.dp, end = 12.dp, bottom = 20.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (state.invitationSent) {
                        InlineNotice(stringResource(R.string.flights_invite_sent))
                    }
                    when {
                        state.isLoadingDetail && state.detail == null -> FlightDetailsSkeleton(showPeople = !sharedStationFlight, metrics = actionMetrics, actions = { actions(true) })
                        state.detailError != null && state.detail == null -> ErrorState(message = state.detailError, onRetry = onRetry)
                        state.detail != null -> {
                            val flight = state.detail
                            val zone = stationTimeZone(flight.stationTimeZoneId)
                            if (flight.fromCache && (!state.isOnline || !state.isLoadingDetail)) {
                                InlineNotice(stringResource(R.string.flights_cached_detail))
                            }
                            FlightSheetGroup {
                                FlightIdentity(flight, reportStatus, listItem, loadCustomerLogo, metrics = actionMetrics, actions = { actions(false) })
                            }
                            FlightCreationNote(flight, zone)
                            FlightSheetGroup {
                                FlightSchedule(flight)
                                CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
                                    if (actuals != null) FlightActualSummary(actuals, zone)
                                    else {
                                        DetailDivider(Modifier.padding(vertical = 12.dp))
                                        Text(stringResource(R.string.flight_actual_details), style = MaterialTheme.typography.labelSmall,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                                        Text(stringResource(R.string.flight_sheet_no_actuals), Modifier.padding(top = 6.dp),
                                            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                }
                            }
                            FlightSheetCancellationTypes(flight, pendingCancellation)
                            FlightSheetWork(flight.id, workItems, zone)
                            FlightSheetReturnsToRamp(flight)
                            if (!flight.isPerLanding && !flight.isAdHocFlight) FlightSheetGroup {
                                DetailPeopleRow(
                                    title = stringResource(R.string.flights_planned_services), icon = Icons.Outlined.Layers,
                                    names = flight.plannedServices.map { it.name },
                                    emptyLabel = stringResource(R.string.flights_no_planned_services),
                                    expanded = servicesExpanded, onToggle = { servicesExpanded = !servicesExpanded },
                                )
                                DetailDivider()
                                DetailPeopleRow(
                                    title = stringResource(R.string.flights_assigned_staff), icon = Icons.Outlined.Group,
                                    names = flight.assignedEmployees.map { it.fullName },
                                    secondary = flight.assignedEmployees.map { it.employeeId },
                                    emptyLabel = stringResource(R.string.flights_no_assigned_staff),
                                    expanded = staffExpanded, onToggle = { staffExpanded = !staffExpanded },
                                )
                                if (!previewOnly && state.canInviteEmployees && !flight.isApprovalLocked) {
                                    DetailDivider()
                                    TextButton(onClick = onInvite, enabled = state.isOnline && !flight.fromCache && !state.isInviting && !state.isLoadingDetail,
                                        modifier = Modifier.fillMaxWidth(), colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.tertiary)) {
                                        Text(stringResource(R.string.flights_invite_employees), fontWeight = FontWeight.SemiBold)
                                    }
                                }
                            }
                            state.detailError?.let { error ->
                                InlineErrorBanner(message = error, onRetry = onRetry,
                                    modifier = Modifier.padding(top = 8.dp))
                            }
                            if (deletableFlight != null) {
                                TextButton(onClick = { deleteTarget = deletableFlight }, modifier = Modifier.fillMaxWidth(),
                                    shape = RoundedCornerShape(16.dp), colors = ButtonDefaults.textButtonColors(
                                        containerColor = MaterialTheme.colorScheme.surface, contentColor = MaterialTheme.colorScheme.error)) {
                                    Icon(Icons.Outlined.DeleteOutline, null, Modifier.size(20.dp))
                                    Spacer(Modifier.width(8.dp))
                                    Text(stringResource(if (flight.isFlight) R.string.flight_delete else R.string.non_flight_delete),
                                        fontWeight = FontWeight.SemiBold)
                                }
                            }
                        }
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

private data class FlightActionMetrics(
    val headingHeight: Dp,
    val expandedFaceHeight: Dp,
    val touchHeight: Dp,
    val slotWidth: Dp = 40.dp,
    val toolbarWidth: Dp = 128.dp,
    val collapsedFaceSize: Dp = 36.dp,
    val expandedFaceWidth: Dp = 128.dp,
    val iconSize: Dp = 20.dp,
)

@Composable
private fun flightActionMetrics(): FlightActionMetrics {
    val measurer = rememberTextMeasurer()
    val density = LocalDensity.current
    val labelHeight = measurer.measure(stringResource(R.string.flights_operate),
        style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold), maxLines = 1).size.height
    val headingHeight = measurer.measure("0", style = MaterialTheme.typography.headlineMedium.copy(fontWeight = FontWeight.Bold), maxLines = 1).size.height
    val heading = with(density) { headingHeight.toDp() }
    val face = maxOf(32.dp, with(density) { labelHeight.toDp() } + 8.dp)
    return FlightActionMetrics(heading, face, maxOf(48.dp, maxOf(36.dp, face) + 4.dp))
}

private enum class FlightRecordingAction { Cancel, Review, Revert, Share, Export, Operate }

/** First tap reveals one action; a second tap opens its existing flow. */
@Composable
private fun FlightRecordingActions(
    loading: Boolean,
    availableActions: List<FlightRecordingAction>,
    metrics: FlightActionMetrics,
    expandedAction: FlightRecordingAction?,
    onExpandedActionChange: (FlightRecordingAction?) -> Unit,
    onExpandedBoundsChange: (Rect) -> Unit,
    onOperations: () -> Unit,
    onCanceled: () -> Unit,
    onRevertCancellation: () -> Unit,
    onShare: () -> Unit = {},
    onExport: () -> Unit = {},
    centerFaceVertically: Boolean = false,
    alignStart: Boolean = false,
) {
    val style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold)
    val density = LocalDensity.current
    val measurer = rememberTextMeasurer()
    val collapsedWidth = metrics.slotWidth * availableActions.size
    // Slots stay mounted so each action expands continuously from its current position.
    val expansions = availableActions.map { action ->
        key(action) { animateFloatAsState(
            targetValue = if (expandedAction == action) 1f else 0f,
            animationSpec = spring(dampingRatio = 1f, stiffness = 400f),
            label = "${action.name} expansion",
        ).value }
    }
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        Box(Modifier.width(metrics.toolbarWidth).height(metrics.touchHeight)) {
            availableActions.forEachIndexed { index, action ->
                key(action) {
                    val expansion = expansions[index]
                    val expanded = expandedAction == action
                    val otherExpansion = expansions.filterIndexed { other, _ -> other != index }.maxOrNull() ?: 0f
                    val opacity = (1f - otherExpansion * 3f).coerceIn(0f, 1f)
                    val enabled = !loading && (expanded || expandedAction == null && opacity > 0.5f)
                    val buttonWidth = metrics.slotWidth + (metrics.toolbarWidth - metrics.slotWidth) * expansion
                    val faceWidth = metrics.collapsedFaceSize + (metrics.expandedFaceWidth - metrics.collapsedFaceSize) * expansion
                    val faceHeight = metrics.collapsedFaceSize + (metrics.expandedFaceHeight - metrics.collapsedFaceSize) * expansion
                    val accent = when {
                        expanded && action == FlightRecordingAction.Cancel -> AccentRed
                        expanded && (action == FlightRecordingAction.Share || action == FlightRecordingAction.Export) -> AccentBlue
                        else -> null
                    }
                    val fill = detailFill()
                    val containerColor = accent ?: fill
                    val contentColor = if (accent != null) Color.White else MaterialTheme.colorScheme.onSurface
                    val accessibleLabel = stringResource(when (action) {
                        FlightRecordingAction.Cancel -> R.string.flights_cancel_flight
                        FlightRecordingAction.Review -> R.string.cancellation_review
                        FlightRecordingAction.Revert -> R.string.cancellation_revert
                        FlightRecordingAction.Share -> R.string.flights_send
                        FlightRecordingAction.Export -> R.string.flight_wo_export
                        FlightRecordingAction.Operate -> R.string.flights_operate
                    })
                    val label = when (action) {
                        FlightRecordingAction.Revert -> stringResource(R.string.cancellation_revert_short)
                        FlightRecordingAction.Review -> stringResource(R.string.cancellation_review_short)
                        else -> accessibleLabel
                    }
                    val icon = when (action) {
                        FlightRecordingAction.Cancel -> Icons.Outlined.EventBusy
                        FlightRecordingAction.Review -> Icons.Outlined.Edit
                        FlightRecordingAction.Revert -> Icons.AutoMirrored.Outlined.Undo
                        FlightRecordingAction.Share -> Icons.Outlined.Share
                        FlightRecordingAction.Export -> Icons.Outlined.IosShare
                        FlightRecordingAction.Operate -> Icons.Outlined.Edit
                    }
                    val labelLimit = metrics.expandedFaceWidth - 16.dp - metrics.iconSize - 6.dp
                    val labelWidth = with(density) {
                        measurer.measure(label, style = style, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis,
                            constraints = Constraints(maxWidth = labelLimit.roundToPx().coerceAtLeast(0))).size.width.toDp()
                    }
                    val interactions = remember(action) { MutableInteractionSource() }
                    val collapsedOffset = metrics.slotWidth * index +
                        if (alignStart) 0.dp else metrics.toolbarWidth - collapsedWidth
                    Box(Modifier
                        .offset { IntOffset((collapsedOffset * (1f - expansion)).roundToPx(), 0) }
                        .width(buttonWidth).height(metrics.touchHeight)
                        .zIndex(if (expanded) 2f else if (expansion > 0f) 1f else 0f)
                        .graphicsLayer { alpha = opacity }
                        .onGloballyPositioned { if (expanded) onExpandedBoundsChange(it.boundsInWindow()) }
                        .clickable(enabled = enabled, role = Role.Button, interactionSource = interactions, indication = null) {
                            if (expanded) {
                                onExpandedActionChange(null)
                                when (action) {
                                    FlightRecordingAction.Cancel, FlightRecordingAction.Review -> onCanceled()
                                    FlightRecordingAction.Revert -> onRevertCancellation()
                                    FlightRecordingAction.Share -> onShare()
                                    FlightRecordingAction.Export -> onExport()
                                    FlightRecordingAction.Operate -> onOperations()
                                }
                            } else onExpandedActionChange(action)
                        }
                        .semantics { contentDescription = accessibleLabel }
                        .then(if (!enabled) Modifier.clearAndSetSemantics { } else Modifier)) {
                        // Align the painted edge, not an invisible touch-slot inset, with the sheet gutter.
                        Box(Modifier.width(faceWidth).height(faceHeight)
                            .align(if (alignStart) Alignment.CenterStart
                                else if (centerFaceVertically) Alignment.CenterEnd else Alignment.TopEnd)
                            .offset(y = if (centerFaceVertically) 0.dp else 2.dp)
                            .background(if (loading) fill else containerColor, CircleShape), contentAlignment = Alignment.Center) {
                            if (!loading) Row(Modifier.padding(horizontal = 8.dp).clearAndSetSemantics { },
                                verticalAlignment = Alignment.CenterVertically) {
                                Icon(icon, null, Modifier.size(metrics.iconSize), tint = contentColor)
                                Spacer(Modifier.width(6.dp * expansion))
                                Box(Modifier.width(labelWidth * expansion).clipToBounds().graphicsLayer { alpha = expansion }) {
                                    Text(label, Modifier.wrapContentWidth(Alignment.Start, unbounded = true).width(labelWidth),
                                        style = style, color = contentColor, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
                                }
                            }
                        }
                    }
                }
            }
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
private fun FlightIdentity(flight: FlightDetail, reportStatus: FlightCardReportStatus, listItem: FlightListItem?,
    loadCustomerLogo: (String) -> Flow<ByteArray?>, metrics: FlightActionMetrics, actions: @Composable () -> Unit) {
    val headingStyle = MaterialTheme.typography.headlineSmall.copy(fontSize = 22.sp, lineHeight = 26.sp,
        fontWeight = FontWeight.Bold, fontFeatureSettings = "tnum")
    val badgeStyle = flightReportBadgeTextStyle(compact = true)
    val typeDiameter = if (flight.isFlight) flightTypeBadgeDiameter() else 0.dp
    val flightNumber = flight.flightNumber.orEmpty().ifBlank { flight.customerIataCode?.takeIf { it.isNotBlank() }
        ?: if (!flight.isFlight) stringResource(R.string.flight_non_flight) else "—" }
    val badgeLabel = flightReportLabel(reportStatus)
    val density = LocalDensity.current
    val measurer = rememberTextMeasurer()
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        Column {
            BoxWithConstraints(Modifier.fillMaxWidth()) {
                val heading = measurer.measure(flightNumber, headingStyle, maxLines = 1, softWrap = false)
                val badge = measurer.measure(badgeLabel, badgeStyle, maxLines = 1, softWrap = false)
                val identityHeight = with(density) { maxOf(48.dp,
                    heading.size.height.toDp() + typeDiameter / 3 + 2.dp + badge.size.height.toDp() + 4.dp) }
                val iconWidth = if (reportStatus == FlightCardReportStatus.Conflict || reportStatus == FlightCardReportStatus.ReturnedToRamp) 13.dp else 0.dp
                val lockWidth = if (flight.isApprovalLocked) FlightApprovalLockWidth else 0.dp
                val copyWidth = with(density) { maxOf(heading.size.width.toDp() + typeDiameter - FlightTypeBadgeOverlap + lockWidth,
                    badge.size.width.toDp() + 12.dp + iconWidth) }
                val stacked = maxWidth < identityHeight + 10.dp + copyWidth + 8.dp + metrics.toolbarWidth
                Column {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.Top) {
                        CustomerLogo(flight.customerId, loadCustomerLogo, Modifier.size(identityHeight))
                        Column(Modifier.weight(1f).height(identityHeight), verticalArrangement = Arrangement.spacedBy(2.dp),
                            horizontalAlignment = Alignment.Start) {
                            FlightNumberWithTypeBadge(flightNumber, flight.isPerLanding, flight.isAdHocFlight,
                                headingStyle, Modifier.fillMaxWidth(), showApprovalLock = flight.isApprovalLocked, isFlight = flight.isFlight)
                            FlightReportBadge(reportStatus, compact = true)
                        }
                        if (!stacked) actions()
                    }
                    if (stacked) Box(Modifier.fillMaxWidth().padding(top = 4.dp), contentAlignment = Alignment.CenterEnd) { actions() }
                }
            }
            Text(flight.customerName, Modifier.fillMaxWidth().padding(top = 4.dp),
                style = MaterialTheme.typography.bodySmall.copy(fontWeight = FontWeight.Bold),
                maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (flight.isFlight || flight.aircraftTypeModel != null || flight.operationTypeName != null) Box(Modifier.padding(top = 2.dp)) {
                FlightAircraftOperationRow(flight.aircraftTypeModel, flight.operationTypeName.orEmpty(),
                    listItem?.latestReturnToRampSequence, listItem?.hasOpenReturnToRamp == true)
            }
        }
    }
}

@Composable
private fun FlightSchedule(flight: FlightDetail) {
    val labelStyle = MaterialTheme.typography.labelSmall
    val valueStyle = MaterialTheme.typography.titleLarge.copy(fontSize = 18.sp, lineHeight = 22.sp,
        fontWeight = FontWeight.Bold, fontFeatureSettings = "tnum")
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val timeGroupMaxWidth = maxWidth * .56f
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            FlightScheduleAircraft(flight, labelStyle, valueStyle, Modifier.weight(1f).alignBy(FirstBaseline))
            FlightScheduleTimeGroup(flight, labelStyle, valueStyle,
                Modifier.widthIn(max = timeGroupMaxWidth).alignBy(FirstBaseline), captionStyle = labelStyle)
        }
    }
}

@Composable
private fun FlightScheduleAircraft(flight: FlightDetail, labelStyle: TextStyle, valueStyle: TextStyle, modifier: Modifier = Modifier) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(stringResource(R.string.flights_schedule), style = labelStyle,
            color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
        if (flight.isFlight || flight.aircraftTypeModel != null) Text(flight.aircraftTypeModel?.takeIf { it.isNotBlank() } ?: stringResource(R.string.flights_card_aircraft_unavailable),
            style = valueStyle, maxLines = 2, overflow = TextOverflow.Ellipsis)
        Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.LocationOn, null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(14.dp))
            Text(flight.stationName.ifBlank { stringResource(R.string.flights_card_aircraft_unavailable) }, Modifier.weight(1f), style = labelStyle,
                color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 2, overflow = TextOverflow.Ellipsis)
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

@Composable
private fun DetailDivider(modifier: Modifier = Modifier) {
    HorizontalDivider(modifier, color = if (MaterialTheme.colorScheme.isDark)
        MaterialTheme.colorScheme.outlineVariant else Color(0xFFE7EBF0))
}

@Composable
private fun DetailPeopleRow(
    title: String,
    icon: ImageVector,
    names: List<String>,
    emptyLabel: String,
    expanded: Boolean,
    onToggle: () -> Unit,
    secondary: List<String> = emptyList(),
) {
    val action = stringResource(if (expanded) R.string.flights_hide_details else R.string.flights_show_details)
    val disclosureState = stringResource(if (expanded) R.string.flights_section_expanded else R.string.flights_section_collapsed)
    val expandedRotation = if (LocalLayoutDirection.current == LayoutDirection.Rtl) -90f else 90f
    val rotation by animateFloatAsState(if (expanded) expandedRotation else 0f, label = "Details disclosure")
    val disclosure = if (names.isNotEmpty()) Modifier.clickable(role = Role.Button, onClickLabel = action, onClick = onToggle)
        .semantics { stateDescription = disclosureState } else Modifier
    Column {
        Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).then(disclosure).padding(vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Icon(icon, null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(20.dp))
            Text(title, modifier = Modifier.weight(1f), style = MaterialTheme.typography.bodySmall,
                fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (names.isEmpty()) {
                Text(emptyLabel, modifier = Modifier.weight(1f), style = MaterialTheme.typography.bodySmall,
                    textAlign = TextAlign.End, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
            if (names.isNotEmpty()) {
                if (!expanded) InitialsAvatarStack(names, maxVisible = 3, avatarSize = 28.dp)
                Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.size(20.dp).graphicsLayer { rotationZ = rotation })
            }
        }
        AnimatedVisibility(visible = expanded && names.isNotEmpty()) {
            Column(Modifier.fillMaxWidth().padding(start = 30.dp, bottom = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                names.forEachIndexed { index, name ->
                    Row(Modifier.fillMaxWidth().heightIn(min = 40.dp), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Box(Modifier.clearAndSetSemantics { }) {
                            InitialsAvatarStack(listOf(name), avatarSize = 28.dp, colorOffset = index)
                        }
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(name, style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            secondary.getOrNull(index)?.takeIf { it.isNotBlank() }?.let {
                                Text(it, style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun FlightDetailsSkeleton(showPeople: Boolean, metrics: FlightActionMetrics, actions: @Composable () -> Unit) {
    Column(Modifier.fillMaxWidth().clearAndSetSemantics { progressBarRangeInfo = ProgressBarRangeInfo.Indeterminate },
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        FlightSheetGroup {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.Top) {
                SkeletonBlock(Modifier.size(48.dp))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    SkeletonBlock(Modifier.fillMaxWidth().height(24.dp))
                    SkeletonBlock(Modifier.width(72.dp).height(20.dp))
                }
                actions()
            }
            SkeletonBlock(Modifier.padding(top = 4.dp).fillMaxWidth(.65f).height(16.dp))
            SkeletonBlock(Modifier.padding(top = 2.dp).fillMaxWidth(.85f).height(16.dp))
        }
        FlightSheetGroup {
            repeat(2) { index ->
                if (index > 0) DetailDivider(Modifier.padding(vertical = 12.dp))
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        SkeletonBlock(Modifier.width(96.dp).height(12.dp))
                        SkeletonBlock(Modifier.fillMaxWidth(.8f).height(22.dp))
                        SkeletonBlock(Modifier.fillMaxWidth(.8f).height(14.dp))
                    }
                    Column(Modifier.width(120.dp), horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        SkeletonBlock(Modifier.fillMaxWidth().height(12.dp))
                        SkeletonBlock(Modifier.fillMaxWidth().height(22.dp))
                        SkeletonBlock(Modifier.width(96.dp).height(14.dp))
                    }
                }
            }
        }
        FlightSheetGroup {
            SkeletonBlock(Modifier.width(80.dp).height(20.dp))
            SkeletonBlock(Modifier.padding(top = 12.dp).fillMaxWidth(.7f).height(16.dp))
        }
        if (showPeople) FlightSheetGroup {
            repeat(2) { index ->
                if (index > 0) DetailDivider()
                Row(Modifier.fillMaxWidth().height(56.dp), horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    SkeletonBlock(Modifier.size(20.dp))
                    SkeletonBlock(Modifier.weight(1f).height(16.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy((-8).dp)) {
                        repeat(3) { Box(Modifier.size(28.dp).background(detailFill(), CircleShape)) }
                    }
                }
            }
        }
    }
}

@Composable
private fun SkeletonBlock(modifier: Modifier) {
    Box(modifier.background(detailFill(), RoundedCornerShape(6.dp)))
}
