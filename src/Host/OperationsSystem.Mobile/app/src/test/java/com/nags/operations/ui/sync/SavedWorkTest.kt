package com.nags.operations.ui.sync

import com.nags.operations.data.AdHocFlightInput
import com.nags.operations.data.DuplicateFlight
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightOperationsBatchInput
import com.nags.operations.data.FlightResourceBatchChange
import com.nags.operations.data.FlightResourceCollections
import com.nags.operations.data.PendingFlightResources
import com.nags.operations.data.SaveFlightArrivalRequest
import com.nags.operations.data.SaveFlightTaskResourceRequest
import com.nags.operations.data.db.entities.AdHocFlightPendingEntity
import com.nags.operations.data.db.entities.FlightArrivalPendingEntity
import com.nags.operations.data.db.entities.FlightDeparturePendingEntity
import com.nags.operations.data.db.entities.FlightOperationsBatchEntity
import com.nags.operations.data.db.entities.FlightReturnToRampPendingEntity
import com.nags.operations.data.db.entities.FlightServicePendingEntity
import com.nags.operations.data.db.entities.FlightTaskPendingEntity
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test

class SavedWorkTest {
    private val staff = "00000000-0000-0000-0000-000000000001"
    private val start = "2026-12-01T10:00:00Z"
    private val cachedFlight = FlightDetail(
        id = "flight", customerCode = "AZ", arrivalFlightNumber = "120", customerId = "customer", customerName = "Customer",
        stationId = "station", stationIata = "JED", stationName = "Jeddah", stationTimeZoneId = "Asia/Riyadh",
        scheduledArrivalUtc = start, scheduledDepartureUtc = "2026-12-01T11:00:00Z", isPerLanding = false,
        createdAtUtc = start, rowVersion = "AAAAAAAAAAE=", currentStaffMemberId = staff, fromCache = true,
        canSaveArrival = true, canSaveDeparture = true, canSaveServices = true, canSaveTasks = true,
    )
    private val arrival = FlightArrivalPendingEntity("employee", "flight", "AZ120", "arrival-change",
        Json.encodeToString(SaveFlightArrivalRequest(start, "00000000-0000-0000-0000-000000000002", "HZ-ABC")),
        cachedFlight.rowVersion, start)
    private val service = FlightServicePendingEntity("employee", "flight", "service", "AZ120", "service-change",
        "save", "{}", cachedFlight.rowVersion, null, start, status = "failed")
    private val task = FlightTaskPendingEntity("employee", "flight", "task", "AZ120", "task-change",
        "save", "{}", cachedFlight.rowVersion, null, start, status = "failed")
    private val departure = FlightDeparturePendingEntity("employee", "flight", "AZ120", staff, "departure-change",
        "{}", cachedFlight.rowVersion, "[]", start, status = "failed")
    private val work = listOf(service.savedWork(), task.savedWork(), departure.savedWork())

    private fun heldSave(savedArrival: FlightArrivalPendingEntity? = null): FlightOperationsBatchEntity {
        val input = FlightOperationsBatchInput(savedArrival, departure, listOf(service), listOf(task))
        return FlightOperationsBatchEntity("employee", "flight", "batch", Json.encodeToString(input),
            cachedFlight.rowVersion, status = "conflict")
    }

    @Test
    fun heldWorkWithoutAnArrivalPromptsForArrivalEvenOffline() {
        val batch = heldSave().savedBatch()
        for (row in work) {
            assertEquals(row.navigationKey, SavedWorkNotice.ArrivalMissing,
                row.withBatch(batch).notice(cachedFlight, online = false))
        }
    }

    @Test
    fun failedOrConflictingArrivalInTheSameSaveDirectsWorkToReviewTheExistingInput() {
        for (status in listOf("failed", "conflict")) {
            val batch = heldSave(arrival.copy(status = status)).savedBatch()
            for (row in work) {
                assertEquals(row.navigationKey, SavedWorkNotice.ArrivalReview,
                    row.withBatch(batch).notice(cachedFlight, online = true))
            }
        }
    }

    @Test
    fun arrivalPromptsRequireAnEditableFlightAndAnUnresolvedArrival() {
        val arrivalPrompts = setOf(SavedWorkNotice.ArrivalMissing, SavedWorkNotice.ArrivalReview)
        val missing = heldSave().savedBatch()
        val ready = heldSave(arrival).savedBatch()
        val frozen = heldSave(arrival.copy(status = "failed")).let { it.copy(attemptInputJson = it.inputJson).savedBatch() }
        for (row in work) {
            val held = row.withBatch(missing)
            assertFalse(held.notice(null, online = false) in arrivalPrompts)
            assertFalse(held.notice(cachedFlight.copy(id = "another-flight"), online = true) in arrivalPrompts)
            assertFalse(held.notice(cachedFlight.copy(isFlight = false), online = false) in arrivalPrompts)
            assertFalse(held.notice(cachedFlight.copy(canSaveArrival = false), online = true) in arrivalPrompts)
            assertFalse(held.notice(cachedFlight.copy(approvalStatus = "Approved"), online = true) in arrivalPrompts)
            assertFalse(row.copy(revision = "new").withBatch(missing).notice(cachedFlight, online = true) in arrivalPrompts)
            assertFalse(row.withBatch(ready).notice(cachedFlight, online = true) in arrivalPrompts)
            assertEquals(SavedWorkNotice.Unconfirmed, row.withBatch(frozen).notice(cachedFlight, online = true))
        }
    }

    @Test
    fun combinedSaveWaitsForRemainingTaskAndExcludesUnrelatedRevisions() {
        val first = FlightTaskPendingEntity(
            ownerSubject = "employee", flightId = "flight", taskRecordId = "one", flightNumber = "AZ120",
            changeId = "change", operation = "save", inputJson = null, rowVersion = "1",
            reviewedTaskJson = null, savedAtUtc = "2026-12-01T00:00:00Z",
        )
        val second = first.copy(taskRecordId = "two", changeId = "other", status = "conflict")
        val input = Json.encodeToString(FlightOperationsBatchInput(tasks = listOf(first, second)))
        val entity = FlightOperationsBatchEntity("employee", "flight", "batch", input, "1", status = "conflict")
        val batch = entity.savedBatch()
        val ready = first.savedWork().withBatch(batch)
        val review = second.savedWork().withBatch(batch)
        assertEquals(SavedWorkNotice.Held, ready.notice(null, online = true))
        assertEquals(SavedWorkNotice.Tasks, review.notice(null, online = true))
        assertTrue(review.canReview)
        assertTrue(review.canDiscard)
        assertFalse(ready.canRetry(online = true))
        assertFalse(review.showRetry)
        assertEquals(mapOf("task:one" to "change", "task:two" to "other"), review.batch?.revisions)
        assertNull(second.copy(changeId = "new").savedWork().withBatch(batch).batch)
        val frozen = entity.copy(attemptInputJson = input)
        val unconfirmed = second.savedWork().withBatch(frozen.savedBatch())
        assertFalse(unconfirmed.canDiscard)
        assertTrue(unconfirmed.canRetry(online = true))
        assertEquals(SavedWorkNotice.Unconfirmed, unconfirmed.notice(null, online = true))
        assertFalse(second.savedWork().withBatch(frozen.copy(attemptRejected = true).savedBatch()).showRetry)
    }

    @Test
    fun omittingAnUntouchedResourceCollectionDoesNotShowRemoval() {
        val original = FlightResourceCollections(tools = listOf(SaveFlightTaskResourceRequest("row", "tool")))
        val change = FlightResourceBatchChange("1", FlightResourceCollections(), original)
        val queued = PendingFlightResources("flight", "employee", "change", change, "conflict",
            error = null, canDiscard = true)
        assertEquals(SavedWorkNotice.Resources, queued.savedWork().notice(null, online = false))
        val removed = queued.copy(change = change.copy(desired = FlightResourceCollections(tools = emptyList())))
        assertEquals(SavedWorkNotice.Removal, removed.savedWork().notice(null, online = false))
    }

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
        assertEquals(SavedWorkNotice.Order, waiting.notice(null, online = true))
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
        assertEquals(SavedWorkNotice.ReturnLocked, unresolved.notice(null, online = true))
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
    fun oldNonFlightDraftCanBeReviewedButCannotBeRetriedAsAnEmptyRequest() {
        val legacy = """{"customerId":"customer","flightNumber":null,"isFlight":false}"""
        val row = AdHocFlightPendingEntity(
            ownerSubject = "employee", flightId = "flight", stationId = "station",
            inputJson = legacy, localDetailJson = "{}", operationsBaseVersion = "1", savedAtUtc = "2026-12-01T00:00:00Z",
            attemptInputJson = legacy,
        ).savedWork()
        assertTrue(row.canReview)
        assertFalse(row.canDiscard)
        assertFalse(row.canRetry(online = true))
        assertFalse(row.showRetry)
        assertEquals(SavedWorkNotice.FlightNumbers, row.notice(null, online = true))
    }

    @Test
    fun missingScheduledAircraftPromptsForCorrectionBeforeRetryingAnUnsentFlight() {
        val payload = Json.encodeToString(AdHocFlightInput("customer", customerCode = "AZ", arrivalFlightNumber = "0123"))
        val draft = AdHocFlightPendingEntity(
            ownerSubject = "employee", flightId = "flight", stationId = "station",
            inputJson = payload, localDetailJson = "{}", operationsBaseVersion = "1", savedAtUtc = start,
        )
        val warning = DuplicateFlight("Nearby arrival", arrivalWarningConfirmation = "confirmation")
        val rejected = draft.copy(status = "conflict", error = Json.encodeToString(warning),
            attemptInputJson = payload, attemptRejected = true)
        for (row in listOf(draft.savedWork(), rejected.savedWork())) {
            assertEquals("AZ 0123", row.number)
            assertTrue(row.needsReview)
            assertTrue(row.canReview)
            assertTrue(row.canDiscard)
            assertFalse(row.showRetry)
            assertNull(row.duplicate)
            assertNull(row.error)
            assertEquals(SavedWorkNotice.ScheduledAircraft, row.notice(null, online = false))
        }

        val legacy = draft.copy(inputJson = """{"customerId":"customer","flightNumber":"AZ0123"}""").savedWork()
        assertEquals(SavedWorkNotice.FlightNumbersAndAircraft, legacy.notice(null, online = true))
        assertFalse(legacy.canRetry(online = true))

        val uncertain = draft.copy(attemptInputJson = payload).savedWork()
        assertEquals(SavedWorkNotice.Unconfirmed, uncertain.notice(null, online = true))
        assertTrue(uncertain.canRetry(online = true))
        assertFalse(uncertain.canDiscard)
        assertFalse(draft.copy(materializedDetailJson = "{}").savedWork().needsReview)
        assertFalse(draft.copy(inputJson = """{"customerId":"customer","isFlight":false}""").savedWork().needsReview)
    }

    @Test
    fun conflictingCreationShowsManualReviewInsteadOfRetry() {
        val payload = Json.encodeToString(AdHocFlightInput("customer", arrivalFlightNumber = "0123"))
        val row = AdHocFlightPendingEntity(
            ownerSubject = "employee", flightId = "flight", stationId = "station",
            inputJson = payload, localDetailJson = "{}", operationsBaseVersion = "1", savedAtUtc = "2026-12-01T00:00:00Z",
            attemptInputJson = payload, status = "failed", error = "Operations.AdHoc.IdConflict",
        ).savedWork()
        assertTrue(row.canReview)
        assertFalse(row.canDiscard)
        assertFalse(row.showRetry)
        assertEquals(SavedWorkNotice.CreationConflict, row.notice(null, online = true))
    }

    @Test
    fun nearbyArrivalConfirmationOnlyAppearsForTheExactRejectedInput() {
        val input = AdHocFlightInput("customer", customerCode = "AZ", arrivalFlightNumber = "120",
            aircraftTypeId = "88888888-8888-8888-8888-888888888888")
        val warning = DuplicateFlight("Nearby arrival", arrivalWarningConfirmation = "confirmation")
        val request = AdHocFlightPendingEntity(
            ownerSubject = "employee", flightId = "flight", stationId = "station",
            inputJson = Json.encodeToString(input), localDetailJson = "{}", operationsBaseVersion = "1",
            savedAtUtc = "2026-12-01T00:00:00Z", status = "conflict", error = Json.encodeToString(warning),
            attemptInputJson = Json.encodeToString(input), attemptRejected = true,
        )
        val matching = request.savedWork()
        assertEquals(SavedWorkNotice.Nearby, matching.notice(null, online = true))
        assertEquals("AZ 120", matching.number)
        assertEquals(warning, matching.duplicate)
        assertNull(request.copy(attemptRejected = false).savedWork().duplicate)
        val changed = request.copy(inputJson = Json.encodeToString(input.copy(arrivalFlightNumber = "121"))).savedWork()
        assertNull(changed.duplicate)
        assertEquals(warning.message, changed.error)
    }
}
