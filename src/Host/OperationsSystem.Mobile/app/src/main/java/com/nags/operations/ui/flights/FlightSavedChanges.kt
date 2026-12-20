package com.nags.operations.ui.flights

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nags.operations.R
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightListItem
import com.nags.operations.data.FlightResourceCollections
import com.nags.operations.data.FlightReturnToRampRecord
import com.nags.operations.data.FlightTaskResourceRecord
import com.nags.operations.data.ResourceCatalogItem
import com.nags.operations.data.SaveFlightTaskResourceRequest
import com.nags.operations.data.cancellationAtUtcForCard
import com.nags.operations.data.db.entities.FlightArrivalPendingEntity
import com.nags.operations.data.db.entities.FlightCancellationPendingEntity
import com.nags.operations.data.db.entities.FlightDeparturePendingEntity
import com.nags.operations.data.hasCreationConflict
import com.nags.operations.data.requiresAircraftReview
import com.nags.operations.data.requiresNumberReview
import com.nags.operations.data.taskCalculationType
import kotlinx.coroutines.flow.flowOf
import kotlinx.serialization.json.Json

internal data class SavedChange(
    val status: String,
    val target: String,
    val error: String?,
    val arrival: FlightArrivalPendingEntity? = null,
    val departure: FlightDeparturePendingEntity? = null,
    val cancellation: FlightCancellationPendingEntity? = null,
    val lastReturn: FlightReturnToRampRecord? = null,
) {
    fun project(flight: FlightListItem): FlightListItem {
        // A saved correction to an earlier occurrence cannot replace a later operational cycle.
        val latest = lastReturn?.takeIf { it.sequence >= (flight.latestReturnToRampSequence ?: 0) }
        return flight.copy(
            hasArrivalSubmission = if (arrival != null) true else flight.hasArrivalSubmission,
            hasDepartureSubmission = if (departure != null) true else flight.hasDepartureSubmission,
            hasCancellationSubmission = if (cancellation?.keepsCancellationOnCard() == true) true else flight.hasCancellationSubmission,
            latestCancellationAtUtc = cancellation?.cancellationAtUtcForCard() ?: flight.latestCancellationAtUtc,
            hasOpenReturnToRamp = latest?.isOpen ?: flight.hasOpenReturnToRamp,
            latestReturnToRampSequence = latest?.sequence ?: flight.latestReturnToRampSequence,
            latestReturnToRampDepartureAtUtc = if (latest != null) latest.departedAtUtc else flight.latestReturnToRampDepartureAtUtc,
            activeWorkCount = latest?.let {
                it.services.count { service -> service.endUtc == null } + it.tasks.count { task -> task.endUtc == null }
            } ?: flight.activeWorkCount,
            completedWorkCount = latest?.let {
                it.services.count { service -> service.endUtc != null } + it.tasks.count { task -> task.endUtc != null }
            } ?: flight.completedWorkCount,
        )
    }

    /** Apply pending values only to the displayed card, leaving the editable record untouched. */
    fun cardDetail(detail: FlightDetail?): FlightDetail? {
        if (detail == null || departure == null && lastReturn == null) return detail
        val localDeparture = departure?.let { detail.formDepartureSummary(it) }
        val returns = lastReturn?.let { local ->
            (detail.returnToRamps.filterNot { it.id == local.id } + local).sortedBy { it.sequence }
        }
        return detail.copy(
            departureSubmissions = localDeparture?.let { listOf(it) } ?: detail.departureSubmissions,
            returnToRamps = returns ?: detail.returnToRamps,
        )
    }
}

/** The badge, filters and destination must all describe the same retained change. */
@Composable
internal fun rememberSavedChanges(viewModel: FlightsViewModel): Map<String, SavedChange> {
    val arrivals by (viewModel.arrivals?.changes ?: flowOf(emptyList())).collectAsStateWithLifecycle(emptyList())
    val departures by (viewModel.departures?.changes ?: flowOf(emptyList())).collectAsStateWithLifecycle(emptyList())
    val cancellations by (viewModel.cancellations?.changes ?: flowOf(emptyList())).collectAsStateWithLifecycle(emptyList())
    val services by (viewModel.services?.changes ?: flowOf(emptyList())).collectAsStateWithLifecycle(emptyList())
    val tasks by (viewModel.tasks?.changes ?: flowOf(emptyList())).collectAsStateWithLifecycle(emptyList())
    val returns by (viewModel.returnsToRamp?.changes ?: flowOf(emptyList())).collectAsStateWithLifecycle(emptyList())
    val adHoc by (viewModel.adHocRepository?.pending ?: flowOf(emptyList())).collectAsStateWithLifecycle(emptyList())
    val resources by viewModel.pendingFlightResources.collectAsStateWithLifecycle(emptyList())
    val reviewNumbers = stringResource(R.string.adhoc_review_numbers_hint)
    val reviewAircraft = stringResource(R.string.adhoc_review_aircraft_hint)
    val reviewBoth = stringResource(R.string.adhoc_review_numbers_aircraft_hint)
    val creationConflict = stringResource(R.string.adhoc_creation_conflict_hint)
    return remember(arrivals, departures, cancellations, services, tasks, returns, adHoc, resources,
        reviewNumbers, reviewAircraft, reviewBoth, creationConflict) {
        val selected = mutableMapOf<String, SavedChange>()
        fun select(id: String, raw: String, target: String, error: String?, revert: Boolean = false) {
            val status = when {
                raw != "pending" && raw != "waiting-creation" -> "review"
                revert -> "revert"
                else -> "pending"
            }
            val current = selected[id]
            if (current == null || current.status != "review" && (status == "review" || status == "revert"))
                selected[id] = SavedChange(status, target, error)
        }
        arrivals.forEach { select(it.flightId, it.status, "arrival", it.error) }
        services.forEach { select(it.flightId, it.status, "service:" + it.serviceRecordId, it.error) }
        tasks.forEach { select(it.flightId, it.status, "task:" + it.taskRecordId, it.error) }
        departures.forEach { select(it.flightId, it.status, "departure", it.error) }
        val occurrences = returns.map { row -> row to runCatching { row.preview(Json) }.getOrNull() }
            .sortedBy { it.second?.sequence ?: Int.MAX_VALUE }
        occurrences.forEach { (row, _) -> select(row.flightId, row.status, "returns-to-ramp:" + row.occurrenceId, row.error) }
        cancellations.forEach { select(it.flightId, it.status, "cancellation", it.error, it.operation == "revert") }
        adHoc.forEach { row ->
            val missingAircraft = row.requiresAircraftReview
            select(row.flightId, row.status, "adhoc", when {
                row.hasCreationConflict -> creationConflict
                row.requiresNumberReview && missingAircraft -> reviewBoth
                row.requiresNumberReview -> reviewNumbers
                missingAircraft -> reviewAircraft
                else -> row.error
            })
        }
        resources.forEach { select(it.flightId, it.status, "resources", it.error) }
        val arrivalsById = arrivals.associateBy { it.flightId }
        val departuresById = departures.associateBy { it.flightId }
        val cancellationsById = cancellations.associateBy { it.flightId }
        val returnsById = occurrences.mapNotNull { (row, preview) -> preview?.let { row.flightId to it } }.toMap()
        selected.mapValues { (id, row) -> row.copy(arrival = arrivalsById[id], departure = departuresById[id],
            cancellation = cancellationsById[id], lastReturn = returnsById[id]) }
    }
}

/** Project the actual queued collections for display only. Null keeps the server group; [] clears it. */
internal fun FlightDetail.withSavedResources(desired: FlightResourceCollections?, catalogs: FlightOperationsCatalogs): FlightDetail {
    if (desired == null) return this
    fun rows(saved: List<SaveFlightTaskResourceRequest>?, current: List<FlightTaskResourceRecord>, options: List<ResourceCatalogItem>) =
        saved?.map { row ->
            val catalog = options.firstOrNull { it.id.equals(row.resourceId, true) }
            val previous = current.firstOrNull { it.id == row.id && it.resourceId.equals(row.resourceId, true) }
            FlightTaskResourceRecord(row.id, row.resourceId, previous?.name ?: catalog?.name ?: "—",
                previous?.calculationType ?: catalog?.taskCalculationType() ?: if (row.quantity != null) 0 else 1,
                row.quantity, row.startUtc, row.endUtc, row.notes)
        } ?: current
    return copy(tools = rows(desired.tools, tools, catalogs.tools), materials = rows(desired.materials, materials, catalogs.materials),
        generalSupports = rows(desired.generalSupports, generalSupports, catalogs.generalSupports))
}
