package com.nags.operations.data

import com.nags.operations.data.db.entities.AdHocFlightPendingEntity
import java.time.ZoneId
import java.util.Locale
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject

@Serializable
internal data class DuplicateFlight(
    val message: String,
    val existingFlightId: String? = null,
    val existingFlightNumber: String? = null,
    val existingFlightCategory: String? = null,
    val arrivalWarningConfirmation: String? = null,
)

internal class DuplicateFlightException(val duplicate: DuplicateFlight) : IllegalStateException(duplicate.message)

private const val DUPLICATE_FLIGHT_MESSAGE = "A flight already exists for this customer, station and scheduled arrival time."

internal fun ApiException.duplicateFlight(flightId: String): DuplicateFlight? {
    if (statusCode != 409) return null
    val problem = runCatching { Json.parseToJsonElement(body).jsonObject }.getOrNull() ?: return null
    fun text(key: String) = (problem[key] as? JsonPrimitive)?.takeIf { it.isString }?.content?.takeIf(String::isNotBlank)
    val confirmation = when (text("code")) {
        "Operations.Flight.DuplicateArrival" -> null
        "Operations.Flight.NearbyArrival" -> text("arrivalWarningConfirmation")
        else -> return null
    }
    val message = text("detail") ?: if (confirmation == null) DUPLICATE_FLIGHT_MESSAGE
        else "A flight for this customer at this station is scheduled to arrive within 30 minutes of this arrival."
    val notice = DuplicateFlight(message, arrivalWarningConfirmation = confirmation)
    val id = text("existingFlightId")
    val category = text("existingFlightCategory")
    if (!validArrivalId(id) || id.equals(flightId, ignoreCase = true) ||
        category !in setOf("MyFlights", "PerLanding", "AdHoc", "Search")) return notice
    return notice.copy(existingFlightId = id, existingFlightNumber = text("existingFlightNumber"), existingFlightCategory = category)
}

/** Only duplicate failures carry structured data. Older and unrelated error values remain plain text. */
internal val AdHocFlightPendingEntity.duplicateFlight: DuplicateFlight?
    get() = error?.takeIf { status == "conflict" }?.let {
        runCatching { Json.decodeFromString<DuplicateFlight>(it) }.getOrElse { DuplicateFlight(DUPLICATE_FLIGHT_MESSAGE) }
    }

private val flightIdentifier = Regex("[0-9]{1,4}(?:/[0-9]{1,4})?|[0-9]*[A-Za-z][A-Za-z0-9]*")
private val numericFlightNumber = Regex("[0-9]{1,4}(?:[A-Za-z]|/[0-9]{1,4})?")

internal enum class AdHocFlightNumberError(val message: String) {
    Required("Enter a flight number."),
    InvalidFormat("Use letters with optional digits, 1–4 digits, or a route such as 1234/1234. Spaces are not allowed."),
    TooLong("Flight number must be at most 12 characters including the customer code.")
}

@Serializable
data class AdHocFlightInput(
    val customerId: String,
    val flightNumber: String? = null,
    val scheduledArrivalUtc: String? = null,
    val scheduledDepartureUtc: String? = null,
    val isFlight: Boolean = true,
    val arrivalWarningConfirmation: String? = null,
) {
    // Confirmation travels with a queued request, but is never part of the flight's identity.
    internal fun planningOnly() = copy(arrivalWarningConfirmation = null)

    fun normalized() = copy(
        flightNumber = flightNumber?.trim()?.uppercase(Locale.ROOT)?.takeIf(String::isNotEmpty),
        scheduledArrivalUtc = normalizedPlanningTime(scheduledArrivalUtc),
        scheduledDepartureUtc = normalizedPlanningTime(scheduledDepartureUtc),
    )

    internal fun flightNumberError(flight: FlightDetail?): AdHocFlightNumberError? {
        if (flightNumber.isNullOrBlank()) return if (isFlight) AdHocFlightNumberError.Required else null
        // An existing number may predate the scheduling rules. Keep unrelated work editable.
        if (flight != null && flight.rowVersion != LOCAL_ADHOC_VERSION && customerId.equals(flight.customerId, ignoreCase = true) &&
            flightNumber.equals(flight.flightNumber, ignoreCase = true)) return null
        if (flightNumber.length > 12) return AdHocFlightNumberError.TooLong
        if (flightNumber.any { it.code > 127 }) return AdHocFlightNumberError.InvalidFormat

        val prefix = flight?.customerIataCode.orEmpty().trim()
        val identifier = if (prefix.isNotEmpty() && flightNumber.startsWith(prefix, ignoreCase = true)) {
            val suffix = flightNumber.drop(prefix.length)
            // A code such as 12 can also be the first leg of the complete route 12/1.
            if (flightIdentifier.matches(suffix) || !numericFlightNumber.matches(flightNumber)) suffix else flightNumber
        } else flightNumber
        return when {
            !flightIdentifier.matches(identifier) -> AdHocFlightNumberError.InvalidFormat
            prefix.length + identifier.length > 12 -> AdHocFlightNumberError.TooLong
            else -> null
        }
    }

    fun validationMessage(flight: FlightDetail? = null): String? {
        val numberError = flightNumberError(flight)
        val arrival = scheduledArrivalUtc?.let { runCatching { parseFlightInstant(it) }.getOrNull() }
        val departure = scheduledDepartureUtc?.let { runCatching { parseFlightInstant(it) }.getOrNull() }
        return when {
            !validArrivalId(customerId) -> "Select a customer."
            numberError != null -> numberError.message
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
