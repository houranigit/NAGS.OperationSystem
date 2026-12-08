package com.nags.operations.data

import java.time.ZoneId
import java.util.Locale
import kotlinx.serialization.Serializable

@Serializable
data class AdHocFlightInput(
    val customerId: String,
    val flightNumber: String? = null,
    val scheduledArrivalUtc: String? = null,
    val scheduledDepartureUtc: String? = null,
    val isFlight: Boolean = true,
) {
    fun normalized() = copy(
        flightNumber = flightNumber?.trim()?.uppercase(Locale.ROOT)?.takeIf(String::isNotEmpty),
        scheduledArrivalUtc = normalizedPlanningTime(scheduledArrivalUtc),
        scheduledDepartureUtc = normalizedPlanningTime(scheduledDepartureUtc),
    )

    fun validationMessage(): String? {
        val arrival = scheduledArrivalUtc?.let { runCatching { parseFlightInstant(it) }.getOrNull() }
        val departure = scheduledDepartureUtc?.let { runCatching { parseFlightInstant(it) }.getOrNull() }
        return when {
            !validArrivalId(customerId) -> "Select a customer."
            isFlight && flightNumber.isNullOrBlank() -> "Enter a flight number."
            (flightNumber?.length ?: 0) > 12 -> "Flight number must be at most 12 characters."
            (isFlight || scheduledArrivalUtc != null) && arrival == null -> "Choose a valid scheduled arrival."
            (isFlight || scheduledDepartureUtc != null) && departure == null -> "Choose a valid scheduled departure."
            arrival != null && departure != null && departure < arrival -> "Scheduled departure cannot be before scheduled arrival."
            else -> null
        }
    }

    private fun normalizedPlanningTime(value: String?): String? = value?.let {
        runCatching { parseFlightInstant(it).toString() }.getOrDefault(it)
    }
}

internal fun FlightDetail.adHocPlanningInput() =
    AdHocFlightInput(customerId, flightNumber, scheduledArrivalUtc, scheduledDepartureUtc, isFlight).normalized()

/** Explicit Operations grants for a new flight; never inferred from another flight's assignment. */
@Serializable
data class AdHocFlightContext(val stationId: String, val stationIata: String, val stationName: String,
    val stationTimeZoneId: String, val currentStaffMemberId: String, val canCreate: Boolean,
    val canSaveArrival: Boolean, val canSaveDeparture: Boolean, val canSaveServices: Boolean,
    val canSaveTasks: Boolean, val allowedServiceIds: List<String>, val asOfUtc: String,
    val windowStartUtc: String, val windowEndUtc: String, val stationCity: String? = null,
    val canSaveFlightResources: Boolean = false) {
    fun isValid() = validArrivalId(stationId) && validArrivalId(currentStaffMemberId) &&
        runCatching { ZoneId.of(stationTimeZoneId); FlightScope(stationId, asOfUtc, windowStartUtc, windowEndUtc).isValid() }.getOrDefault(false)
}

internal const val LOCAL_ADHOC_VERSION = "AAAAAAAAAAA="
internal const val ADHOC_OPERATION_TYPE_ID = "30000000-0000-0000-0000-000000000001"
