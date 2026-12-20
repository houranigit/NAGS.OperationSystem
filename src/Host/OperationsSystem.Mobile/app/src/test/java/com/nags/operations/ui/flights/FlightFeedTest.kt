package com.nags.operations.ui.flights

import com.nags.operations.data.FlightCategory
import com.nags.operations.data.FlightListItem
import com.nags.operations.data.FlightReturnToRampRecord
import com.nags.operations.data.api.OperationTypeOption
import org.junit.Assert.*
import org.junit.Test

class FlightFeedTest {
    private val assigned = FlightListItem(id = "flight-1", customerCode = "RJ", arrivalFlightNumber = "123", customerName = "ROYAL JORDANIAN",
        customerIataCode = "RJ", stationIataCode = "MED", operationTypeName = "SCHEDULE", isPerLanding = false,
        isMyFlight = true, stationTimeZoneId = "Asia/Riyadh", scheduledArrivalUtc = "2026-12-16T22:00:00Z")

    @Test fun meIncludesOnlyMyScheduledAssignmentsAndRecordsICreated() {
        val others = assigned.copy(id = "assignedAdHoc", isAdHocFlight = true, isMyAdHocFlight = true,
            createdByUserId = "other")
        val created = others.copy(id = "created", createdByUserId = "OWNER", isMyFlight = false)
        val nonFlight = created.copy(id = "nonFlight", isFlight = false)
        val landing = assigned.copy(id = "landing", isPerLanding = true)
        val register = listOf(assigned, others, created, nonFlight, landing, created.copy(id = "old", createdByUserId = null))
        assertEquals(listOf(assigned, created, nonFlight), FlightFeed.Me.merge(register, emptyList(), "owner"))
        assertEquals(FlightCategory.NonFlights, nonFlight.feedCategory)
        assertFalse(landing.assignedToMe())
        assertFalse(created.createdByMe(null))
    }

    @Test fun stationIncludesOtherScheduledFlightsAndPreservesMyAssignmentWhenFeedsOverlap() {
        val unassigned = assigned.copy(id = "other", isMyFlight = false, scheduledArrivalUtc = "2026-12-17T11:00:00Z")
        val search = listOf(unassigned, assigned.copy(isMyFlight = false))
        assertEquals(listOf(unassigned, assigned), FlightFeed.Station.merge(listOf(assigned), search, "owner"))
    }

    @Test fun filtersMatchAnyWithinAGroupAndRequireEveryActiveGroup() {
        val catalog = listOf(OperationTypeOption("sched", "Schedule"), OperationTypeOption("extra", "Extra"))
        val status = FlightCardReportStatus.OnGround
        val change = SavedChange("revert", "cancellation", null)
        val filters = FlightFilters(operations = setOf("sched", "extra"), roles = setOf("created", "assigned"),
            sync = setOf("pending"), statuses = setOf("Scheduled", "OnGround"))
        assertTrue(filters.matches(assigned, "owner", catalog, status, change))
        assertFalse(filters.matches(assigned.copy(isMyFlight = false), "owner", catalog, status, change))
        assertFalse(filters.matches(assigned, "owner", catalog, status, change.copy(status = "review")))
        assertFalse(filters.matches(assigned, "owner", catalog, status, null))
        assertFalse(filters.matches(assigned, "owner", catalog, FlightCardReportStatus.Departed, change))
        assertFalse(filters.copy(operations = setOf("extra")).matches(assigned, "owner", catalog, status, change))
        assertTrue(FlightFilters().matches(assigned, "owner", emptyList(), status, null))
    }

    @Test fun historyUsesMostRecentActionInStationTimeAndNormalGroupsUseLocalDateWhenStaMissing() {
        val older = assigned.copy(lastInteractionAtUtc = "2026-12-17T20:00:00Z")
        val newer = assigned.copy(id = "recent", scheduledArrivalUtc = null, scheduledLocalDate = "2026-12-15",
            lastInteractionAtUtc = "2026-12-17T21:01:00Z")
        val history = FlightFeed.History.merge(listOf(older, newer), emptyList(), "owner")
        assertEquals(listOf("date:Asia/Riyadh:2026-12-18", "recent", "date:Asia/Riyadh:2026-12-17", "flight-1"),
            flightDiscoveryRows(history, groupDates = true, history = true).map { it.key })
        assertEquals("date:Asia/Riyadh:2026-12-15", flightDiscoveryRows(history, groupDates = true).first().key)
    }

    @Test fun queuedCorrectionsKeepTheLatestOperationalCycleVisible() {
        val departed = assigned.copy(hasDepartureSubmission = true, latestReturnToRampSequence = 2,
            hasOpenReturnToRamp = false, completedWorkCount = 4)
        val arrival = "2026-12-17T15:00:00Z"
        val saved = FlightReturnToRampRecord("one", 1, arrival, "employee", "Recipient",
            createdByUserId = "owner", createdAtUtc = arrival)
        val earlier = SavedChange("review", "returns-to-ramp:one", null, lastReturn = saved)
        assertEquals(departed, earlier.project(departed))
        val latest = earlier.copy(target = "returns-to-ramp:three", lastReturn = saved.copy(id = "three", sequence = 3))
        val projected = latest.project(departed)
        assertEquals(3, projected.latestReturnToRampSequence)
        assertEquals(0, projected.completedWorkCount)
        assertEquals(FlightCardReportStatus.ReturnedToRamp, projected.cardReportStatus())
    }

    @Test fun searchHandlesPunctuationAndCustomerCaseWithoutBroadeningUnrelatedResults() {
        assertTrue(assigned.matchesFeedQuery("rj-123"))
        assertTrue(assigned.matchesFeedQuery(" Royal Jordanian "))
        assertTrue(assigned.matchesFeedQuery("flight-1"))
        assertFalse(assigned.matchesFeedQuery("rj 222"))
        val changed = assigned.copy(customerCode = "XY", departureFlightNumber = "0008")
        assertTrue(changed.matchesFeedQuery("xy123/0008"))
        assertTrue(changed.matchesFeedQuery("xy-0008"))
        assertFalse(changed.matchesFeedQuery("rj123"))
    }
}
