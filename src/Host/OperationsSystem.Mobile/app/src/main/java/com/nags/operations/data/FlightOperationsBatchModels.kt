package com.nags.operations.data

import com.nags.operations.data.db.entities.*
import kotlinx.serialization.Serializable

@Serializable
data class FlightServiceBatchChange(val recordId: String, val input: SaveFlightServiceRequest? = null)
@Serializable
data class FlightTaskBatchChange(val recordId: String, val input: SaveFlightTaskRequest? = null)
@Serializable
data class SaveFlightOperationsBatchRequest(
    val arrival: SaveFlightArrivalRequest? = null,
    val departure: SaveFlightDepartureRequest? = null,
    val serviceChanges: List<FlightServiceBatchChange> = emptyList(),
    val taskChanges: List<FlightTaskBatchChange> = emptyList(),
    val tools: List<SaveFlightTaskResourceRequest>? = null,
    val materials: List<SaveFlightTaskResourceRequest>? = null,
    val generalSupports: List<SaveFlightTaskResourceRequest>? = null,
)

/** A null collection is omitted from the request; an empty collection removes its rows. */
@Serializable
data class FlightResourceCollections(
    val tools: List<SaveFlightTaskResourceRequest>? = null,
    val materials: List<SaveFlightTaskResourceRequest>? = null,
    val generalSupports: List<SaveFlightTaskResourceRequest>? = null,
) {
    fun retaining(previous: FlightResourceCollections?) = FlightResourceCollections(
        tools ?: previous?.tools, materials ?: previous?.materials, generalSupports ?: previous?.generalSupports,
    )

}

@Serializable
data class FlightResourceBatchChange(
    val rowVersion: String,
    val desired: FlightResourceCollections,
    val reviewed: FlightResourceCollections,
    val flightNumber: String? = null,
)

data class PendingFlightResources(
    val flightId: String,
    val owner: String,
    val changeId: String,
    val change: FlightResourceBatchChange,
    val status: String,
    val error: String?,
    val canDiscard: Boolean,
)

internal fun FlightDetail.resourceCollections() = FlightResourceCollections(
    tools.map { it.saveInput() }.sortedBy { it.id },
    materials.map { it.saveInput() }.sortedBy { it.id },
    generalSupports.map { it.saveInput() }.sortedBy { it.id },
)

internal fun FlightTaskResourceRecord.saveInput() =
    SaveFlightTaskResourceRequest(id, resourceId, quantity, startUtc, endUtc, notes).normalizedResource()

/** Private-file references and reviewed records travel with both desired and immutable attempts. */
@Serializable
data class FlightOperationsBatchInput(
    val arrival: FlightArrivalPendingEntity? = null,
    val departure: FlightDeparturePendingEntity? = null,
    val services: List<FlightServicePendingEntity> = emptyList(),
    val tasks: List<FlightTaskPendingEntity> = emptyList(),
    val resources: FlightResourceBatchChange? = null,
) {
    fun isEmpty() = arrival == null && departure == null && services.isEmpty() && tasks.isEmpty() && resources == null
    fun contains(kind: String, id: String? = null) = when (kind) {
        "arrival" -> arrival != null
        "departure" -> departure != null
        "service" -> services.any { it.serviceRecordId == id }
        "task" -> tasks.any { it.taskRecordId == id }
        "resources" -> resources != null
        else -> false
    }
    fun versions() = listOfNotNull(arrival?.rowVersion, departure?.rowVersion, resources?.rowVersion) + services.map { it.rowVersion } + tasks.map { it.rowVersion }
}

object FlightOperationsBatchLimits {
    const val MAX_INLINE_BYTES = 100L * 1024 * 1024
    const val MAX_JSON_BYTES = 150L * 1024 * 1024
}
