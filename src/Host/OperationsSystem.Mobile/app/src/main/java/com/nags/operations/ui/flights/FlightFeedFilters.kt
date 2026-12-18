package com.nags.operations.ui.flights

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.data.ApiException
import com.nags.operations.data.FlightCategory
import com.nags.operations.data.FlightListItem
import com.nags.operations.data.api.HttpClientFactory
import com.nags.operations.data.api.OperationTypeOption
import com.nags.operations.ui.components.flightStatusName
import com.nags.operations.ui.components.flightStatusColors
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

@Serializable
internal data class FlightFilters(
    val operations: Set<String> = emptySet(),
    val roles: Set<String> = emptySet(),
    val sync: Set<String> = emptySet(),
    val statuses: Set<String> = emptySet(),
) {
    val active get() = operations.isNotEmpty() || roles.isNotEmpty() || sync.isNotEmpty() || statuses.isNotEmpty()

    fun matches(flight: FlightListItem, subject: String?, types: List<OperationTypeOption>,
        status: FlightCardReportStatus, saved: SavedChange?): Boolean {
        if (operations.isNotEmpty() && types.none { it.id in operations && it.name.equals(flight.operationTypeName, true) }) return false
        if (roles.isNotEmpty() && !("assigned" in roles && flight.assignedToMe() || "created" in roles && flight.createdByMe(subject))) return false
        val syncStatus = if (saved?.status == "revert") "pending" else saved?.status
        if (sync.isNotEmpty() && syncStatus !in sync) return false
        return statuses.isEmpty() || status.name in statuses
    }
}

internal fun FlightListItem.matchesFeedQuery(query: String): Boolean {
    val term = query.trim()
    if (term.isEmpty()) return true
    if (id.equals(term, true) || customerName.contains(term, true) || customerIataCode?.contains(term, true) == true) return true
    val compact = term.replace("-", "").replace(" ", "")
    return compact.isNotBlank() && flightNumber?.replace("-", "")?.replace(" ", "")?.contains(compact, true) == true
}

internal class FeedPreferences(context: Context, subject: String?, station: String?, feed: FlightFeed) {
    private val prefs = context.getSharedPreferences("flight-filters", Context.MODE_PRIVATE)
    private val scope = if (station.isNullOrBlank() || subject.isNullOrBlank()) null
        else "${HttpClientFactory.baseUrl}|$subject|$station"
    private val prefix = "$scope|$feed|"
    val ready get() = scope != null
    val selections = List(if (feed == FlightFeed.Station) 5 else 1) { index ->
        mutableStateOf(runCatching { Json.decodeFromString<FlightFilters>(prefs.getString(prefix + index, null).orEmpty()) }
            .getOrDefault(FlightFilters()))
    }
    var operations by mutableStateOf(runCatching {
        Json.decodeFromString<List<OperationTypeOption>>(prefs.getString("$scope|operations", null).orEmpty())
    }.getOrDefault(emptyList()))
        private set

    fun apply(index: Int, filters: FlightFilters) {
        if (!ready) return
        selections[index].value = filters
        prefs.edit().putString(prefix + index, Json.encodeToString(filters)).apply()
    }

    suspend fun loadOperations(viewModel: FlightsViewModel) {
        if (!ready) return
        val options = try {
            viewModel.operationTypes().distinctBy { it.id }.sortedBy { it.name.lowercase() }
        } catch (e: CancellationException) { throw e }
        catch (e: ApiException) { if (e.statusCode == 401 || e.statusCode == 403) emptyList() else return }
        catch (_: Exception) { return } // A failed refresh leaves the last authorized options usable offline.
        operations = options
        prefs.edit().putString("$scope|operations", Json.encodeToString(options)).apply()
    }
}

@Composable
internal fun rememberFeedPreferences(viewModel: FlightsViewModel, feed: FlightFeed, state: FlightsUiState): FeedPreferences {
    val context = LocalContext.current.applicationContext
    val subject = LocalFlightUserId.current
    val preferences = remember(context, subject, state.stationId, feed) { FeedPreferences(context, subject, state.stationId, feed) }
    LaunchedEffect(preferences, state.isOnline) {
        if (state.isOnline && feed != FlightFeed.NonFlights) preferences.loadOperations(viewModel)
    }
    return preferences
}

private fun statuses(tab: FlightCategory?): List<FlightCardReportStatus> = when (tab) {
    FlightCategory.NonFlights -> emptyList()
    else -> FlightCardReportStatus.entries.filterNot { it == FlightCardReportStatus.NonFlight } +
        listOfNotNull(FlightCardReportStatus.NonFlight.takeIf { tab == null })
}

@Composable
internal fun QuickStatuses(tab: FlightCategory?, applied: FlightFilters, onApply: (FlightFilters) -> Unit) {
    if (tab == FlightCategory.NonFlights) return
    val scroll = rememberScrollState()
    val choices = remember(tab) { statuses(tab) }
    val requests = remember(choices) { choices.associateWith { BringIntoViewRequester() } }
    LaunchedEffect(applied.statuses, requests) {
        val active = choices.filter { it.name in applied.statuses }
        if (active.isEmpty()) scroll.scrollTo(0)
        else {
            if (active.size > 1) requests.getValue(active.last()).bringIntoView()
            requests.getValue(active.first()).bringIntoView()
        }
    }
    Row(Modifier.fillMaxWidth().horizontalScroll(scroll).padding(horizontal = 12.dp, vertical = 7.dp),
        horizontalArrangement = Arrangement.spacedBy(7.dp)) {
        FilterChoice(stringResource(R.string.feed_all), applied.statuses.isEmpty(), quick = true) {
            onApply(applied.copy(statuses = emptySet()))
        }
        choices.forEach { status ->
            FilterChoice(flightStatusName(status), status.name in applied.statuses, quick = true,
                modifier = Modifier.bringIntoViewRequester(requests.getValue(status)), dot = flightStatusColors(status).stripe) {
                onApply(applied.copy(statuses = setOf(status.name)))
            }
        }
    }
}

@Composable
private fun FilterChoice(label: String, selected: Boolean, quick: Boolean = false, modifier: Modifier = Modifier,
    dot: Color? = null, icon: ImageVector? = null, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val shape = if (quick) CircleShape else RoundedCornerShape(10.dp)
    val fill = when {
        selected && quick -> colors.onSurface
        selected -> colors.primary.copy(alpha = .12f)
        quick -> colors.surface
        else -> colors.surfaceVariant
    }
    val ink = when {
        selected && quick -> colors.surface
        selected -> colors.primary
        else -> colors.onSurface
    }
    Row(modifier.clip(shape).background(fill)
        .then(if (quick && !selected) Modifier.border(1.dp, colors.outlineVariant, shape) else Modifier)
        .toggleable(value = selected, role = Role.Checkbox, onValueChange = { onClick() })
        .heightIn(min = 32.dp).padding(horizontal = 11.dp, vertical = 5.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        if (icon != null) Icon(icon, null, Modifier.size(15.dp), tint = if (selected) ink else colors.onSurfaceVariant)
        if (dot != null) Box(Modifier.size(7.dp).background(if (quick && selected) ink else dot, CircleShape))
        Text(label, fontSize = if (quick) 12.sp else 13.sp, lineHeight = 17.sp, color = ink,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun FilterGroup(title: String, empty: Boolean, onClear: () -> Unit, choices: @Composable FlowRowScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(title, Modifier.weight(1f), fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
            Text(stringResource(if (empty) R.string.feed_all else R.string.feed_clear),
                Modifier.clickable(enabled = !empty, role = Role.Button, onClick = onClear).padding(vertical = 3.dp),
                fontSize = 12.sp, color = if (empty) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.primary)
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(7.dp), verticalArrangement = Arrangement.spacedBy(7.dp),
            content = choices)
    }
}

private fun Set<String>.toggle(key: String) = if (key in this) minus(key) else plus(key)

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
internal fun FlightFilterSheet(tab: FlightCategory?, applied: FlightFilters, operations: List<OperationTypeOption>,
    count: (FlightFilters) -> Int, onApply: (FlightFilters) -> Unit, onClose: () -> Unit) {
    var draft by remember { mutableStateOf(applied) }
    val sheet = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    var applying by remember { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme
    ModalBottomSheet(onDismissRequest = onClose, sheetState = sheet, sheetGesturesEnabled = !applying,
        containerColor = colors.surface, dragHandle = {
            Box(Modifier.padding(top = 9.dp, bottom = 1.dp).size(36.dp, 4.dp)
                .background(colors.onSurfaceVariant.copy(alpha = .28f), CircleShape))
        }) {
        Box(Modifier.fillMaxWidth().padding(horizontal = 8.dp), contentAlignment = Alignment.Center) {
            IconButton(onClick = onClose, modifier = Modifier.align(Alignment.CenterStart).size(48.dp)) {
                Box(Modifier.size(30.dp).background(colors.onSurface.copy(alpha = .06f), CircleShape),
                    contentAlignment = Alignment.Center) {
                    Icon(Icons.Outlined.Close, stringResource(R.string.flight_form_close_picker),
                        modifier = Modifier.size(19.dp), tint = colors.onSurfaceVariant)
                }
            }
            Text(stringResource(R.string.feed_filters), Modifier.padding(horizontal = 72.dp).semantics { heading() },
                fontSize = 17.sp, fontWeight = FontWeight.Bold, letterSpacing = (-.36).sp, textAlign = TextAlign.Center)
            TextButton(onClick = { draft = FlightFilters() }, enabled = draft.active,
                modifier = Modifier.align(Alignment.CenterEnd), contentPadding = PaddingValues(horizontal = 10.dp),
                colors = ButtonDefaults.textButtonColors(disabledContentColor = colors.onSurfaceVariant.copy(alpha = .6f))) {
                Text(stringResource(R.string.feed_reset), fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
            }
        }
        Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()).padding(horizontal = 18.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(15.dp)) {
            FilterGroup(stringResource(R.string.feed_operation), draft.operations.isEmpty(),
                { draft = draft.copy(operations = emptySet()) }) {
                if (operations.isEmpty()) Text(stringResource(R.string.feed_operation_unavailable),
                    fontSize = 13.sp, color = colors.onSurfaceVariant)
                operations.forEach { option ->
                    val label = if (option.name.equals("AdHoc", true)) stringResource(R.string.feed_adhoc)
                        else option.name.lowercase().replaceFirstChar { it.uppercase() }
                    FilterChoice(label, option.id in draft.operations) {
                        draft = draft.copy(operations = draft.operations.toggle(option.id))
                    }
                }
            }
            if (tab != FlightCategory.PerLanding) {
                FilterGroup(stringResource(R.string.feed_my_role), draft.roles.isEmpty(), { draft = draft.copy(roles = emptySet()) }) {
                    if (tab == null || tab == FlightCategory.MyFlights)
                        FilterChoice(stringResource(R.string.feed_assigned), "assigned" in draft.roles, icon = Icons.Outlined.Person) {
                            draft = draft.copy(roles = draft.roles.toggle("assigned"))
                        }
                    if (tab != FlightCategory.MyFlights)
                        FilterChoice(stringResource(R.string.feed_created), "created" in draft.roles, icon = Icons.Outlined.Edit) {
                            draft = draft.copy(roles = draft.roles.toggle("created"))
                        }
                }
            }
            FilterGroup(stringResource(R.string.feed_sync), draft.sync.isEmpty(), { draft = draft.copy(sync = emptySet()) }) {
                FilterChoice(stringResource(R.string.flight_card_pending_sync), "pending" in draft.sync, icon = Icons.Outlined.Sync) {
                    draft = draft.copy(sync = draft.sync.toggle("pending"))
                }
                FilterChoice(stringResource(R.string.flight_card_needs_review), "review" in draft.sync, icon = Icons.Outlined.WarningAmber) {
                    draft = draft.copy(sync = draft.sync.toggle("review"))
                }
            }
            if (tab != FlightCategory.NonFlights) {
                FilterGroup(stringResource(R.string.feed_status), draft.statuses.isEmpty(),
                    { draft = draft.copy(statuses = emptySet()) }) {
                    statuses(tab).forEach { status ->
                        FilterChoice(flightStatusName(status), status.name in draft.statuses, dot = flightStatusColors(status).stripe) {
                            draft = draft.copy(statuses = draft.statuses.toggle(status.name))
                        }
                    }
                }
            }
        }
        HorizontalDivider(Modifier.padding(top = 10.dp))
        Button(onClick = {
            if (!applying) {
                applying = true
                val selection = draft
                scope.launch {
                    try {
                        // Reveal the current cards before animating the new result set.
                        sheet.hide()
                        onApply(selection)
                    } finally {
                        applying = false
                    }
                }
            }
        }, modifier = Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 12.dp).heightIn(min = 46.dp),
            shape = RoundedCornerShape(14.dp)) {
            Text(stringResource(R.string.feed_results, count(draft)), fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}
