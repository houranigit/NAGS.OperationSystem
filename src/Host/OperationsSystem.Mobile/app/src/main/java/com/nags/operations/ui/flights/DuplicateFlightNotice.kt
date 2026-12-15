package com.nags.operations.ui.flights

import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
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
internal fun NearbyArrivalDialog(duplicate: DuplicateFlight, onProceed: () -> Unit, onCancel: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.adhoc_nearby_arrival)) },
        text = { NearbyArrivalMessage(duplicate) },
        confirmButton = { TextButton(onClick = onProceed) { Text(stringResource(R.string.adhoc_proceed_anyway)) } },
        dismissButton = { TextButton(onClick = onCancel) { Text(stringResource(R.string.flights_cancel)) } })
}

@Composable
private fun NearbyArrivalMessage(duplicate: DuplicateFlight, modifier: Modifier = Modifier) {
    val id = duplicate.existingFlightId
    var preview by rememberSaveable(id) { mutableStateOf(false) }
    Text(duplicateFlightMessage(duplicate, linkLabel(duplicate), MaterialTheme.colorScheme.primary) { _, _ ->
        preview = true
    }, modifier = modifier, style = MaterialTheme.typography.bodyMedium)
    if (preview && id != null) NearbyFlightPreview(id, onClose = { preview = false })
}

/** A separate selection keeps the underlying draft, queued work and warning intact. */
@Composable
private fun NearbyFlightPreview(id: String, onClose: () -> Unit) {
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
