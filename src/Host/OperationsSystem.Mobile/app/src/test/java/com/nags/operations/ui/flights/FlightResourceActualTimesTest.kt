package com.nags.operations.ui.flights

import com.nags.operations.data.*
import java.time.ZoneId
import org.junit.Assert.*
import org.junit.Test

class FlightResourceActualTimesTest {
    private val zone = ZoneId.of("Asia/Riyadh")
    private val atd = "2026-12-18T22:55:00Z" // 01:55 at the station, next day.
    private fun timed(name: String, from: String = "01:50", to: String? = null) =
        FlightResourceDraft(id = name, resourceName = name, calculationType = 1,
            period = FlightWorkPeriod("2026-12-19T$from", to?.let { "2026-12-19T$it" }.orEmpty()))

    @Test fun departureClosesOnlyStartedDurationRowsAndOnlySendsChangedCollections() {
        val open = timed("Towbar")
        val late = timed("Lift", to = "02:00")
        val early = timed("Truck", to = "01:52")
        val quantity = timed("Oil").copy(calculationType = 0, quantity = "2")
        val blank = timed("Blank").copy(period = FlightWorkPeriod())
        val before = FlightResourceDrafts(listOf(open, blank), listOf(quantity), listOf(late, early))
        val adjusted = before.fitDeparture(atd, zone)
        val changes = adjusted.drafts.inputs(zone).changedSince(before.inputs(zone))
        assertNull(adjusted.conflict)
        assertEquals(2, adjusted.edits.size)
        assertEquals(open.period.start, adjusted.drafts.tools.first().period.start)
        assertEquals(atd, changes.tools!!.single { it.id == open.id }.endUtc)
        assertEquals(atd, changes.generalSupports!!.single { it.id == late.id }.endUtc)
        assertNull(changes.materials)
        assertEquals(early, adjusted.drafts.generalSupports.last())
        assertEquals(blank, adjusted.drafts.tools.last())
        assertEquals(before, adjusted.drafts.undoDeparture(adjusted.edits))
    }

    @Test fun aLaterStartIdentifiesTheResourceAndDoesNotPreventOtherClosures() {
        val late = timed("Hydraulic cart", to = "02:00")
        val open = timed("Open cart")
        val valid = timed("Lift", from = "01:35")
        val before = FlightResourceDrafts(listOf(late), listOf(valid), listOf(open))
        val adjusted = before.fitDeparture("2026-12-18T22:40:00Z", zone)
        assertEquals(late, adjusted.conflict)
        assertEquals(listOf(late), adjusted.drafts.tools)
        assertEquals(listOf(open), adjusted.drafts.generalSupports)
        assertEquals("2026-12-19T01:40", adjusted.drafts.materials.single().period.end)
        assertEquals(1, adjusted.edits.size)
        assertEquals(open, before.copy(tools = emptyList()).fitDeparture("2026-12-18T22:40:00Z", zone).conflict)
    }

    @Test fun revisingDepartureRestoresOriginalHoursButKeepsSubsequentManualChanges() {
        val tool = timed("Lift", from = "01:55")
        val material = timed("Supply", to = "02:00").copy(id = tool.id)
        val before = FlightResourceDrafts(listOf(tool), listOf(material), emptyList())
        val adjusted = before.fitDeparture(atd, zone)
        assertNull(adjusted.conflict)
        assertEquals(tool.period.start, adjusted.drafts.tools.single().period.end)
        assertEquals(before, adjusted.drafts.undoDeparture(adjusted.edits))
        val edited = material.copy(period = material.period.copy(end = "2026-12-19T01:53"))
        val restored = adjusted.drafts.copy(materials = listOf(edited)).undoDeparture(adjusted.edits)
        val later = restored.fitDeparture("2026-12-18T23:15:00Z", zone).drafts
        assertEquals("2026-12-19T02:15", later.tools.single().period.end)
        assertEquals(edited, later.materials.single())
        assertEquals(restored, restored.fitDeparture(null, zone).drafts)
    }

    @Test fun correctingDepartureClosesThePendingResourceWithoutLosingItsReviewedVersionOrNotes() {
        val saved = FlightTaskResourceRecord("row", "tool", "Lift", 1, startUtc = "2026-12-18T22:20:00Z")
        val flight = FlightDetail("flight", customerId = "customer", customerName = "Airline", stationId = "station",
            stationIata = "RUH", stationName = "Riyadh", stationTimeZoneId = zone.id, isPerLanding = false,
            createdAtUtc = "2026-12-18T21:00:00Z", rowVersion = "AAAAAAAAAAI=", canSaveFlightResources = true,
            tools = listOf(saved))
        val local = saved.saveInput().copy(startUtc = "2026-12-18T22:30:00Z", notes = "Offline note")
        val change = FlightResourceBatchChange("AAAAAAAAAAE=", FlightResourceCollections(tools = listOf(local)),
            flight.resourceCollections())
        val pending = PendingFlightResources(flight.id, "owner", "change", change, "pending", null, true)
        fun correct(resource: PendingFlightResources) = actualWorkCorrection(flight, false, atd, zone,
            emptyList(), emptyList(), pendingResources = resource)

        val correction = correct(pending)
        assertNull(correction.error)
        assertTrue(correction.hasChanges)
        val result = requireNotNull(correction.resourceChange)
        assertEquals(change.rowVersion, result.rowVersion)
        assertEquals(change.reviewed, result.reviewed)
        assertEquals(FlightResourceCollections(tools = listOf(local.copy(endUtc = atd))), result.desired)
        val blocked = correct(pending.copy(status = "conflict"))
        assertNotNull(blocked.error)
        assertNull(blocked.resourceChange)
    }
}
