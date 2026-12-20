package com.nags.operations.data

import java.time.ZoneId
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonIgnoreUnknownKeys

/** Derive display from the saved parts only. An older cached flightNumber is historical. */
internal fun formatFlightNumber(code: String?, arrival: String?, departure: String?): String? {
    val numbers = when {
        arrival.isNullOrEmpty() -> departure?.takeIf(String::isNotEmpty)
        departure.isNullOrEmpty() -> arrival
        else -> "$arrival/$departure"
    }
    val prefix = code?.takeIf(String::isNotEmpty)?.uppercase() ?: return numbers
    return if (numbers == null) prefix else "$prefix $numbers"
}

@Serializable
internal data class FlightDetailsBatch(val items: List<FlightDetail>, val missingFlightIds: List<String>)

/** The mobile feed is restricted by station, membership and operational visibility. */
@Serializable
data class FlightPage(
    val items: List<FlightListItem> = emptyList(),
    val page: Int = 1,
    val pageSize: Int = 20,
    val totalCount: Long = 0,
    val totalPages: Int = 0,
    val hasPreviousPage: Boolean = false,
    val hasNextPage: Boolean = false,
    @kotlinx.serialization.Transient val fromCache: Boolean = false,
    val stationId: String? = null,
    val asOfUtc: String? = null,
    val windowStartUtc: String? = null,
    val windowEndUtc: String? = null,
    val searchBrowse: Boolean = false,
)

// Restored UI snapshots may contain the retired combined number.
@OptIn(ExperimentalSerializationApi::class)
@JsonIgnoreUnknownKeys
@Serializable
data class FlightListItem(
    val id: String,
    val arrivalFlightNumber: String? = null,
    val customerIataCode: String? = null,
    val customerName: String,
    val stationIataCode: String,
    val operationTypeName: String? = null,
    val scheduledArrivalUtc: String? = null,
    val scheduledDepartureUtc: String? = null,
    val isPerLanding: Boolean,
    val aircraftTypeModel: String? = null,
    val customerId: String? = null,
    val customerLogoVersion: String? = null,
    val stationId: String? = null,
    val isMyFlight: Boolean = false,
    val isMyAdHocFlight: Boolean = false,
    val stationTimeZoneId: String,
    // Missing metadata in older snapshots remains distinguishable from a current server's false.
    val hasArrivalSubmission: Boolean? = null,
    val hasDepartureSubmission: Boolean? = null,
    val hasCancellationSubmission: Boolean? = null,
    // Current-cycle summaries are unknown in snapshots from an older API.
    val hasOpenReturnToRamp: Boolean? = null,
    val latestReturnToRampSequence: Int? = null,
    val activeWorkCount: Int? = null,
    val completedWorkCount: Int? = null,
    val latestCancellationAtUtc: String? = null,
    val isAdHocFlight: Boolean = false,
    val createdByUserId: String? = null,
    val createdByDisplayName: String? = null,
    val lastInteractionAtUtc: String? = null,
    val latestDepartureAtUtc: String? = null,
    val latestReturnToRampDepartureAtUtc: String? = null,
    // Missing evidence in older snapshots keeps the earlier schedule-only visibility rule.
    val visibilityPolicyVersion: Int? = null,
    val approvalStatus: String = "NotApproved",
    val approvedByDisplayName: String? = null,
    val approvedAtUtc: String? = null,
    val approvedReturnToRampSequence: Int = 0,
    val isFlight: Boolean = true,
    val scheduledLocalDate: String? = null,
    val arrivalAircraftTypeModel: String? = null,
    val customerCode: String? = null,
    val departureFlightNumber: String? = null,
) {
    init { ZoneId.of(stationTimeZoneId) }

    val flightNumber: String? get() = formatFlightNumber(customerCode, arrivalFlightNumber, departureFlightNumber)
    val isApprovalLocked: Boolean get() = approvalLocksFlight(approvalStatus)

    /** Search either leg, with or without its saved customer code and separating space. */
    internal fun matchesFlightNumber(query: String): Boolean {
        val compact = query.replace(" ", "").replace("-", "")
        if (compact.isEmpty()) return query.isBlank()
        return flightNumber?.replace(" ", "")?.contains(compact, ignoreCase = true) == true ||
            (departureFlightNumber != null && (customerCode.orEmpty() + departureFlightNumber).contains(compact, ignoreCase = true))
    }

    internal val displayAircraftTypeModel: String?
        get() = arrivalAircraftTypeModel?.takeIf { it.isNotBlank() }
            ?: aircraftTypeModel?.takeIf { it.isNotBlank() }
}

@Serializable
data class PlannedService(
    val serviceId: String,
    val name: String,
    val isAircraftPerLanding: Boolean,
)

@Serializable
data class AssignedEmployee(
    val staffMemberId: String,
    val fullName: String,
    val employeeId: String,
)

@OptIn(ExperimentalSerializationApi::class)
@JsonIgnoreUnknownKeys
@Serializable
data class FlightDetail(
    val id: String,
    val arrivalFlightNumber: String? = null,
    val customerId: String,
    val customerIataCode: String? = null,
    val customerName: String,
    val stationId: String,
    val stationIata: String,
    val stationName: String,
    val operationTypeId: String? = null,
    val operationTypeName: String? = null,
    val aircraftTypeId: String? = null,
    val aircraftTypeModel: String? = null,
    val scheduledArrivalUtc: String? = null,
    val scheduledDepartureUtc: String? = null,
    val isPerLanding: Boolean,
    val plannedServices: List<PlannedService> = emptyList(),
    val assignedEmployees: List<AssignedEmployee> = emptyList(),
    val createdAtUtc: String,
    val updatedAtUtc: String? = null,
    val rowVersion: String,
    val arrivalSubmissions: List<FlightArrivalSubmission> = emptyList(),
    val departureSubmissions: List<FlightDepartureSubmission> = emptyList(),
    val currentStaffMemberId: String? = null,
    val canSaveArrival: Boolean = false,
    val canSaveDeparture: Boolean = false,
    val hasCancellationSubmission: Boolean = false,
    val stationTimeZoneId: String,
    @kotlinx.serialization.Transient val fromCache: Boolean = false,
    val cancellationSubmissions: List<FlightCancellationSubmission> = emptyList(),
    val canSaveCancellation: Boolean = false,
    val services: List<FlightServiceRecord> = emptyList(),
    val canSaveServices: Boolean = false,
    val allowedServiceIds: List<String>? = null,
    val tasks: List<FlightTaskRecord> = emptyList(),
    val canSaveTasks: Boolean = false,
    val isAdHocFlight: Boolean = operationTypeId.equals(ADHOC_OPERATION_TYPE_ID, ignoreCase = true),
    val createdByUserId: String? = null,
    val createdByDisplayName: String? = null,
    val canEditFlightDetails: Boolean = false,
    val isUnassignedSearchFlight: Boolean = false,
    val canAddServices: Boolean? = null,
    val canAddTasks: Boolean? = null,
    val returnToRamps: List<FlightReturnToRampRecord> = emptyList(),
    val canSaveReturnsToRamp: Boolean = false,
    val lastReturnToRampSequence: Int = 0,
    val canShare: Boolean = false,
    val approvalStatus: String = "NotApproved",
    val approvedByDisplayName: String? = null,
    val approvedAtUtc: String? = null,
    val approvedReturnToRampSequence: Int = 0,
    val isFlight: Boolean = true,
    val scheduledLocalDate: String? = null,
    val isAutoClosed: Boolean = false,
    val tools: List<FlightTaskResourceRecord> = emptyList(),
    val materials: List<FlightTaskResourceRecord> = emptyList(),
    val generalSupports: List<FlightTaskResourceRecord> = emptyList(),
    val canSaveFlightResources: Boolean = false,
    val nonFlightWorkOrderSubmittedAtUtc: String? = null,
    val canDelete: Boolean = false,
    val customerCode: String? = null,
    val departureFlightNumber: String? = null,
) {
    init { ZoneId.of(stationTimeZoneId) }

    val flightNumber: String? get() = formatFlightNumber(customerCode, arrivalFlightNumber, departureFlightNumber)
    val isApprovalLocked: Boolean get() = approvalLocksFlight(approvalStatus)
    val canEditWorkOrderResources: Boolean get() = canSaveFlightResources && !isApprovalLocked && !hasCancellationSubmission
    val hasWorkOrderResources: Boolean get() = tools.isNotEmpty() || materials.isNotEmpty() || generalSupports.isNotEmpty()
}

private fun approvalLocksFlight(status: String): Boolean = status == "Approved" || status == "PendingRtr"

@Serializable
data class InviteEmployeesRequest(val staffMemberIds: List<String>)
