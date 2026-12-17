package com.nags.operations.ui.sync

import com.nags.operations.data.AdHocFlightInput
import com.nags.operations.data.DuplicateFlight
import com.nags.operations.data.FlightResourceBatchChange
import com.nags.operations.data.FlightResourceCollections
import com.nags.operations.data.PendingFlightResources
import com.nags.operations.data.db.entities.AdHocFlightPendingEntity
import com.nags.operations.data.db.entities.FlightReturnToRampPendingEntity
import com.nags.operations.data.db.entities.FlightTaskPendingEntity
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test

class SavedWorkTest {
    @Test
    fun repeatedTaskRowsKeepTheirOwnReviewDestinationAndAttemptRestrictions() {
        val task = FlightTaskPendingEntity(
            ownerSubject = "employee", flightId = "flight", taskRecordId = "first", flightNumber = "AZ120",
            changeId = "change", operation = "save", inputJson = null, rowVersion = "1",
            reviewedTaskJson = null, savedAtUtc = "2026-12-01T00:00:00Z", attemptOperation = "save",
        )
        val pending = task.savedWork()
        val review = task.copy(taskRecordId = "second", status = "conflict").savedWork()
        assertNotEquals(pending.key, review.key)
        assertFalse(pending.needsReview)
        assertFalse(pending.canDiscard)
        assertFalse(pending.canRetry(online = false))
        assertTrue(pending.canRetry(online = true))
        assertTrue(review.canDiscard)
        assertTrue(review.canReview)
        assertEquals("task:second", review.navigationKey)
    }

    @Test
    fun resourcesWaitingForCreationStayPendingAndCannotBeRetriedEarly() {
        val change = FlightResourceBatchChange("1", FlightResourceCollections(), FlightResourceCollections())
        val resources = PendingFlightResources("flight", "employee", "change", change, "waiting-creation",
            error = null, canDiscard = false)
        val waiting = resources.savedWork()
        assertFalse(waiting.needsReview)
        assertFalse(waiting.canRetry(online = true))
        assertFalse(waiting.canDiscard)
        assertTrue(resources.copy(status = "pending").savedWork().canRetry(online = true))
    }

    @Test
    fun returnToRampCannotBeEditedOrDiscardedWhileItsAttemptIsUnresolved() {
        val occurrence = FlightReturnToRampPendingEntity(
            ownerSubject = "employee", flightId = "flight", occurrenceId = "second", flightNumber = "AZ120",
            changeId = "change", inputJson = "{}", previewJson = "{}", rowVersion = "1",
            reviewedOccurrenceJson = null, savedAtUtc = "2026-12-01T00:00:00Z", attemptInputJson = "{}",
        )
        val unresolved = occurrence.copy(status = "conflict").savedWork()
        assertTrue(unresolved.needsReview)
        assertFalse(unresolved.canReview)
        assertFalse(unresolved.canDiscard)
        assertFalse(unresolved.canRetry(online = true))
        assertTrue(occurrence.savedWork().canRetry(online = true))
        val review = occurrence.copy(attemptInputJson = null, status = "conflict").savedWork()
        assertTrue(review.canReview)
        assertTrue(review.canDiscard)
        assertEquals("returns-to-ramp:second", review.navigationKey)
    }

    @Test
    fun nearbyArrivalConfirmationOnlyAppearsForTheExactRejectedInput() {
        val input = AdHocFlightInput("customer", flightNumber = "AZ120")
        val warning = DuplicateFlight("Nearby arrival", arrivalWarningConfirmation = "confirmation")
        val request = AdHocFlightPendingEntity(
            ownerSubject = "employee", flightId = "flight", stationId = "station",
            inputJson = Json.encodeToString(input), localDetailJson = "{}", operationsBaseVersion = "1",
            savedAtUtc = "2026-12-01T00:00:00Z", status = "conflict", error = Json.encodeToString(warning),
            attemptInputJson = Json.encodeToString(input), attemptRejected = true,
        )
        val matching = request.savedWork()
        assertEquals("AZ120", matching.number)
        assertEquals(warning, matching.duplicate)
        assertNull(request.copy(attemptRejected = false).savedWork().duplicate)
        val changed = request.copy(inputJson = Json.encodeToString(input.copy(flightNumber = "AZ121"))).savedWork()
        assertNull(changed.duplicate)
        assertEquals(warning.message, changed.error)
    }
}
