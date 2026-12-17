package com.nags.operations.ui.flights

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalLocale
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.StaffCatalogItem
import com.nags.operations.ui.components.InitialsAvatarStack
import com.nags.operations.ui.components.customerDisplayName
import java.text.Collator
import java.text.Normalizer
import java.util.Locale

internal data class FlightShareEmployeeGroup(val letter: String, val employees: List<StaffCatalogItem>)

/** Group the displayed full name, never an inferred surname; non-letter names belong to the final # section. */
internal fun flightShareEmployeeGroups(stationStaff: List<StaffCatalogItem>, stationId: String, search: String,
    locale: Locale = Locale.getDefault(),
): List<FlightShareEmployeeGroup> {
    if (stationId.isBlank()) return emptyList()
    val query = search.trim()
    val collator = Collator.getInstance(locale).apply { strength = Collator.PRIMARY }
    val comparator = Comparator<StaffCatalogItem> { first, second ->
        val name = collator.compare(first.fullName.trim(), second.fullName.trim())
        if (name != 0) name else {
            val employee = collator.compare(first.employeeId, second.employeeId)
            if (employee != 0) employee else first.id.compareTo(second.id)
        }
    }
    return stationStaff.filter { member ->
        member.stationId.equals(stationId, true) && (query.isEmpty() ||
            member.fullName.contains(query, true) || member.employeeId.contains(query, true) || member.manpowerTypeName.contains(query, true))
    }.distinctBy { it.id }.sortedWith(comparator).groupBy { member ->
        val name = Normalizer.normalize(member.fullName.trim(), Normalizer.Form.NFC)
        val first = name.takeIf { it.isNotEmpty() }?.codePointAt(0)
        if (first != null && Character.isLetter(first)) String(Character.toChars(first)).uppercase(locale) else "#"
    }.map { (letter, employees) -> FlightShareEmployeeGroup(letter, employees) }
        .sortedWith { first, second ->
            when {
                first.letter == second.letter -> 0
                first.letter == "#" -> 1
                second.letter == "#" -> -1
                else -> collator.compare(first.letter, second.letter).takeIf { it != 0 } ?: first.letter.compareTo(second.letter)
            }
        }
}

/** Invite and Share have separate eligibility and submission rules, but the same employee chooser. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun EmployeePickerSheet(
    flight: FlightDetail,
    staff: List<StaffCatalogItem>,
    selected: Set<String>,
    onToggle: (String) -> Unit,
    onDismiss: () -> Unit,
    enabled: Boolean,
    busy: Boolean,
    action: String,
    canSubmit: Boolean,
    onSubmit: () -> Unit,
    onRefresh: (() -> Unit)? = null,
    available: Set<String>? = null,
    message: String? = null,
    onMessage: (String) -> Unit = {},
    notice: @Composable ColumnScope.() -> Unit = {},
) {
    val inviting = message == null
    val title = stringResource(if (inviting) R.string.flights_invite_employees else R.string.flight_share_title)
    var search by rememberSaveable(flight.id) { mutableStateOf("") }
    val locale = LocalLocale.current.platformLocale
    val rows = remember(staff, search, flight.stationId, locale) {
        flightShareEmployeeGroups(staff, flight.stationId, search, locale).flatMap { it.employees }
    }
    val isBusy by rememberUpdatedState(busy)
    var messageFocused by remember { mutableStateOf(false) }
    var dismissKeyboardRequest by remember { mutableIntStateOf(0) }
    val state = rememberModalBottomSheetState(
        skipPartiallyExpanded = true,
        confirmValueChange = { target ->
            if (target == SheetValue.Hidden && messageFocused) {
                // A scrim tap dismisses the editor first, keeping the draft and recipients.
                dismissKeyboardRequest++
                false
            } else !isBusy || target != SheetValue.Hidden
        },
    )
    val list = rememberLazyListState()
    LaunchedEffect(search) { list.scrollToItem(0) }
    val colors = MaterialTheme.colorScheme
    ModalBottomSheet(onDismissRequest = { if (!busy) onDismiss() }, sheetState = state,
        dragHandle = null, containerColor = colors.background, sheetGesturesEnabled = !busy && !messageFocused,
        shape = RoundedCornerShape(topStart = 26.dp, topEnd = 26.dp)) {
        // The sheet owns a separate focus manager and keyboard controller from the activity.
        val focus = LocalFocusManager.current
        val keyboard = LocalSoftwareKeyboardController.current
        val density = LocalDensity.current
        val imeVisible = !inviting && WindowInsets.ime.getBottom(density) > 0
        var keyboardShown by remember { mutableStateOf(false) }
        var origin by remember { mutableStateOf(Offset.Zero) }
        var messageBounds by remember { mutableStateOf(Rect.Zero) }
        var searchBounds by remember { mutableStateOf(Rect.Zero) }
        var shortViewport by remember { mutableStateOf(false) }
        val compact = messageFocused && imeVisible && shortViewport
        fun hideKeyboard() {
            focus.clearFocus()
            keyboard?.hide()
        }
        BackHandler(enabled = messageFocused) { hideKeyboard() }
        LaunchedEffect(dismissKeyboardRequest) { if (dismissKeyboardRequest > 0) hideKeyboard() }
        LaunchedEffect(imeVisible) {
            if (keyboardShown && !imeVisible && messageFocused) focus.clearFocus()
            keyboardShown = imeVisible
        }
        val outsideTap = if (inviting) Modifier else Modifier.onGloballyPositioned {
            origin = it.positionInWindow()
            shortViewport = it.size.height < with(density) { 420.dp.roundToPx() }
        }.pointerInput(focus, keyboard) {
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                val point = down.position + origin
                if (!messageFocused || messageBounds.contains(point) || searchBounds.contains(point))
                    return@awaitEachGesture
                // Observe after child controls handle the tap. Never consume a row toggle or scroll.
                do {
                    val event = awaitPointerEvent(PointerEventPass.Final)
                    val change = event.changes.singleOrNull() ?: return@awaitEachGesture
                    if ((change.position - down.position).getDistance() > viewConfiguration.touchSlop)
                        return@awaitEachGesture
                } while (change.pressed)
                if (messageFocused) hideKeyboard()
            }
        }
        Column(Modifier.fillMaxWidth().fillMaxHeight(if (imeVisible) 1f else 0.83f).imePadding().then(outsideTap)) {
            Column(Modifier.fillMaxWidth().background(colors.surface).padding(horizontal = 12.dp).padding(top = 7.dp, bottom = 12.dp),
                horizontalAlignment = Alignment.CenterHorizontally) {
                Box(Modifier.size(36.dp, 4.dp).background(colors.outlineVariant, CircleShape))
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    IconButton(onClick = { if (messageFocused) hideKeyboard() else onDismiss() }, enabled = !busy) {
                        Icon(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.account_back))
                    }
                    Text(title, Modifier.weight(1f), fontWeight = FontWeight.SemiBold, fontSize = 18.sp,
                        textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                    if (onRefresh != null) IconButton(onClick = onRefresh, enabled = enabled) {
                        Icon(Icons.Outlined.Refresh, stringResource(R.string.flights_invite_refresh), Modifier.size(20.dp))
                    } else Spacer(Modifier.size(48.dp))
                }
                if (!compact) Text(listOfNotNull(flight.flightNumber?.takeIf { it.isNotBlank() }, customerDisplayName(flight.customerName))
                    .joinToString(" · "), fontSize = 13.sp, lineHeight = 17.sp, color = colors.onSurfaceVariant,
                    textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                if (!compact) Spacer(Modifier.height(12.dp))
                PickerField(search, { search = it.take(100) }, enabled = !busy,
                    modifier = Modifier.onGloballyPositioned { searchBounds = it.boundsInWindow() })
                if (!compact) Row(Modifier.fillMaxWidth().padding(top = 8.dp, start = 4.dp, end = 4.dp),
                    horizontalArrangement = Arrangement.SpaceBetween) {
                    Text(stringResource(if (search.isBlank()) R.string.picker_available else R.string.picker_matches, rows.size),
                        style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                    Text(if (!inviting && selected.isEmpty()) stringResource(R.string.requests_everyone)
                        else stringResource(R.string.picker_selected, selected.size),
                        style = MaterialTheme.typography.bodySmall, color = colors.primary, fontWeight = FontWeight.SemiBold)
                }
            }
            Column(Modifier.fillMaxWidth().padding(horizontal = 12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) { notice() }
            LazyColumn(Modifier.weight(1f).padding(12.dp).fillMaxWidth().clip(RoundedCornerShape(17.dp))
                .background(colors.surface), state = list) {
                if (rows.isEmpty() && !busy) item {
                    Text(stringResource(if (inviting && search.isEmpty()) R.string.flights_invite_empty else R.string.flight_share_no_employees),
                        Modifier.fillMaxWidth().padding(16.dp), color = colors.onSurfaceVariant, fontSize = 14.sp)
                }
                itemsIndexed(rows, key = { _, person -> person.id }) { index, person ->
                    val checked = person.id in selected
                    val allowed = available == null || person.id in available
                    val selectable = enabled && (allowed || checked)
                    if (index > 0) HorizontalDivider(Modifier.padding(horizontal = 14.dp), thickness = 0.7.dp)
                    Row(Modifier.fillMaxWidth().heightIn(min = 54.dp).toggleable(checked, selectable, Role.Checkbox) {
                        onToggle(person.id)
                    }.padding(horizontal = 14.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        InitialsAvatarStack(listOf(person.fullName), avatarSize = 32.dp, colorOffset = person.id.hashCode(),
                            flightPalette = true)
                        Column(Modifier.weight(1f)) {
                            Text(person.fullName, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, lineHeight = 18.sp,
                                color = if (checked) colors.primary else colors.onSurface)
                            if (person.manpowerTypeName.isNotBlank()) Text(customerDisplayName(person.manpowerTypeName),
                                style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                            if (!allowed) Text(stringResource(R.string.flights_invite_unavailable),
                                style = MaterialTheme.typography.labelSmall, color = colors.error)
                        }
                        Checkbox(checked, onCheckedChange = null, enabled = selectable)
                    }
                }
            }
            Column(Modifier.fillMaxWidth().background(colors.surface).padding(horizontal = 16.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (message != null) PickerField(message, onMessage, enabled = enabled, isMessage = true,
                    modifier = Modifier.onGloballyPositioned { messageBounds = it.boundsInWindow() },
                    compactMessage = compact, onFocus = { messageFocused = it })
                Button(onClick = {
                    if (!inviting) hideKeyboard()
                    onSubmit()
                }, enabled = canSubmit, modifier = Modifier.fillMaxWidth().heightIn(min = 46.dp)) {
                    if (busy) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                    else Text(action, fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
}

@Composable
private fun PickerField(value: String, onValueChange: (String) -> Unit, enabled: Boolean,
    modifier: Modifier = Modifier, isMessage: Boolean = false,
    compactMessage: Boolean = false, onFocus: (Boolean) -> Unit = {}) {
    val focus = LocalFocusManager.current
    var focused by remember { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme
    val label = stringResource(if (isMessage) R.string.flight_share_message else R.string.picker_search)
    val expanded = isMessage && (focused || value.isNotEmpty())
    BasicTextField(value = value, onValueChange = onValueChange, singleLine = !isMessage,
        maxLines = when { compactMessage -> 2; isMessage -> 4; else -> 1 },
        enabled = enabled, textStyle = MaterialTheme.typography.bodyMedium.copy(color = colors.onSurface, fontSize = 16.sp),
        cursorBrush = SolidColor(colors.primary), modifier = modifier.fillMaxWidth().onFocusChanged {
            focused = it.isFocused
            onFocus(it.isFocused)
        }.semantics { contentDescription = label },
        keyboardOptions = KeyboardOptions(imeAction = if (isMessage) ImeAction.Default else ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { focus.clearFocus() }),
        decorationBox = { inner ->
            Row(Modifier.fillMaxWidth().background(colors.background, RoundedCornerShape(if (expanded) 17.dp else 22.dp))
                .heightIn(min = if (expanded && !compactMessage) 84.dp else 44.dp).padding(start = 14.dp, end = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(9.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(if (isMessage) Icons.Outlined.Edit else Icons.Outlined.Search, null, Modifier.size(19.dp), tint = colors.onSurfaceVariant)
                Box(Modifier.weight(1f).padding(vertical = 8.dp)) {
                    if (value.isEmpty()) Text(label, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                    inner()
                }
                if (value.isNotEmpty() && !isMessage) IconButton(onClick = { onValueChange("") }, enabled = enabled) {
                    Icon(Icons.Outlined.Close, stringResource(R.string.picker_clear), Modifier.size(18.dp))
                }
            }
        })
}
