package com.nags.operations.ui.flights

import androidx.compose.animation.Crossfade
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.ui.platform.LocalWindowInfo
import java.time.LocalDate
import com.nags.operations.data.parseFlightInstant
import com.nags.operations.ui.util.stationTimeZone
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.border
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Flight
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LocalRippleConfiguration
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RippleConfiguration
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.AbsoluteAlignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalLocale
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.SoftwareKeyboardController
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.error
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.text
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.view.WindowCompat
import com.nags.operations.R
import com.nags.operations.data.FlightDetail
import com.nags.operations.ui.components.CustomerLogo
import com.nags.operations.ui.theme.isDark
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.roundToInt

internal val FlightFormGround: Color
    @Composable
    get() = if (MaterialTheme.colorScheme.isDark) MaterialTheme.colorScheme.background else Color(0xFFF2F2F7)
internal val FlightFormGroupColor: Color
    @Composable get() = if (MaterialTheme.colorScheme.isDark) Color(0xFF292E37) else Color(0xFFF4F5F7)
internal val FlightFormPillColor: Color
    @Composable get() = if (MaterialTheme.colorScheme.isDark) Color(0xFF3A414C) else Color(0xFFE6E8EC)
private val LocalFormStation = staticCompositionLocalOf<String?> { null }
internal val FlightFormGreen = Color(0xFF34C759)
internal val LocalFlightFormCompact = staticCompositionLocalOf { false }

/** Used only while work is in progress; honor the system animation setting. */
@Composable
internal fun Modifier.flightFormRotating(active: Boolean): Modifier {
    val motionScale = rememberCoroutineScope().coroutineContext[MotionDurationScale]
    if (!active || motionScale?.scaleFactor == 0f) return this
    val rotation = rememberInfiniteTransition(label = "Flight form progress").animateFloat(
        initialValue = 0f, targetValue = 360f,
        animationSpec = infiniteRepeatable(tween(1000, easing = LinearEasing)), label = "Progress rotation")
    return graphicsLayer { rotationZ = rotation.value }
}

/** Shared entry chrome; each recording form owns its save behavior. */
@Composable
internal fun FlightRecordingFormScaffold(
    flight: FlightDetail,
    title: String,
    saveDescription: String,
    loadCustomerLogo: (String) -> Flow<ByteArray?>,
    onRequestClose: () -> Unit,
    saveEnabled: Boolean = false,
    saveLoading: Boolean = false,
    onSave: () -> Unit = {},
    identityDetails: @Composable () -> Unit = {},
    progressStatus: FlightProgressStatus? = null,
    identityContent: @Composable ((onTitlePositioned: (Float, Int) -> Unit) -> Unit)? = null,
    compact: Boolean = false,
    validationState: FlightFormValidationState? = null,
    navigationIcon: ImageVector = Icons.Outlined.Close,
    navigationDescription: String? = null,
    headerTitle: String? = null,
    planning: Boolean = false,
    savedMessage: String? = null,
    review: FlightReviewBar? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val ground = colors.surface
    val narrow = LocalWindowInfo.current.containerSize.width <= with(LocalDensity.current) { 354.dp.roundToPx() }
    val inset = if (narrow) 10.dp else 15.dp
    val locale = LocalLocale.current.platformLocale
    val date = remember(flight.scheduledArrivalUtc, flight.scheduledLocalDate, flight.stationTimeZoneId, locale) {
        val localDay = runCatching {
            parseFlightInstant(flight.scheduledArrivalUtc).atZone(stationTimeZone(flight.stationTimeZoneId)).toLocalDate()
        }.getOrNull() ?: flight.scheduledLocalDate?.let { runCatching { LocalDate.parse(it) }.getOrNull() }
        localDay?.format(DateTimeFormatter.ofPattern("d MMM yyyy", locale))
    }
    val stationTime = stringResource(R.string.form_station_time)
    val subtitle = if (review != null) listOfNotNull(flight.flightNumber, flight.stationIata,
        date?.substringBeforeLast(" ") ?: stationTime).filter(String::isNotBlank).joinToString(" · ")
    else listOfNotNull(if (headerTitle != null) flight.flightNumber ?: flight.stationIata else flight.stationIata,
        if (planning) stationTime else date ?: stationTime).filter(String::isNotBlank).joinToString(" · ")
    Dialog(onDismissRequest = onRequestClose,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        val view = LocalView.current
        val window = (view.parent as? DialogWindowProvider)?.window
        SideEffect {
            // Let the window own both directions, so confirmed close keeps its native exit animation.
            // The dedicated dialog window is disposed with this form; no activity window is modified.
            window?.setWindowAnimations(R.style.Animation_OperationsFlightForm)
            window?.setDimAmount(0.28f)
            window?.let {
                WindowCompat.getInsetsController(it, view).isAppearanceLightStatusBars = !colors.isDark
            }
        }
        val focus = LocalFocusManager.current
        val keyboard = LocalSoftwareKeyboardController.current
        val editor = remember { FlightFormFocusedEditor() }
        val scroll = rememberScrollState()
        val density = LocalDensity.current
        var headerHeight by remember { mutableIntStateOf(with(density) { 66.dp.roundToPx() }) }
        var footerHeight by remember { mutableIntStateOf(0) }
        val showFooter = review != null && !review.hideAction
        var discardSaved by rememberSaveable { mutableStateOf(false) }
        var viewportTop by remember { mutableFloatStateOf(0f) }
        var titleTop by remember(flight.id) { mutableFloatStateOf(Float.MAX_VALUE) }
        var titleHeight by remember { mutableIntStateOf(1) }
        val showNumber by remember(flight.id, planning, density) {
            derivedStateOf {
                val threshold = with(density) { if (planning) 185.dp.toPx() else 64.dp.toPx() }
                scroll.value > if (planning) threshold else minOf(threshold, titleTop + titleHeight - headerHeight)
            }
        }
        DisposableEffect(validationState, scroll, density) {
            val navigate: suspend (Float, () -> Unit) -> Unit = { targetTop, onArriving ->
                val gap = with(density) { 12.dp.toPx() }
                val destination = (scroll.value + targetTop - viewportTop - headerHeight - gap)
                    .roundToInt().coerceIn(0, scroll.maxValue)
                coroutineScope {
                    // Start feedback during the spring's final settling, when the card has arrived visually.
                    val arrival = launch {
                        snapshotFlow { scroll.value }.first { abs(it - destination) <= gap }
                        onArriving()
                    }
                    try {
                        scroll.animateScrollTo(destination)
                        onArriving()
                    } finally {
                        arrival.cancel()
                    }
                }
            }
            validationState?.navigateToWindowTop = navigate
            onDispose {
                validationState?.let { if (it.navigateToWindowTop === navigate) it.navigateToWindowTop = null }
            }
        }
        SideEffect {
            validationState?.topInsetPx = headerHeight.toFloat()
            validationState?.navigationHeadPx = with(density) { 48.dp.toPx() }
        }
        val typography = if (compact) MaterialTheme.typography.copy(
            bodyMedium = MaterialTheme.typography.bodyMedium.copy(fontSize = if (narrow) 13.sp else 14.sp, lineHeight = 20.sp, letterSpacing = (-0.12).sp),
            bodySmall = MaterialTheme.typography.bodySmall.copy(fontSize = 12.sp, lineHeight = 16.sp),
        ) else MaterialTheme.typography
        MaterialTheme(typography = typography) {
        CompositionLocalProvider(LocalFlightFormFocusedEditor provides editor, LocalFlightFormCompact provides compact,
            LocalFlightFormValidationState provides validationState, LocalFormStation provides flight.stationIata) {
            Surface(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top))
                .onGloballyPositioned { editor.origin = it.positionInWindow() }
                .pointerInput(editor, focus, keyboard) {
                    // Observe the release after child controls process it, without consuming their input.
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                        var isTap = true
                        var release = down.position
                        do {
                            val event = awaitPointerEvent(PointerEventPass.Final)
                            if (event.changes.size > 1 || event.changes.any {
                                (it.position - down.position).getDistance() > viewConfiguration.touchSlop
                            }) isTap = false
                            event.changes.firstOrNull { it.id == down.id }?.let { release = it.position }
                        } while (event.changes.any { it.pressed })
                        val bounds = editor.bounds
                        if (isTap && bounds != null && !bounds.contains(release + editor.origin)) {
                            focus.clearFocus()
                            keyboard?.hide()
                        }
                    }
                }, color = ground, shape = RoundedCornerShape(topStart = 27.dp, topEnd = 27.dp)) {
                Box(Modifier.fillMaxSize().imePadding().semantics { paneTitle = title }) {
                    Column(Modifier.fillMaxSize().onGloballyPositioned { viewportTop = it.positionInWindow().y }
                        .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Bottom))
                        .padding(bottom = if (showFooter) with(density) { footerHeight.toDp() } else 0.dp)
                        .verticalScroll(scroll), horizontalAlignment = Alignment.CenterHorizontally) {
                        Column(Modifier.widthIn(max = 600.dp).fillMaxWidth()
                            .padding(start = inset, end = inset, top = with(density) { headerHeight.toDp() } + 7.dp,
                                bottom = if (showFooter) 22.dp else 52.dp),
                            verticalArrangement = Arrangement.spacedBy(9.dp)) {
                            val onTitlePositioned: (Float, Int) -> Unit = { top, height ->
                                titleTop = top - viewportTop + scroll.value
                                titleHeight = height
                            }
                            if (review == null || planning) {
                                if (identityContent != null) identityContent(onTitlePositioned)
                                else FlightRecordingIdentity(flight, loadCustomerLogo, progressStatus ?: flight.progressStatus(),
                                    onTitlePositioned = onTitlePositioned, details = identityDetails)
                            }
                            content()
                        }
                    }
                    Box(Modifier.fillMaxWidth().align(Alignment.TopCenter).onSizeChanged { headerHeight = it.height }.clipToBounds()) {
                        // Keep the header legible while the form scrolls under it, including on older devices.
                        Box(Modifier.matchParentSize().pointerInput(Unit) {}.drawBehind {
                            val progress = (scroll.value / 16.dp.toPx()).coerceIn(0f, 1f)
                            drawRect(ground)
                            drawLine(colors.outlineVariant.copy(alpha = progress), Offset(0f, size.height - 0.5f),
                                Offset(size.width, size.height - 0.5f))
                        })
                        Row(Modifier.windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal))
                            .widthIn(max = 640.dp).fillMaxWidth().align(Alignment.TopCenter).padding(horizontal = inset - 2.dp, vertical = 9.dp),
                            verticalAlignment = Alignment.CenterVertically) {
                            FlightFormHeaderButton(if (review != null) Icons.AutoMirrored.Filled.ArrowBack else navigationIcon,
                                if (review != null) stringResource(R.string.account_back) else navigationDescription ?: stringResource(R.string.flights_cancel),
                                onClick = { focus.clearFocus(); keyboard?.hide(); onRequestClose() })
                            val number = flight.flightNumber?.trim()?.takeIf { showNumber && it.isNotEmpty() }
                            Column(Modifier.weight(1f).padding(horizontal = 4.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                                Crossfade(review?.title ?: headerTitle ?: number ?: title, animationSpec = tween(180), label = "Form title") { text ->
                                    Text(text, Modifier.fillMaxWidth().semantics { heading() }, fontSize = if (narrow) 16.sp else 17.sp,
                                        lineHeight = 22.sp, letterSpacing = (-0.35).sp, fontWeight = FontWeight.SemiBold,
                                        textAlign = TextAlign.Center, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                }
                                Text(subtitle, fontSize = if (narrow) 11.sp else 12.sp, lineHeight = 17.sp,
                                    color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                            if (review?.onDiscard != null) {
                                IconButton(enabled = !saveLoading, modifier = Modifier.size(48.dp), onClick = {
                                    focus.clearFocus(); keyboard?.hide(); discardSaved = true
                                }) {
                                    Box(Modifier.size(44.dp).background(FlightFormGroupColor, CircleShape), contentAlignment = Alignment.Center) {
                                        Icon(Icons.Outlined.DeleteOutline, stringResource(R.string.review_discard),
                                            Modifier.size(20.dp), tint = if (saveLoading) colors.onSurfaceVariant else ReviewTone.Danger.tint())
                                    }
                                }
                            } else if (review != null) Box(Modifier.size(48.dp))
                            else FlightFormHeaderButton(if (saveLoading) Icons.Outlined.Sync else Icons.Filled.Check,
                                if (saveLoading) stringResource(R.string.arrival_saving) else saveDescription,
                                enabled = saveEnabled && !saveLoading, active = saveEnabled || saveLoading, loading = saveLoading,
                                onClick = { focus.clearFocus(); keyboard?.hide(); onSave() })
                        }
                    }
                    if (review != null && showFooter) {
                        Box(Modifier.align(Alignment.BottomCenter)
                            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Bottom))
                            .onSizeChanged { footerHeight = it.height }) {
                            ReviewFooter(review, saveEnabled, saveLoading) { focus.clearFocus(); keyboard?.hide(); onSave() }
                        }
                    }
                    if (discardSaved && review?.onDiscard != null) {
                        ReviewConfirmation(stringResource(R.string.review_discard_title),
                            review.discardMessage ?: stringResource(R.string.review_discard_hint),
                            stringResource(R.string.flight_review_discard),
                            onConfirm = { discardSaved = false; if (!saveLoading) review.onDiscard.invoke() },
                            onDismiss = { discardSaved = false }, destructive = true,
                            subject = listOfNotNull(flight.flightNumber, review.title).joinToString(" · "))
                    }
                    if (savedMessage != null) {
                        Surface(Modifier.align(Alignment.BottomCenter)
                            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Bottom))
                            .padding(horizontal = 16.dp, vertical = 24.dp).semantics { liveRegion = LiveRegionMode.Polite },
                            shape = RoundedCornerShape(30.dp), color = colors.onSurface, shadowElevation = 4.dp) {
                            Text(savedMessage, Modifier.padding(horizontal = 17.dp, vertical = 12.dp),
                                color = colors.surface, fontSize = 13.sp, lineHeight = 17.sp, textAlign = TextAlign.Center)
                        }
                    }
                }
            }
        }
        }
    }
}

/** Compact circular controls with restrained elevation. */
@Composable
private fun FlightFormHeaderButton(icon: ImageVector, description: String, enabled: Boolean = true,
    active: Boolean = false, loading: Boolean = false, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val face = when {
        active -> if (colors.isDark) Color(0xFF5ACD99) else Color(0xFF16965E)
        enabled -> colors.surface
        else -> FlightFormPillColor
    }
    IconButton(onClick = onClick, enabled = enabled, modifier = Modifier.size(48.dp)) {
        Box(Modifier.size(44.dp)
            .shadow(if (enabled) 1.5.dp else 0.dp, CircleShape, ambientColor = Color.Black.copy(alpha = 0.08f),
                spotColor = Color.Black.copy(alpha = 0.1f))
            .background(face, CircleShape)
            .then(if (enabled && !active) Modifier.border(0.7.dp, colors.outlineVariant, CircleShape) else Modifier),
            contentAlignment = Alignment.Center) {
            Icon(icon, description, Modifier.size(24.dp).flightFormRotating(loading),
                tint = when {
                    active -> if (colors.isDark) Color(0xFF0A3524) else Color.White
                    enabled -> colors.onSurface
                    else -> colors.onSurfaceVariant
                })
        }
    }
}

/** Flight identity and schedule share aligned labels and values in the card's top row. */
@Composable
private fun FlightRecordingIdentity(flight: FlightDetail, loadCustomerLogo: (String) -> Flow<ByteArray?>,
    progressStatus: FlightProgressStatus, onTitlePositioned: (Float, Int) -> Unit, details: @Composable () -> Unit) {
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        Surface(Modifier.fillMaxWidth(), color = MaterialTheme.colorScheme.surface, shape = RoundedCornerShape(28.dp)) {
            Column(Modifier.padding(16.dp)) {
                BoxWithConstraints(Modifier.fillMaxWidth()) {
                    val density = LocalDensity.current
                    val labelStyle = MaterialTheme.typography.labelSmall
                    val valueStyle = MaterialTheme.typography.titleLarge.copy(fontSize = 18.sp, lineHeight = 22.sp,
                        fontWeight = FontWeight.Bold, fontFeatureSettings = "tnum")
                    var scheduleHeight by remember { mutableIntStateOf(0) }
                    val logoSize = with(density) { if (scheduleHeight > 0) scheduleHeight.toDp() else 60.dp }
                    val stackSchedule = maxWidth < 76.dp + 210.dp * density.fontScale
                    val logo: @Composable () -> Unit = {
                        CustomerLogo(flight.customerId, loadCustomerLogo,
                            Modifier.size(logoSize).border(1.dp,
                                if (MaterialTheme.colorScheme.isDark) MaterialTheme.colorScheme.outlineVariant else Color(0xFFD1D1D6),
                                RoundedCornerShape(10.dp)).padding(5.dp))
                    }
                    val number: @Composable (Modifier) -> Unit = { modifier ->
                        // The aircraft caption shares the date's third line and the logo's bottom edge.
                        Column(modifier.height(logoSize), verticalArrangement = Arrangement.SpaceBetween) {
                            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                Text(stringResource(R.string.flight_form_flt), style = labelStyle,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Text(flight.flightNumber ?: if (flight.isFlight) "—" else stringResource(R.string.flight_non_flight), Modifier.onGloballyPositioned {
                                    onTitlePositioned(it.positionInWindow().y, it.size.height)
                                }.semantics { heading() }, style = valueStyle,
                                    maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
                            }
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp),
                                verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Outlined.Flight, null, Modifier.size(14.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                                Text(flight.aircraftTypeModel?.takeIf { it.isNotBlank() }
                                    ?: stringResource(R.string.flights_card_aircraft_unavailable), Modifier.weight(1f),
                                    style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Medium,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }
                    val schedule: @Composable () -> Unit = {
                        FlightScheduleTimeGroup(flight, labelStyle, valueStyle,
                            Modifier.onSizeChanged { scheduleHeight = it.height })
                    }
                    if (stackSchedule) Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp),
                            verticalAlignment = Alignment.Top) {
                            logo()
                            number(Modifier.weight(1f))
                        }
                        Box(Modifier.align(Alignment.End)) { schedule() }
                    } else Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp),
                        verticalAlignment = Alignment.Top) {
                        logo()
                        number(Modifier.weight(1f))
                        schedule()
                    }
                }
                HorizontalDivider(Modifier.padding(vertical = 10.dp), thickness = 0.5.dp,
                    color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.06f))
                FlightOperationStatusRow(flight.operationTypeName.orEmpty(), progressStatus)
                details()
            }
        }
    }
}

/** Field rows retain touch feedback; nested buttons keep the app's press-free configuration. */
@Composable
internal fun FlightFormFieldSurface(onClick: () -> Unit, enabled: Boolean, modifier: Modifier,
    content: @Composable () -> Unit) {
    CompositionLocalProvider(LocalRippleConfiguration provides RippleConfiguration()) {
        Surface(onClick = onClick, enabled = enabled, color = Color.Transparent, contentColor = MaterialTheme.colorScheme.onSurface, modifier = modifier) {
            CompositionLocalProvider(LocalRippleConfiguration provides null, content = content)
        }
    }
}

@Composable
internal fun FlightFormDateTimeField(value: String, label: String, description: String, enabled: Boolean = true,
    errorMessage: String? = null, placeholder: String = stringResource(R.string.work_form_set_time),
    leadingPadding: Dp = 14.dp, leadingContent: (@Composable () -> Unit)? = null,
    leadingIcon: ImageVector? = null, hint: String? = null, onClick: () -> Unit) {
    val locale = LocalLocale.current.platformLocale
    val dateTime = remember(value) { value.takeIf { it.isNotBlank() }?.let(LocalDateTime::parse) }
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val colors = MaterialTheme.colorScheme
    FlightFormValidation(errorMessage, registerError = enabled) {
        FlightFormFieldSurface(onClick = { focus.clearFocus(); keyboard?.hide(); onClick() }, enabled = enabled,
            modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).flightFormValidationFocus(enabled)
                .semantics { contentDescription = description }) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                leadingContent?.invoke()
                BoxWithConstraints(Modifier.weight(1f).alpha(if (enabled) 1f else 0.45f)
                    .padding(start = leadingPadding, end = 14.dp, top = 6.dp, bottom = 6.dp)) {
                    val small = maxWidth < 292.dp * LocalDensity.current.fontScale
                    val pillWidth = maxWidth * 0.68f
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        if (leadingIcon != null) Icon(leadingIcon, null, Modifier.padding(end = 8.dp).size(17.dp),
                            tint = colors.onSurfaceVariant)
                        Column(Modifier.weight(1f).padding(end = 5.dp)) {
                            Text(label, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                            if (!hint.isNullOrBlank()) Text(hint, fontSize = 11.5.sp, lineHeight = 15.sp, color = colors.onSurfaceVariant)
                        }
                        Row(Modifier.widthIn(max = pillWidth), horizontalArrangement = Arrangement.spacedBy(5.dp),
                            verticalAlignment = Alignment.CenterVertically) {
                            if (dateTime == null) FormTimePill(placeholder, small)
                            else {
                                FormTimePill(dateTime.format(DateTimeFormatter.ofPattern("d MMM yyyy", locale)), small,
                                    Modifier.weight(1f, fill = false))
                                FormTimePill(dateTime.format(DateTimeFormatter.ofPattern("HH:mm", locale)), small)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun FormTimePill(value: String, small: Boolean, modifier: Modifier = Modifier) {
    Box(modifier.background(FlightFormPillColor, RoundedCornerShape(8.dp)).heightIn(min = 30.dp)
        .padding(horizontal = if (small) 6.dp else 8.dp, vertical = 3.dp), contentAlignment = Alignment.Center) {
        Text(value, fontSize = if (small) 12.5.sp else 13.5.sp, lineHeight = 17.sp,
            fontWeight = FontWeight.Medium, letterSpacing = (-0.18).sp)
    }
}

/** A small type adjustment precedes ellipsis; system font scaling still applies. */
@Composable
internal fun FlightFormValueText(value: String, modifier: Modifier = Modifier, isPlaceholder: Boolean = false) {
    val style = MaterialTheme.typography.bodyMedium
    Text(value, modifier, style = style, textAlign = TextAlign.Right,
        autoSize = TextAutoSize.StepBased(minFontSize = style.fontSize * 0.9f, maxFontSize = style.fontSize, stepSize = 0.5.sp),
        fontWeight = if (isPlaceholder) FontWeight.Normal else FontWeight.Medium,
        color = if (isPlaceholder) MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.8f) else MaterialTheme.colorScheme.onSurface,
        maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
}

@Composable
internal fun FlightFormFieldGroup(content: @Composable () -> Unit) {
    // Keep labels on the left and entered values on the physical right in both locales.
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp))
            .background(FlightFormGroupColor)) { content() }
    }
}

@Composable
internal fun FlightFormDivider() {
    HorizontalDivider(Modifier.padding(start = 14.dp), thickness = 0.5.dp, color =
        if (MaterialTheme.colorScheme.isDark) Color(0xFF404650) else Color(0xFFDCDFE4))
}

@Composable
internal fun FlightFormChoiceRow(label: String, value: String, description: String, isPlaceholder: Boolean = false,
    leadingPadding: Dp = 14.dp, enabled: Boolean = true, errorMessage: String? = null, onClick: () -> Unit) {
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    FlightFormValidation(errorMessage, registerError = enabled) {
        FlightFormFieldSurface(onClick = { focus.clearFocus(); keyboard?.hide(); onClick() }, enabled = enabled,
            modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).flightFormValidationFocus(enabled)
                .semantics { contentDescription = description }) {
            // Selected names also identify the entry when their picker is read-only.
            val contentAlpha = if (enabled || (label.isBlank() && !isPlaceholder)) 1f else 0.45f
            BoxWithConstraints(Modifier.fillMaxWidth().alpha(contentAlpha).padding(start = leadingPadding, end = 14.dp, top = 6.dp, bottom = 6.dp), contentAlignment = Alignment.Center) {
                val labelMaxWidth = maxWidth * 0.45f
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (label.isBlank()) Text(value, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium,
                        fontWeight = if (isPlaceholder) FontWeight.Normal else FontWeight.SemiBold,
                        color = if (isPlaceholder) MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.8f) else MaterialTheme.colorScheme.onSurface,
                        maxLines = 3, overflow = TextOverflow.Ellipsis)
                    else {
                        Text(label, Modifier.widthIn(max = labelMaxWidth), style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                        FlightFormValueText(value, Modifier.weight(1f), isPlaceholder)
                    }
                    if (enabled) Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
    }
}

@Composable
internal fun FlightFormTextRow(label: String, value: String, onChange: (String) -> Unit, placeholder: String,
    keyboardOptions: KeyboardOptions = KeyboardOptions(imeAction = ImeAction.Next), enabled: Boolean = true, errorMessage: String? = null) {
    FlightFormValidation(errorMessage, registerError = enabled) {
        BoxWithConstraints(Modifier.fillMaxWidth().alpha(if (enabled) 1f else 0.45f).heightIn(min = 48.dp).padding(horizontal = 14.dp)) {
            val labelMaxWidth = maxWidth * 0.45f
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(label, Modifier.widthIn(max = labelMaxWidth), style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
                FlightFormTextInput(value, onChange, placeholder.ifBlank { stringResource(R.string.arrival_optional) }, label, Modifier.weight(1f), keyboardOptions = keyboardOptions, enabled = enabled)
            }
        }
    }
}

/** Keep each failure attached to its own row, including rows inside a shared group. */
@Composable
internal fun FlightFormValidation(message: String?, modifier: Modifier = Modifier, registerError: Boolean = true,
    content: @Composable () -> Unit) {
    FlightFormValidationTarget(message, registerError, modifier) { targetModifier ->
        Column(targetModifier.fillMaxWidth()) {
            val outline = if (message == null) Modifier else Modifier
                .border(0.75.dp, MaterialTheme.colorScheme.error.copy(alpha = 0.2f), RoundedCornerShape(10.dp))
                .semantics { error(message) }
            Box(Modifier.fillMaxWidth().then(outline)) { content() }
            if (message != null) Text(message, Modifier.padding(start = 14.dp, end = 14.dp, top = 2.dp, bottom = 6.dp),
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
        }
    }
}

@Composable
internal fun FlightFormTextInput(value: String, onChange: (String) -> Unit, placeholder: String, label: String,
    modifier: Modifier = Modifier, multiline: Boolean = false, textAlign: TextAlign = TextAlign.Right,
    keyboardOptions: KeyboardOptions = KeyboardOptions(imeAction = ImeAction.Next), enabled: Boolean = true) {
    val contentAlignment = if (textAlign == TextAlign.Left) {
        if (multiline) AbsoluteAlignment.TopLeft else AbsoluteAlignment.CenterLeft
    } else {
        if (multiline) AbsoluteAlignment.TopRight else AbsoluteAlignment.CenterRight
    }
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    BasicTextField(value, onChange, enabled = enabled, modifier = modifier.fillMaxWidth().heightIn(min = 48.dp)
        .flightFormValidationFocus(enabled).flightFormEditableFocus()
        .semantics { contentDescription = label },
        textStyle = MaterialTheme.typography.bodyMedium.copy(color = MaterialTheme.colorScheme.onSurface, textAlign = textAlign, fontWeight = FontWeight.Medium),
        cursorBrush = SolidColor(MaterialTheme.colorScheme.primary), singleLine = !multiline,
        minLines = if (multiline) 2 else 1, maxLines = if (multiline) 5 else 1, keyboardOptions = keyboardOptions,
        keyboardActions = KeyboardActions(onDone = { focus.clearFocus(); keyboard?.hide() }),
        decorationBox = { inner -> Box(Modifier.fillMaxWidth(), contentAlignment = contentAlignment) {
            if (value.isEmpty()) Text(placeholder, Modifier.fillMaxWidth(), style = MaterialTheme.typography.bodyMedium, textAlign = textAlign, color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.8f),
                maxLines = if (multiline) Int.MAX_VALUE else 1, overflow = TextOverflow.Ellipsis)
            inner()
        } })
}

/** Tracks the current editor, so outside taps never steal a newly transferred focus. */
private class FlightFormFocusedEditor {
    var owner: Any? = null
    var bounds: Rect? = null
    var origin = Offset.Zero
    fun clear(owner: Any) { if (this.owner === owner) { this.owner = null; bounds = null } }
}

private class FlightFormEditorPosition {
    var focused = false
    var bounds = Rect.Zero
}

private val LocalFlightFormFocusedEditor = staticCompositionLocalOf<FlightFormFocusedEditor?> { null }

@Composable
internal fun Modifier.flightFormEditableFocus(): Modifier {
    val editor = LocalFlightFormFocusedEditor.current ?: return this
    val owner = remember { Any() }
    val position = remember { FlightFormEditorPosition() }
    DisposableEffect(editor, owner) { onDispose { editor.clear(owner) } }
    return onGloballyPositioned {
        position.bounds = it.boundsInWindow()
        if (position.focused) { editor.owner = owner; editor.bounds = position.bounds }
    }.onFocusChanged {
        position.focused = it.hasFocus
        if (it.hasFocus) { editor.owner = owner; editor.bounds = position.bounds }
        else editor.clear(owner)
    }
}

/** Both input pickers use the same rounded, dimming sheet behavior as flight details. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun FlightFormModalSheet(title: String, onDismiss: () -> Unit,
    onShown: (SoftwareKeyboardController?) -> Unit = {},
    showHandle: Boolean = true,
    content: @Composable (close: () -> Unit) -> Unit) {
    val state = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    val shown by rememberUpdatedState(onShown)
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = state,
        shape = RoundedCornerShape(topStart = 23.dp, topEnd = 23.dp), containerColor = MaterialTheme.colorScheme.surface,
        tonalElevation = 0.dp, scrimColor = Color.Black.copy(alpha = 0.28f),
        dragHandle = if (!showHandle) null else { { Box(Modifier.padding(top = 8.dp, bottom = 4.dp).size(width = 32.dp, height = 4.dp)
            .background(MaterialTheme.colorScheme.outlineVariant, CircleShape)) } }) {
        val keyboard = LocalSoftwareKeyboardController.current
        LaunchedEffect(state.currentValue, state.targetValue) {
            if (state.currentValue == SheetValue.Expanded && state.targetValue == SheetValue.Expanded) shown(keyboard)
        }
        Column(Modifier.fillMaxWidth().semantics { paneTitle = title }) {
            content { scope.launch { state.hide(); onDismiss() } }
        }
    }
}


@Composable
internal fun FlightFormRemarks(value: String, onValueChange: (String) -> Unit, description: String, enabled: Boolean = true,
    heading: String = description, inGroup: Boolean = false, required: Boolean = false,
    placeholder: String = "", nested: Boolean = false, limited: Boolean = false) {
    val remarks: @Composable () -> Unit = {
        FlightNoteBox(value, onValueChange, description, enabled, required,
            modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 11.dp),
            placeholder = placeholder.ifBlank { heading }, nested = nested, limited = limited)
    }
    if (inGroup) remarks() else FlightFormFieldGroup(remarks)
}

@Composable
internal fun FlightFormDateTimeSheet(value: LocalDateTime, referenceYear: Int, zone: ZoneId, onValueChange: (LocalDateTime) -> Unit,
    onDismiss: () -> Unit, title: String = stringResource(R.string.flight_form_date_time),
    station: String? = LocalFormStation.current, onClear: (() -> Unit)? = null) {
    // A wheel gesture changes only this session. Dismissal leaves the draft and its original UTC instant intact.
    var selection by rememberSaveable { mutableStateOf(value) }
    var wheelReset by rememberSaveable { mutableIntStateOf(0) }
    val colors = MaterialTheme.colorScheme
    FlightFormModalSheet(title, onDismiss, showHandle = false) { close ->
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically) {
            TextButton(onClick = close, modifier = Modifier.widthIn(min = 66.dp), contentPadding = PaddingValues(4.dp)) {
                Text(stringResource(R.string.flights_cancel), color = colors.onSurfaceVariant, fontWeight = FontWeight.Normal)
            }
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(title, fontSize = 16.sp, lineHeight = 21.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center,
                    maxLines = 2, overflow = TextOverflow.Ellipsis)
                Text(listOfNotNull(station?.takeIf { it.isNotBlank() }, stringResource(R.string.form_station_time)).joinToString(" · "),
                    fontSize = 12.sp, lineHeight = 17.sp, color = colors.onSurfaceVariant, textAlign = TextAlign.Center)
            }
            TextButton(onClick = { onValueChange(selection); onDismiss() }, modifier = Modifier.widthIn(min = 66.dp),
                contentPadding = PaddingValues(4.dp)) {
                Text(stringResource(R.string.form_picker_done), fontWeight = FontWeight.SemiBold)
            }
        }
        HorizontalDivider(thickness = 0.5.dp, color = colors.outlineVariant)
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(start = 15.dp, end = 15.dp,
            top = 12.dp, bottom = 22.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Box(Modifier.fillMaxWidth().padding(start = 2.dp, end = 2.dp, bottom = 5.dp),
                contentAlignment = Alignment.Center) {
                // Stop any wheel still coasting so it cannot overwrite the new selection.
                key(wheelReset) { ArrivalWheelPicker(selection, referenceYear) { selection = it } }
            }
            TextButton(onClick = {
                selection = LocalDateTime.now(zone).withSecond(0).withNano(0)
                wheelReset++
            }, modifier = Modifier.fillMaxWidth().padding(top = 6.dp).background(FlightFormGroupColor, CircleShape)) {
                Icon(Icons.Outlined.Schedule, null, Modifier.padding(end = 7.dp).size(18.dp))
                Text(stringResource(R.string.form_set_now), fontWeight = FontWeight.SemiBold)
            }
            if (onClear != null) FormSheetAction(stringResource(R.string.form_clear_date_time), destructive = true) {
                onClear()
                onDismiss()
            }
        }
    }
}

@Composable
internal fun FormSheetAction(label: String, destructive: Boolean = false, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val tint = if (destructive) colors.error else colors.onSurface
    TextButton(onClick = onClick, modifier = Modifier.fillMaxWidth().padding(top = 6.dp)
        .background(if (destructive) colors.error.copy(alpha = 0.09f) else FlightFormGroupColor, CircleShape)) {
        Text(label, color = tint, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
internal fun FlightFormDiscardDialog(title: String, onDismiss: () -> Unit, onDiscard: () -> Unit) {
    FlightFormModalSheet(title, onDismiss, showHandle = false) { close ->
        Column(Modifier.fillMaxWidth().padding(horizontal = 15.dp, vertical = 20.dp),
            horizontalAlignment = Alignment.CenterHorizontally) {
            Text(title, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
            Text(stringResource(R.string.flight_form_discard_hint), Modifier.padding(vertical = 8.dp),
                color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 13.sp, textAlign = TextAlign.Center)
            FormSheetAction(stringResource(R.string.flight_form_discard), destructive = true, onClick = onDiscard)
            FormSheetAction(stringResource(R.string.flight_form_keep_editing), onClick = close)
        }
    }
}
