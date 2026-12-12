package com.nags.operations.data.repo

import com.nags.operations.data.FlightDetail

/** A partial acknowledgment of work locks AdHoc details but preserves the server's work permissions. */
internal fun FlightDetail.restrictCapabilitiesAfterKnownWork(): FlightDetail {
    if (!isAdHocFlight || !canEditFlightDetails) return this
    val hasWork = arrivalSubmissions.isNotEmpty() || departureSubmissions.isNotEmpty() ||
        services.isNotEmpty() || tasks.isNotEmpty() || hasWorkOrderResources || hasCancellationSubmission || cancellationSubmissions.isNotEmpty()
    return if (hasWork) copy(canEditFlightDetails = false) else this
}
