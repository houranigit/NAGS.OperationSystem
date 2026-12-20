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

/** Old intent was serialized with defaults, including the single number even when null.
 * Never infer the new legs from that value or retry the old request automatically. */
internal val AdHocFlightPendingEntity.requiresNumberReview: Boolean
    get() = status != "acknowledged" && "\"flightNumber\"" in inputJson

/** Older unsent creates need a selection. Resolve an uncertain upload first using its frozen request. */
internal val AdHocFlightPendingEntity.requiresAircraftReview: Boolean
    get() {
        if (status == "acknowledged" || materializedDetailJson != null || hasCreationConflict ||
            (attemptInputJson != null && !attemptRejected && !requiresNumberReview)) return false
        val input = runCatching { Json.parseToJsonElement(inputJson).jsonObject }.getOrNull() ?: return false
        return (input["isFlight"] as? JsonPrimitive)?.content != "false" &&
            !validArrivalId((input["aircraftTypeId"] as? JsonPrimitive)?.content)
    }

internal val AdHocFlightPendingEntity.requiresPlanningReview: Boolean
    get() = requiresNumberReview || requiresAircraftReview

// Keep the stable server code on the queue row. A conflict does not prove the prior upload failed.
internal const val ADHOC_ID_CONFLICT = "Operations.AdHoc.IdConflict"
internal val AdHocFlightPendingEntity.hasCreationConflict: Boolean
    get() = status == "failed" && error == ADHOC_ID_CONFLICT

internal fun ApiException.isCreationIdConflict(): Boolean = statusCode == 409 &&
    runCatching { (Json.parseToJsonElement(body).jsonObject["code"] as? JsonPrimitive)?.content }.getOrNull() == ADHOC_ID_CONFLICT

internal enum class AdHocFlightNumberError(val message: String) {
    InvalidCode("Use up to 2 letters or digits for the customer code."),
    ArrivalRequired("Enter the arrival flight number."),
    InvalidArrival("Use 1–4 digits for the arrival flight number."),
    InvalidDeparture("Use 1–4 digits for the departure flight number.")
}

internal const val CUSTOMER_CODE_MAX_LENGTH = 2
internal const val FLIGHT_NUMBER_MAX_LENGTH = 4

internal fun isFlightNumberInput(value: String) = value.length <= FLIGHT_NUMBER_MAX_LENGTH && value.all { it in '0'..'9' }
internal fun isCustomerCodeInput(value: String) = value.length <= CUSTOMER_CODE_MAX_LENGTH && value.all { it in '0'..'9' || it in 'A'..'Z' || it in 'a'..'z' }

@Serializable
data class AdHocFlightInput(
    val customerId: String,
    val customerCode: String? = null,
    val arrivalFlightNumber: String? = null,
    val departureFlightNumber: String? = null,
    val scheduledArrivalUtc: String? = null,
    val scheduledDepartureUtc: String? = null,
    val isFlight: Boolean = true,
    val arrivalWarningConfirmation: String? = null,
    val aircraftTypeId: String? = null,
    val aircraftTypeChanged: Boolean = false,
) {
    val flightNumber: String? get() = formatFlightNumber(customerCode, arrivalFlightNumber, departureFlightNumber)

    // Confirmation and the explicit clear flag travel with a request, not the flight identity.
    internal fun planningOnly() = copy(arrivalWarningConfirmation = null, aircraftTypeChanged = false)

    internal fun requiresAircraft(flight: FlightDetail?) = isFlight &&
        (flight == null || flight.rowVersion == LOCAL_ADHOC_VERSION || flight.aircraftTypeId != null)

    internal fun invalidAircraft(flight: FlightDetail?) =
        if (aircraftTypeId == null) requiresAircraft(flight) else !validArrivalId(aircraftTypeId)

    fun normalized() = copy(
        customerCode = customerCode?.uppercase(Locale.ROOT)?.takeIf(String::isNotEmpty),
        arrivalFlightNumber = arrivalFlightNumber?.takeIf(String::isNotEmpty),
        departureFlightNumber = departureFlightNumber?.takeIf(String::isNotEmpty),
        scheduledArrivalUtc = normalizedPlanningTime(scheduledArrivalUtc),
        scheduledDepartureUtc = normalizedPlanningTime(scheduledDepartureUtc),
    )

    internal fun flightNumberError(flight: FlightDetail?): AdHocFlightNumberError? {
        val unchanged = flight != null && flight.rowVersion != LOCAL_ADHOC_VERSION && customerId == flight.customerId &&
            isFlight == flight.isFlight && customerCode == flight.customerCode &&
            arrivalFlightNumber == flight.arrivalFlightNumber && departureFlightNumber == flight.departureFlightNumber
        return when {
            !isCustomerCodeInput(customerCode.orEmpty()) -> AdHocFlightNumberError.InvalidCode
            isFlight && !unchanged && arrivalFlightNumber.isNullOrEmpty() -> AdHocFlightNumberError.ArrivalRequired
            !isFlightNumberInput(arrivalFlightNumber.orEmpty()) -> AdHocFlightNumberError.InvalidArrival
            !isFlightNumberInput(departureFlightNumber.orEmpty()) -> AdHocFlightNumberError.InvalidDeparture
            else -> null
        }
    }

    fun validationMessage(flight: FlightDetail? = null, reviewedNumbers: Boolean = false): String? {
        val numberError = flightNumberError(flight.takeUnless { reviewedNumbers })
        val arrival = scheduledArrivalUtc?.let { runCatching { parseFlightInstant(it) }.getOrNull() }
        val departure = scheduledDepartureUtc?.let { runCatching { parseFlightInstant(it) }.getOrNull() }
        return when {
            !validArrivalId(customerId) -> "Select a customer."
            numberError != null -> numberError.message
            invalidAircraft(flight) -> "Select a scheduled aircraft type."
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
    AdHocFlightInput(customerId, customerCode, arrivalFlightNumber, departureFlightNumber,
        scheduledArrivalUtc, scheduledDepartureUtc, isFlight, aircraftTypeId = aircraftTypeId).normalized()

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
