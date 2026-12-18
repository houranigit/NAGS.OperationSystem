package com.nags.operations.ui.flights

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ChevronRight
import androidx.compose.material.icons.outlined.Flight
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.nags.operations.AppGraph
import com.nags.operations.R
import com.nags.operations.data.DuplicateFlight
import com.nags.operations.data.FlightCategory
import com.nags.operations.ui.AppViewModelFactory
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind

/** A details link targets a register tab or Search, without opening the work editor. */
internal enum class ExistingFlightPage(val tab: FlightCategory?) {
    MyFlights(FlightCategory.MyFlights), PerLanding(FlightCategory.PerLanding), AdHoc(FlightCategory.AdHoc), Search(null);

    val navigationKey get() = "details:$name"

    companion object {
        fun fromKey(key: String?) = entries.firstOrNull { it.navigationKey == key }
    }
}

@Composable
internal fun DuplicateFlightNotice(duplicate: DuplicateFlight, onOpen: (String, String) -> Unit, modifier: Modifier = Modifier) {
    if (duplicate.arrivalWarningConfirmation != null) {
        NearbyArrivalMessage(duplicate, modifier)
    } else {
        InlineNotice(duplicateFlightMessage(duplicate, linkLabel(duplicate), MaterialTheme.colorScheme.primary, onOpen),
            modifier = modifier, kind = InlineNoticeKind.Error)
    }
}

@Composable
internal fun ReviewDuplicateNotice(duplicate: DuplicateFlight, onOpen: (String, String) -> Unit, modifier: Modifier = Modifier) {
    val near = duplicate.arrivalWarningConfirmation != null
    val id = duplicate.existingFlightId?.takeIf { it.isNotBlank() }
    val page = ExistingFlightPage.entries.firstOrNull { it.name == duplicate.existingFlightCategory }
    var preview by rememberSaveable(id) { mutableStateOf(false) }
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(7.dp)) {
        FlightReviewIntro(stringResource(if (near) R.string.hub_possible else R.string.hub_duplicate),
            if (near) duplicate.message else stringResource(R.string.hub_duplicate_hint), Icons.Outlined.WarningAmber,
            if (near) ReviewTone.Warning else ReviewTone.Danger)
        if (id != null && page != null) {
            Row(Modifier.fillMaxWidth().heightIn(min = 54.dp).clip(RoundedCornerShape(14.dp)).background(FlightFormGroupColor)
                .clickable(role = Role.Button) { if (near) preview = true else onOpen(id, page.navigationKey) }
                .padding(12.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Icon(Icons.Outlined.Flight, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.primary)
                Text(linkLabel(duplicate), Modifier.weight(1f), fontSize = 14.sp, fontWeight = FontWeight.Medium)
                Icon(Icons.Outlined.ChevronRight, null, Modifier.size(17.dp), tint = MaterialTheme.colorScheme.primary)
            }
        }
    }
    if (preview && id != null) NearbyFlightPreview(id) { preview = false }
}

@Composable
internal fun NearbyArrivalDialog(duplicate: DuplicateFlight, onProceed: () -> Unit, onCancel: () -> Unit, onDismiss: () -> Unit) {
    val title = stringResource(R.string.adhoc_nearby_arrival)
    FlightFormModalSheet(title, onDismiss, showHandle = false) { close ->
        FlightPickerTitle(title, close)
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())
            .padding(start = 15.dp, end = 15.dp, top = 16.dp, bottom = 22.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp)) {
            NearbyArrivalMessage(duplicate)
            Button(onClick = onProceed, modifier = Modifier.fillMaxWidth().heightIn(min = 46.dp)) {
                Text(stringResource(R.string.adhoc_proceed_anyway))
            }
            Button(onClick = onCancel, modifier = Modifier.fillMaxWidth().heightIn(min = 46.dp),
                colors = ButtonDefaults.buttonColors(containerColor = FlightFormGroupColor,
                    contentColor = MaterialTheme.colorScheme.onSurface)) {
                Text(stringResource(R.string.flights_cancel))
            }
        }
    }
}

@Composable
private fun NearbyArrivalMessage(duplicate: DuplicateFlight, modifier: Modifier = Modifier) {
    val id = duplicate.existingFlightId
    var preview by rememberSaveable(id) { mutableStateOf(false) }
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(duplicate.message, Modifier.padding(horizontal = 4.dp), style = MaterialTheme.typography.bodyMedium,
            lineHeight = 20.sp, color = muted)
        if (!id.isNullOrBlank() && ExistingFlightPage.entries.any { it.name == duplicate.existingFlightCategory }) {
            Row(Modifier.fillMaxWidth().heightIn(min = 65.dp).clip(RoundedCornerShape(15.dp))
                .background(FlightFormGroupColor).clickable(role = Role.Button) { preview = true }.padding(12.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Outlined.Flight, null, Modifier.size(21.dp), tint = muted)
                Column(Modifier.weight(1f)) {
                    val number = duplicate.existingFlightNumber
                    if (!number.isNullOrBlank()) Text(number, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                    Text(stringResource(R.string.adhoc_open_existing), color = muted, fontSize = 12.sp, lineHeight = 17.sp)
                }
                Icon(Icons.Outlined.ChevronRight, null, Modifier.size(18.dp), tint = muted)
            }
        }
    }
    if (preview && id != null) NearbyFlightPreview(id, onClose = { preview = false })
}

/** A separate selection keeps the underlying draft, queued work and warning intact. */
@Composable
internal fun NearbyFlightPreview(id: String, onClose: () -> Unit) {
    val context = LocalContext.current
    val factory = remember(context) { AppViewModelFactory(AppGraph.get(context)) }
    val model: FlightsViewModel = viewModel(key = "arrival-preview:${LocalFlightUserId.current}", factory = factory)
    DisposableEffect(model, id) {
        model.openFlight(id)
        onDispose { model.closeFlight() }
    }
    val state by model.state.collectAsStateWithLifecycle()
    val flight = state.detail?.takeIf { it.id == id }
    val catalogs by model.operationsCatalogs.collectAsStateWithLifecycle(initialValue = FlightOperationsCatalogs())
    val work = remember(flight, catalogs) {
        flight?.let { flightSheetWorkItems(it, emptyList(), emptyList(), catalogs.forStation(it.stationId)) }.orEmpty()
    }
    val error = state.detailError ?: if (flight == null && !state.isLoadingDetail)
        state.error ?: stringResource(R.string.flights_load_failed) else null
    FlightDetailsSheet(state = state.copy(detail = flight, detailError = error), previewOnly = true,
        actuals = flight?.actualDetails(youLabel = stringResource(R.string.flight_actuals_you)),
        reportStatus = flight?.formCardSummary(null, emptyList())?.cardReportStatus() ?: FlightCardReportStatus.Scheduled,
        listItem = null, workItems = work, pendingCancellation = null, showCancellation = false, showOperations = false,
        showRevertCancellation = false, showReviewCancellation = false, onRevertCancellation = {},
        onClose = onClose, onRetry = { model.openFlight(id) }, onInvite = {}, onDeleteFlight = {},
        onOperations = {}, onCanceled = {}, loadCustomerLogo = model::customerLogo)
}

@Composable
private fun linkLabel(duplicate: DuplicateFlight): String =
    duplicate.existingFlightNumber?.takeIf { it.isNotBlank() }?.let {
        stringResource(R.string.adhoc_open_existing_number, it)
    } ?: stringResource(R.string.adhoc_open_existing)

internal fun duplicateFlightMessage(duplicate: DuplicateFlight, label: String, linkColor: Color,
    onOpen: (String, String) -> Unit): AnnotatedString = buildAnnotatedString {
    append(duplicate.message)
    val id = duplicate.existingFlightId?.takeIf { it.isNotBlank() } ?: return@buildAnnotatedString
    val page = ExistingFlightPage.entries.firstOrNull { it.name == duplicate.existingFlightCategory }
        ?: return@buildAnnotatedString
    append(" ")
    val styles = TextLinkStyles(style = SpanStyle(color = linkColor, fontWeight = FontWeight.SemiBold,
        textDecoration = TextDecoration.Underline))
    withLink(LinkAnnotation.Clickable("open-existing-flight", styles) { onOpen(id, page.navigationKey) }) {
        append(label)
    }
}
