package com.nags.operations.ui.flights

import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightReturnToRampRecord
import com.nags.operations.data.SaveFlightDepartureRequest
import java.time.Instant
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.assertNull
import org.junit.Test

class FlightRtrDraftTest {
    private val zone = ZoneId.of("Asia/Riyadh")

    @Test fun updatingAndRemovingReturnWorkPreservesSiblingDraftsAndTheSignedDeparture() {
        val first = FlightServiceDraft(id = "first")
        val service = FlightServiceDraft(id = "selected", period = FlightWorkPeriod(start = "2026-11-15T16:10"))
        val task = FlightTaskDraft(id = "selected", remarks = "Task")
        val otherTask = FlightTaskDraft(id = "local", remarks = "New task")
        val parent = FlightRtrDraft(sequence = 2, departure = FlightWorkPeriod(start = "2026-11-15T17:00"),
            signature = "signature", work = FlightWorkDrafts(listOf(first, service), listOf(task, otherTask)))
        val done = service.copy(period = service.period.copy(end = "2026-11-15T16:50"))
        val edited = parent.applyWorkEdit(true, service.id, FlightWorkDrafts(services = listOf(done)))
        assertEquals(parent.copy(work = parent.work.copy(services = listOf(first, done))), edited)
        val changedTask = task.copy(remarks = "Updated")
        val updated = edited.applyWorkEdit(false, task.id, FlightWorkDrafts(tasks = listOf(changedTask)))
        assertEquals(edited.copy(work = edited.work.copy(tasks = listOf(changedTask, otherTask))), updated)
        val removed = updated.applyWorkEdit(false, task.id, null)
        assertEquals(edited.copy(work = edited.work.copy(tasks = listOf(otherTask))), removed)
    }

    @Test fun returnArrivalDefaultsToTheNextValidMinuteWithoutAdvancingPastTheCurrentTimeWhenAlreadyValid() {
        val flight = FlightDetail("flight", customerId = "customer", customerName = "Airline", stationId = "station",
            stationIata = "JED", stationName = "Jeddah", isPerLanding = false, createdAtUtc = "2026-11-15T10:00:00Z",
            rowVersion = "version", stationTimeZoneId = zone.id)
        val now = Instant.parse("2026-11-15T13:04:12Z")
        val queued = SaveFlightDepartureRequest("2026-11-15T13:04:00Z")
        assertEquals("2026-11-15T16:05", flight.nextReturnArrival(emptyList(), queued, zone, now).start)
        val last = FlightReturnToRampRecord("rtr", 1, "2026-11-15T13:05:00Z", "staff", "Employee",
            departedAtUtc = "2026-11-15T13:30:44Z", createdByUserId = "user", createdAtUtc = "2026-11-15T13:05:00Z")
        assertEquals("2026-11-15T16:31", flight.nextReturnArrival(listOf(last), queued, zone, now).start)
        val later = Instant.parse("2026-11-15T14:00:25Z")
        assertEquals("2026-11-15T17:00", flight.nextReturnArrival(listOf(last), queued, zone, later).start)
    }

    @Test fun returnDepartureIsAvailableAfterWorkStartsAndClosesItsOpenPeriods() {
        val period = FlightWorkPeriod("2026-11-15T16:05")
        val staff = FlightEmployeeDraft(period = period)
        val service = FlightServiceDraft(period = period, employees = listOf(staff))
        val tool = FlightResourceDraft(calculationType = 1, period = period)
        val task = FlightTaskDraft(period = period, employees = listOf(staff), tools = listOf(tool))
        assertFalse(FlightWorkDrafts().readyForReturnDeparture())
        assertFalse(FlightWorkDrafts(services = listOf(FlightServiceDraft())).readyForReturnDeparture())
        assertTrue(FlightWorkDrafts(services = listOf(service)).readyForReturnDeparture())
        assertTrue(FlightWorkDrafts(tasks = listOf(task)).readyForReturnDeparture())
        val work = FlightWorkDrafts(listOf(service), listOf(task))
        val adjusted = work.fitActual(false, "2026-11-15T13:20:00Z", zone)
        val end = "2026-11-15T16:20"
        assertEquals(end, adjusted.work.services.single().period.end)
        assertEquals(end, adjusted.work.services.single().employees.single().period.end)
        assertEquals(end, adjusted.work.tasks.single().period.end)
        assertEquals(end, adjusted.work.tasks.single().tools.single().period.end)
        assertEquals(end, adjusted.work.tasks.single().employees.single().period.end)
        assertEquals(work, adjusted.work.undoActualEdits(adjusted.edits))
    }

    @Test fun restoringOccurrenceKeepsItsOwnActualsAndOriginalUtcPrecision() {
        val saved = FlightReturnToRampRecord("rtr", 3, "2026-11-15T13:04:12.1234567Z", "staff", "Employee",
            arrivalRemarks = "Back at stand", departedAtUtc = "2026-11-15T14:35:22Z", departureRemarks = "Ready",
            createdByUserId = "user", createdAtUtc = "2026-11-15T13:05:00Z")
        val draft = saved.rtrDraft(FlightOperationsCatalogs(), zone)
        assertEquals("2026-11-15T16:04:12.123456700", draft.arrival.start)
        assertEquals(java.time.OffsetDateTime.parse(saved.arrivedAtUtc).toInstant(), java.time.OffsetDateTime.parse(draft.input(zone).arrival.arrivedAtUtc).toInstant())
        assertEquals(saved.departedAtUtc, draft.input(zone).departure?.departedAtUtc)
        assertEquals(3, draft.sequence)
        assertEquals("Ready", draft.input(zone).departure?.remarks)
    }

    @Test fun loadingMediaPreviewDoesNotInventAnEditButRemovingItDoes() {
        val photo = FlightAttachmentDraft("photo", "", "photo.png", "image/png", uploadedAtUtc = "2026-11-15T12:00:00Z")
        val draft = FlightRtrDraft(sequence = 1, arrival = FlightWorkPeriod(start = "2026-11-15T16:00"),
            work = FlightWorkDrafts(services = listOf(FlightServiceDraft(id = "service", attachments = listOf(photo)))))
        val hydrated = draft.copy(work = draft.work.copy(services = draft.work.services.map {
            it.copy(attachments = listOf(photo.copy(uri = "content://private/preview")))
        }))
        assertEquals(draft.fingerprint(), hydrated.fingerprint())
        assertNotEquals(draft.fingerprint(), hydrated.copy(work = FlightWorkDrafts()).fingerprint())
    }

    @Test fun reviewRestoresExplicitSignatureRemovalWithoutReintroducingPublishedInk() {
        val saved = FlightReturnToRampRecord("rtr", 1, "2026-11-15T13:00:00Z", "staff", "Employee",
            departedAtUtc = "2026-11-15T14:00:00Z", hasSignature = true, signatureSignedAtUtc = "2026-11-15T14:00:00Z",
            createdByUserId = "user", createdAtUtc = "2026-11-15T13:00:00Z")
        val input = saved.input().let { it.copy(departure = it.departure?.copy(removeSignature = true)) }
        val restored = saved.rtrDraft(FlightOperationsCatalogs(), zone, input)
        assertTrue(restored.removeSignature)
        assertTrue(restored.input(zone).departure!!.removeSignature)
        assertNull(restored.input(zone).departure!!.signatureContent)
    }
}
