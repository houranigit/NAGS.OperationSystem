package com.nags.operations.ui.flights

import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightListItem
import com.nags.operations.data.FlightReturnToRampRecord
import com.nags.operations.data.SaveFlightArrivalRequest
import com.nags.operations.data.SaveFlightDepartureRequest
import com.nags.operations.data.canAddReturnToRamp
import com.nags.operations.data.db.entities.FlightArrivalPendingEntity
import com.nags.operations.data.db.entities.FlightDeparturePendingEntity
import com.nags.operations.data.requiresArrivalRemarks
import com.nags.operations.data.validationErrors
import com.nags.operations.data.visibleArrival
import com.nags.operations.data.withVisibilityReports

internal data class FlightFormWorkTarget(val key: String, val completed: Boolean)

/** Only persisted reports can advance the form. Picker values and list badges are not submissions. */
internal fun FlightDetail.workAvailable(pending: FlightArrivalPendingEntity?, saved: SaveFlightArrivalRequest?): Boolean =
    !isFlight || arrivalSubmissions.isNotEmpty() ||
        (pending?.flightId == id && pending.status == "pending" && saved != null &&
            saved.validationErrors(pending.rowVersion).isEmpty() && (!requiresArrivalRemarks() || !saved.remarks.isNullOrBlank()))

internal fun FlightDetail.queuedDepartureForReturn(
    pending: FlightDeparturePendingEntity?,
    saved: SaveFlightDepartureRequest?,
): SaveFlightDepartureRequest? = saved?.takeIf {
    pending?.flightId == id && pending.status == "pending" && pending.staffMemberId.equals(currentStaffMemberId, true)
}

/** Review previews can show a closed return before the underlying change has been accepted. */
internal fun FlightDetail.nextReturnAvailable(
    occurrences: List<FlightReturnToRampRecord>,
    needsReview: Boolean,
    pendingDeparture: SaveFlightDepartureRequest? = null,
): Boolean = !needsReview && canAddReturnToRamp(occurrences, pendingDeparture)

/** Only started entries have an active/done destination; planned placeholders remain drafts. */
internal fun FlightWorkDrafts.navigationTargets(): List<FlightFormWorkTarget> =
    services.filter { it.period.start.isNotBlank() }.map { FlightFormWorkTarget("service:${it.id}", it.period.end.isNotBlank()) } +
        tasks.filter { it.period.start.isNotBlank() }.map { FlightFormWorkTarget("task:${it.id}", it.period.end.isNotBlank()) }

/** Reuse list metadata for lifecycle/RTR, while the form's work counts navigate its current entries. */
internal fun FlightDetail.formCardSummary(listItem: FlightListItem?, targets: List<FlightFormWorkTarget>): FlightListItem =
    FlightListItem(
        id = id, customerCode = customerCode, arrivalFlightNumber = arrivalFlightNumber, departureFlightNumber = departureFlightNumber,
        customerIataCode = customerIataCode, customerName = customerName,
        stationIataCode = stationIata, operationTypeName = operationTypeName,
        scheduledArrivalUtc = scheduledArrivalUtc, scheduledDepartureUtc = scheduledDepartureUtc, scheduledLocalDate = scheduledLocalDate,
        isPerLanding = isPerLanding, isFlight = isFlight, isAdHocFlight = isAdHocFlight, aircraftTypeModel = aircraftTypeModel, customerId = customerId,
        arrivalAircraftTypeModel = visibleArrival()?.aircraftTypeModel ?: listItem?.arrivalAircraftTypeModel,
        customerLogoVersion = listItem?.customerLogoVersion, stationId = stationId,
        isMyFlight = listItem?.isMyFlight ?: false, isMyAdHocFlight = listItem?.isMyAdHocFlight ?: false,
        stationTimeZoneId = stationTimeZoneId,
        hasArrivalSubmission = if (listItem != null) listItem.hasArrivalSubmission else arrivalSubmissions.isNotEmpty(),
        hasDepartureSubmission = if (listItem != null) listItem.hasDepartureSubmission else departureSubmissions.isNotEmpty(),
        hasCancellationSubmission = if (listItem != null) listItem.hasCancellationSubmission else hasCancellationSubmission,
        hasOpenReturnToRamp = if (returnToRamps.isNotEmpty()) returnToRamps.any { it.isOpen } else listItem?.hasOpenReturnToRamp,
        latestReturnToRampSequence = returnToRamps.maxOfOrNull { it.sequence } ?: listItem?.latestReturnToRampSequence,
        activeWorkCount = targets.count { !it.completed }, completedWorkCount = targets.count { it.completed },
        latestCancellationAtUtc = listItem?.latestCancellationAtUtc,
        approvalStatus = approvalStatus, approvedByDisplayName = approvedByDisplayName,
        approvedAtUtc = approvedAtUtc, approvedReturnToRampSequence = approvedReturnToRampSequence,
    ).let { summary ->
        if (listItem == null) summary.withVisibilityReports(this) else summary.copy(
            latestDepartureAtUtc = listItem.latestDepartureAtUtc,
            latestReturnToRampDepartureAtUtc = listItem.latestReturnToRampDepartureAtUtc,
            visibilityPolicyVersion = listItem.visibilityPolicyVersion,
        )
    }
