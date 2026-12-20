package com.nags.operations.ui.home

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nags.operations.data.userMessage
import com.nags.operations.ui.theme.LoadingIndicatorGray

/** New AdHoc identity and normal operational input share one durable local Save. */
@Composable
internal fun AdHocFlightShell(graph: com.nags.operations.AppGraph, factory: com.nags.operations.ui.AppViewModelFactory,
    onClose: () -> Unit, onOpenExistingFlight: (String, String) -> Unit, flightId: String? = null,
    initialIsFlight: Boolean = true) {
    val id = rememberSaveable(flightId) { flightId ?: java.util.UUID.randomUUID().toString() }
    val viewModel: com.nags.operations.ui.flights.FlightsViewModel = androidx.lifecycle.viewmodel.compose.viewModel(
        key = "adhoc:$id", factory = factory)
    val current by viewModel.state.collectAsStateWithLifecycle()
    var savedOperations by rememberSaveable(id) { mutableStateOf(false) }
    var flight by androidx.compose.runtime.remember(id) { mutableStateOf<com.nags.operations.data.FlightDetail?>(null) }
    var error by androidx.compose.runtime.remember(id) { mutableStateOf<String?>(null) }
    var retry by rememberSaveable(id) { mutableIntStateOf(0) }
    androidx.compose.runtime.LaunchedEffect(id, retry, savedOperations) {
        error = null
        try {
            if (savedOperations) {
                // Follow the same cached detail and sync acknowledgements as an existing flight.
                viewModel.openFlight(id)
            } else if (flightId != null) {
                flight = graph.adHocFlights.recoveryFlight(id) ?: graph.flightsRepository.flight(id)
            } else {
                if (graph.networkMonitor.isOnline.value && graph.adHocFlights.cachedContext()?.canCreate != true) {
                    try { graph.adHocFlights.refreshContext() }
                    catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
                    catch (failure: Exception) { if (graph.adHocFlights.cachedContext() == null) throw failure }
                }
                val at = java.time.Instant.now().truncatedTo(java.time.temporal.ChronoUnit.MINUTES)
                flight = graph.adHocFlights.newFlight(id, com.nags.operations.data.AdHocFlightInput(
                    customerId = "", scheduledArrivalUtc = at.toString(), scheduledDepartureUtc = at.plusSeconds(3600).toString(),
                    isFlight = initialIsFlight))
            }
        } catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
        catch (failure: Exception) { error = failure.userMessage() }
    }
    val loaded = when {
        !savedOperations -> flight
        current.permissionDenied || current.lastUnavailableFlightId == id -> null
        else -> current.detail?.takeIf { it.id == id } ?: flight
    }
    if (loaded != null) com.nags.operations.ui.flights.AdHocFlightEditor(viewModel, loaded, onClose, onOpenExistingFlight,
        fromSyncHub = flightId != null,
        onFlightSaved = { savedOperations = true })
    else Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surface).padding(16.dp)) {
        androidx.compose.material3.TextButton(onClick = onClose) { Text("Close") }
        val message = if (savedOperations) current.detailError ?: current.error else error
        if (message != null) com.nags.operations.ui.components.InlineNotice(message,
            kind = com.nags.operations.ui.components.InlineNoticeKind.Warning, onRetry = { retry++ })
        else Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { androidx.compose.material3.CircularProgressIndicator(color = LoadingIndicatorGray) }
    }
}
