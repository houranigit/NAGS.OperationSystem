package com.nags.operations.ui.flights

import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.scrollable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.BottomSheetScaffold
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SheetValue
import androidx.compose.material3.rememberBottomSheetScaffoldState
import androidx.compose.material3.rememberStandardBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.runtime.withFrameNanos
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChangeIgnoreConsumed
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.dismiss
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onSizeChanged
import kotlin.math.roundToInt
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.view.WindowCompat
import com.nags.operations.R
import com.nags.operations.ui.theme.isDark
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

private val LocalRevealSection = staticCompositionLocalOf<suspend () -> Unit> { {} }

/** Wait for the new rows to be measured, then expose the section in the scrollable sheet body. */
@Composable
internal fun Modifier.revealFlightSection(open: Boolean): Modifier {
    val requester = remember { BringIntoViewRequester() }
    val reveal = LocalRevealSection.current
    LaunchedEffect(open) {
        if (open) {
            withFrameNanos { }
            reveal()
            requester.bringIntoView()
        }
    }
    return bringIntoViewRequester(requester)
}

/** A modal frame with compact and expanded native sheet anchors. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun FlightDetailsSheetFrame(
    onClose: () -> Unit,
    onBack: () -> Unit,
    isFlight: Boolean,
    content: @Composable (scroll: ScrollState, expanded: Boolean, showReport: Boolean) -> Unit,
) {
    val headerDrag = remember { FlightSheetDragReversal() }
    // Native settling favors total displacement; veto a lower anchor after a deliberate reversal.
    val confirmSheetChange = remember(headerDrag) { { value: SheetValue -> headerDrag.allows(value) } }
    val sheetState = rememberStandardBottomSheetState(initialValue = SheetValue.PartiallyExpanded,
        confirmValueChange = confirmSheetChange, skipHiddenState = false)
    val scaffoldState = rememberBottomSheetScaffoldState(bottomSheetState = sheetState)
    val scroll = rememberScrollState()
    val scope = rememberCoroutineScope()
    val currentOnClose by rememberUpdatedState(onClose)
    var closeRequested by remember { mutableStateOf(false) }
    val closeOnce: () -> Unit = {
        if (!closeRequested) {
            closeRequested = true
            currentOnClose()
        }
    }
    val density = LocalDensity.current
    val expandedTopPx = with(density) { 24.dp.toPx() }
    val contentFlingBoundary = remember(scroll, sheetState, expandedTopPx) {
        object : NestedScrollConnection {
            override suspend fun onPostFling(consumed: Velocity, available: Velocity): Velocity {
                // A content fling stops with the first card visible. Only a further drag moves
                // the expanded sheet; drags that have already moved it keep native settling.
                val atExpandedAnchor = sheetState.requireOffset() <= expandedTopPx + 0.5f
                return if (available.y > 0f && scroll.value == 0 && atExpandedAnchor) {
                    Velocity(0f, available.y)
                } else Velocity.Zero
            }
        }
    }
    val isLight = !MaterialTheme.colorScheme.isDark
    val ground = MaterialTheme.colorScheme.surface
    val headerHeight = 28.dp
    val detailsTitle = stringResource(R.string.flights_details)
    val expanded = sheetState.targetValue == SheetValue.Expanded
    var sectionExpandedSheet by remember { mutableStateOf(false) }
    var collapseCount by remember { mutableIntStateOf(0) }
    val reveal: suspend () -> Unit = {
        if (isFlight && scroll.maxValue > 0 && sheetState.targetValue == SheetValue.PartiallyExpanded) {
            sectionExpandedSheet = true
            sheetState.expand()
        }
    }
    LaunchedEffect(sheetState, scroll) {
        var previous = sheetState.currentValue
        snapshotFlow { sheetState.currentValue }.collect { current ->
            if (previous == SheetValue.Expanded && current == SheetValue.PartiallyExpanded) {
                sectionExpandedSheet = false
                collapseCount++
                scroll.scrollTo(0)
            }
            previous = current
        }
    }
    val toggleLabel = stringResource(if (expanded) R.string.flight_sheet_collapse else R.string.flight_sheet_expand)
    val stateLabel = stringResource(if (expanded) R.string.flights_section_expanded else R.string.flights_section_collapsed)
    val closeLabel = stringResource(R.string.flight_sheet_close)
    val toggleSheet: () -> Unit = {
        headerDrag.clear()
        scope.launch {
            if (sheetState.targetValue == SheetValue.Expanded) sheetState.partialExpand() else sheetState.expand()
        }
    }

    Dialog(
        onDismissRequest = onBack,
        properties = DialogProperties(
            dismissOnClickOutside = false,
            usePlatformDefaultWidth = false,
            decorFitsSystemWindows = false,
        ),
    ) {
        val view = LocalView.current
        val window = (view.parent as? DialogWindowProvider)?.window
        LaunchedEffect(sheetState, window) {
            snapshotFlow { sheetState.currentValue == SheetValue.Hidden && !sheetState.isAnimationRunning }.first { it }
            // The native sheet already animated offscreen; remove its modal window too.
            window?.setWindowAnimations(0)
            window?.setDimAmount(0f)
            closeOnce()
        }
        DisposableEffect(window, isLight) {
            window?.setWindowAnimations(R.style.Animation_OperationsFlightSheet)
            window?.setDimAmount(0.28f)
            window?.let { WindowCompat.getInsetsController(it, view).isAppearanceLightStatusBars = isLight }
            onDispose { }
        }
        BoxWithConstraints(
            Modifier.fillMaxSize().windowInsetsPadding(
                WindowInsets.safeDrawing.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal),
            ),
        ) {
            val expandedHeight = (maxHeight - 24.dp).coerceAtLeast(0.dp)
            val maximumPeek = (maxHeight * 0.82f).coerceAtMost(expandedHeight)
            var naturalHeight by remember(maxHeight, maxWidth) { mutableStateOf(maximumPeek) }
            val peekHeight = naturalHeight.coerceIn(minOf(maximumPeek, 180.dp), maximumPeek)
            val fullHeight = maxHeight
            val canExpand = isFlight || naturalHeight >= maximumPeek
            BottomSheetScaffold(
                scaffoldState = scaffoldState,
                sheetPeekHeight = peekHeight,
                sheetShape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
                sheetContainerColor = ground,
                sheetContentColor = MaterialTheme.colorScheme.onSurface,
                sheetTonalElevation = 0.dp,
                sheetShadowElevation = 0.dp,
                sheetDragHandle = null,
                containerColor = Color.Transparent,
                sheetContent = {
                    Column(
                        Modifier.fillMaxWidth().heightIn(max = expandedHeight)
                            // Keep the footer at the visible bottom, even between the native anchors.
                            .layout { measurable, constraints ->
                                val offset = runCatching { sheetState.requireOffset() }.getOrNull()
                                val visible = offset?.let { fullHeight.roundToPx() - it.roundToInt() }
                                    ?.coerceIn(maximumPeek.roundToPx(), constraints.maxHeight)
                                    ?: maximumPeek.roundToPx()
                                val child = measurable.measure(constraints.copy(minHeight = 0, maxHeight = visible))
                                // A short work order needs only one visible anchor.
                                val sheetHeight = if (isFlight || child.height >= maximumPeek.roundToPx()) constraints.maxHeight
                                    else child.height.coerceIn(constraints.minHeight, constraints.maxHeight)
                                layout(child.width, sheetHeight) { child.place(0, 0) }
                            }
                            .onSizeChanged { measured -> naturalHeight = with(density) { measured.height.toDp() } }
                            .nestedScroll(contentFlingBoundary)
                            .pointerInput(sheetState, headerDrag, headerHeight) {
                                try {
                                    awaitEachGesture {
                                        val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                                        if (down.position.y in 0f..headerHeight.toPx()) {
                                            headerDrag.start(sheetState.currentValue == SheetValue.Expanded, viewConfiguration.touchSlop)
                                        } else headerDrag.clear()
                                        do {
                                            // Observe without consuming: native drag/nested scroll still owns movement.
                                            val event = awaitPointerEvent(PointerEventPass.Initial)
                                            if (event.changes.size != 1) headerDrag.clear()
                                            else event.changes.firstOrNull { it.id == down.id }?.let {
                                                headerDrag.move(it.positionChangeIgnoreConsumed().y)
                                            }
                                        } while (event.changes.any { it.pressed })
                                        // Keep the release intent until native settling confirms its target.
                                    }
                                } finally {
                                    headerDrag.clear()
                                }
                            }
                            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Bottom))
                            .semantics { paneTitle = detailsTitle },
                    ) {
                        // Drive the same content state from the stationary chrome so a downward
                        // drag reaches the content's top before native nested scroll moves the sheet.
                        CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
                            Box(
                                Modifier.fillMaxWidth().height(headerHeight)
                                    .scrollable(scroll, Orientation.Vertical, reverseDirection = true),
                            ) {
                                Box(
                                    Modifier.fillMaxSize()
                                        .clickable(
                                            role = Role.Button,
                                            onClickLabel = toggleLabel,
                                            interactionSource = remember { MutableInteractionSource() },
                                            indication = null,
                                            enabled = canExpand,
                                            onClick = toggleSheet,
                                        )
                                        .semantics {
                                            if (canExpand) {
                                                contentDescription = toggleLabel
                                                stateDescription = stateLabel
                                                if (expanded) collapse(toggleLabel) { toggleSheet(); true }
                                                else expand(toggleLabel) { toggleSheet(); true }
                                            }
                                            dismiss(closeLabel) {
                                                headerDrag.clear()
                                                scope.launch { sheetState.hide() }
                                                true
                                            }
                                        },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Box(Modifier.size(width = 34.dp, height = 4.dp)
                                        .background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.2f), CircleShape))
                                }
                            }
                        }
                        Box(Modifier.weight(1f, fill = expanded).fillMaxWidth()) {
                            CompositionLocalProvider(LocalRevealSection provides reveal) {
                                // Close nested disclosures together when the user returns to compact height.
                                key(collapseCount) { content(scroll, expanded, expanded && !sectionExpandedSheet) }
                            }
                        }
                    }
                },
            ) {
                // The sheet Surface blocks taps from falling through to this background sibling.
                Box(Modifier.fillMaxSize().clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = null,
                    role = Role.Button,
                    onClickLabel = closeLabel,
                    onClick = closeOnce,
                ).semantics { contentDescription = closeLabel })
            }
        }
    }
}
