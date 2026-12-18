package com.nags.operations.ui.flights

import com.nags.operations.data.SaveFlightArrivalRequest
import com.nags.operations.data.SaveFlightDepartureRequest
import com.nags.operations.data.mergeArrivalReview
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.time.Instant
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FlightReviewComparisonTest {
    private val station = ZoneId.of("Asia/Amman")

    @Test fun reviewWithoutAnOnlineActualShowsTheEntireSavedRecordAndKeepsSparseOriginsForOnlineMerges() {
        val arrival = SaveFlightArrivalRequest("2026-12-18T17:19:00Z", "aircraft", "HZ-ABC", "W-123", "Inspect")
        val source = SaveFlightArrivalRequest(arrival.ata, "", "", remarks = arrival.remarks)
        fun load(online: Boolean) = checkNotNull(actualEditorInput<SaveFlightArrivalRequest>(
            Json.encodeToString(arrival), Json.encodeToString(source), online))
        assertEquals(arrival, load(false))
        val latest = arrival.copy(ata = "2026-12-18T17:21:00Z", aircraftTailNumber = "HZ-NEW",
            customerWorkReferenceNumber = "W-456", remarks = "Online")
        assertEquals(latest.copy(ata = arrival.ata, remarks = arrival.remarks), mergeArrivalReview(latest, load(true)))

        val departure = SaveFlightDepartureRequest("2026-12-18T19:19:00Z", remarks = "Complete")
        assertEquals(departure, actualEditorInput<SaveFlightDepartureRequest>(Json.encodeToString(departure),
            Json.encodeToString(departure.copy(remarks = null)), mergeWithOnline = false))
    }

    @Test fun missingArrivalShowsTheScheduleWindowLimitedByTheFirstSavedWork() {
        val drafts = FlightWorkDrafts(services = listOf(
            FlightServiceDraft(period = FlightWorkPeriod("2026-12-18T20:19")),
            FlightServiceDraft(period = FlightWorkPeriod()),
        ))
        val times = arrivalReviewTimes("2026-12-19T07:10+03:00", drafts, "2026-12-19T05:10Z", ZoneId.of("Asia/Riyadh"))
        assertEquals(Instant.parse("2026-12-18T05:10:00Z"), times.earliest)
        assertEquals(Instant.parse("2026-12-18T17:19:00Z"), times.firstWork)
        assertEquals(times.firstWork, times.latest)
    }

    @Test fun arrivalReviewRespectsEmployeeStartsAndDoesNotInferAMissingTime() {
        val employee = FlightEmployeeDraft(period = FlightWorkPeriod("2026-12-18T09:30"))
        val work = FlightWorkDrafts(tasks = listOf(FlightTaskDraft(
            period = FlightWorkPeriod("2026-12-18T09:35"), employees = listOf(employee))))
        val times = arrivalReviewTimes(null, work, "2026-12-18T06:20Z", station)
        assertEquals(Instant.parse("2026-12-18T06:30:00Z"), times.firstWork)
        assertEquals(times.departure, times.latest)
        assertEquals(null, times.earliest)
        assertEquals(null, arrivalReviewTimes(null, FlightWorkDrafts(), null, station).latest)
    }

    @Test fun comparesStationTimesAcrossMidnightAndEquivalentOffsets() {
        val original = "2026-12-17T20:55:00Z"
        val same = reviewActualTime("ATA", original, "2026-12-17T23:55:00+03:00", station)
        assertFalse(same.changed)
        assertEquals("23:55", same.online)
        val next = reviewActualTime("ATA", original, "2026-12-17T21:05:00Z", station)
        assertTrue(next.online!!.startsWith("17 ") && next.online.endsWith("23:55"))
        assertTrue(next.yours!!.startsWith("18 ") && next.yours.endsWith("00:05"))
    }

    @Test fun showsDifferencesHiddenByTheClock() {
        val seconds = reviewActualTime("ATD", "2026-12-17T10:00:31Z", "2026-12-17T10:00:00Z", station)
        assertTrue(seconds.changed)
        assertEquals("13:00:31", seconds.online)
        val repeat = reviewActualTime("ATD", "2026-11-01T01:00-04:00", "2026-11-01T01:00-05:00", ZoneId.of("America/New_York"))
        assertTrue(repeat.changed)
    }

    @Test fun comparesSignatureContentsAndIncludesNewInk() {
        val original = byteArrayOf(1, 2)
        assertFalse(ReviewDifference("Signature", "Signed", "Signed", original, original.copyOf()).changed)
        assertTrue(ReviewDifference("Signature", "Signed", "Signed", original, byteArrayOf(1, 3)).changed)
        assertTrue(ReviewDifference("Signature", "Signed", "Signed", yourInk = "stroke").changed)
        assertFalse(ReviewDifference("Remarks", null, "").changed)
    }
}
