package com.nags.operations.data.repo

import com.nags.operations.data.*
import com.nags.operations.data.db.dao.AdHocFlightDao
import com.nags.operations.data.db.entities.*
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.launch
import kotlinx.coroutines.yield
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.encodeToString
import org.junit.Assert.*
import org.junit.Test

class AdHocFlightsRepositoryTest {
    private val existingId = "99999999-9999-9999-9999-999999999999"
    private val duplicateProblem = """{"code":"Operations.Flight.DuplicateArrival","detail":"This flight already exists.",
        "existingFlightId":"$existingId","existingFlightNumber":"SV123","existingFlightCategory":"Search"}"""

    private val nearbyProblem = """{"code":"Operations.Flight.NearbyArrival","detail":"Nearby flight.",
        "existingFlightId":"$existingId","existingFlightNumber":"SV123","existingFlightCategory":"AdHoc",
        "arrivalWarningConfirmation":"first"}"""

    @Test fun nearbyArrivalRequiresExplicitConfirmationAndKeepsTheSameRequestAcrossRestarts() = runBlocking {
        for (isEdit in listOf(false, true)) {
            val f = Fixture()
            val repo = f.repository()
            repo.refreshContext()
            val input = f.input.copy(scheduledArrivalUtc = "2026-11-13T10:30:00Z")
            val flight = if (isEdit) f.ack(f.id, f.input, f.v1) else repo.newFlight(f.id, input)
            val checks = mutableListOf<String?>()
            f.checkHandler = { _, proposed ->
                checks += proposed.arrivalWarningConfirmation
                if (proposed.arrivalWarningConfirmation != "first") throw ApiException(409, nearbyProblem)
            }
            val rejected = runCatching { repo.save(flight, input) { fail("Staged before confirmation") } }
            val warning = (rejected.exceptionOrNull() as DuplicateFlightException).duplicate
            assertEquals(DuplicateFlight("Nearby flight.", existingId, "SV123", "AdHoc", "first"), warning)
            assertNull(repo.row(f.id))
            assertEquals(0, f.scheduled)

            val confirmed = input.copy(arrivalWarningConfirmation = warning.arrivalWarningConfirmation)
            repo.save(flight, confirmed) { f.work[f.id] = flight.rowVersion }
            assertEquals(listOf(null, "first"), checks)
            val restarted = f.repository()
            assertFalse(restarted.syncPending())
            if (isEdit) assertEquals(Triple(f.id, confirmed, f.v1), f.updates.single())
            else assertEquals(f.id to confirmed, f.creates.single())
            assertEquals("acknowledged", restarted.row(f.id)!!.status)
            assertEquals(flight.rowVersion, f.releases.single().second)
            assertTrue(f.heldReviews.isEmpty())
        }
    }

    @Test fun exactConflictsCannotBeConfirmedAndNearbyConfirmationDoesNotRequireALink() {
        val exact = ApiException(409, nearbyProblem.replace("NearbyArrival", "DuplicateArrival")).duplicateFlight("draft")!!
        assertNull(exact.arrivalWarningConfirmation)
        val hidden = ApiException(409, """{"code":"Operations.Flight.NearbyArrival","arrivalWarningConfirmation":"ok"}""")
            .duplicateFlight("draft")!!
        assertNull(hidden.existingFlightId)
        assertEquals("ok", hidden.arrivalWarningConfirmation)
        assertNull(ApiException(409, """{"code":"Operations.Flight.NearbyArrival"}""")
            .duplicateFlight("draft")!!.arrivalWarningConfirmation)
    }

    @Test fun queuedNearbyWarningWaitsForTheCurrentDecisionAndReplaysOnlyTheConfirmedAttempt() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        f.online = false
        val draft = repo.newFlight(f.id, f.input)
        repo.save(draft, f.input) { f.work[f.id] = draft.rowVersion }
        f.online = true
        f.createHandler = { _, _ -> throw ApiException(409, nearbyProblem) }
        assertFalse(repo.syncPending())
        val restarted = f.repository()
        val warning = restarted.pending.first().single().duplicateFlight!!
        assertEquals("first", warning.arrivalWarningConfirmation)
        assertFalse(restarted.syncPending())
        assertEquals(1, f.creates.size)
        assertTrue(runCatching { restarted.retry(f.id, "stale") }.isFailure)
        assertEquals("conflict", restarted.row(f.id)!!.status)

        restarted.retry(f.id, warning.arrivalWarningConfirmation)
        f.createHandler = { _, _ -> throw ApiException(409, nearbyProblem.replace("first", "second")) }
        assertFalse(restarted.syncPending())
        assertTrue(runCatching { restarted.retry(f.id, warning.arrivalWarningConfirmation) }.isFailure)
        assertTrue(f.releases.isEmpty())
        val updated = restarted.pending.first().single().duplicateFlight!!
        assertEquals("second", updated.arrivalWarningConfirmation)
        restarted.retry(f.id, updated.arrivalWarningConfirmation)
        f.createHandler = { _, _ -> throw IOException("Lost response") }
        assertTrue(restarted.syncPending())
        f.createHandler = { id, input -> f.ack(id, input, f.v1) }
        assertFalse(f.repository().syncPending())
        assertEquals(listOf(null, "first", "second", "second"), f.creates.map { it.second.arrivalWarningConfirmation })
        assertEquals(listOf(Triple(f.id, draft.rowVersion, f.v1)), f.releases)
        assertTrue(f.heldReviews.isEmpty())
    }

    @Test fun duplicateCheckStopsOnlineCreationAndPlanningEditsBeforeStagingAnyChanges() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        val draft = f.input.copy(customerCode = "ab", scheduledArrivalUtc = "2026-11-13T10:30:00Z")
        val checks = mutableListOf<Pair<String, AdHocFlightInput>>()
        f.checkHandler = { id, input -> checks += id to input; throw ApiException(409, duplicateProblem) }
        val recorded = f.ack(existingId, f.input, f.v1)
        val editId = "77777777-7777-7777-7777-777777777777"
        for (flight in listOf(repo.newFlight(f.id, draft), recorded.copy(id = editId))) {
            val result = runCatching { repo.save(flight, draft) { fail("Staged work for a duplicate") } }
            val duplicate = (result.exceptionOrNull() as DuplicateFlightException).duplicate
            assertEquals(DuplicateFlight("This flight already exists.", existingId, "SV123", "Search"), duplicate)
            assertNull(repo.row(flight.id))
        }
        var saved = false
        repo.save(recorded, f.input) { saved = true }
        assertTrue(saved)
        repo.save(recorded, f.input.copy(customerCode = "AB")) {}
        val other = AdHocFlightInput(f.input.customerId, isFlight = false)
        repo.save(repo.newFlight(f.id, other), other) {}
        assertEquals(listOf(f.id to draft.normalized(), editId to draft.normalized()), checks)
        assertEquals(2, f.scheduled)
    }

    @Test fun offlineDuplicateRetainsInputAndDependentWorkAndLinksTheExistingFlightAfterRestart() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        f.online = false
        f.checkHandler = { _, _ -> fail("Offline preflight") }
        val local = repo.newFlight(f.id, f.input)
        repo.save(local, f.input) { f.work[f.id] = local.rowVersion }
        val original = repo.row(f.id)!!.inputJson
        f.online = true
        f.createHandler = { _, _ -> throw ApiException(409, duplicateProblem) }
        assertFalse(repo.syncPending())
        val restarted = f.repository()
        val row = restarted.pending.first().single()
        assertEquals("conflict", row.status)
        assertTrue(row.attemptRejected)
        assertEquals(original, row.inputJson)
        assertEquals(original, row.attemptInputJson)
        assertEquals(DuplicateFlight("This flight already exists.", existingId, "SV123", "Search"), row.duplicateFlight)
        assertEquals(local.rowVersion, f.work[f.id])
        assertTrue(f.releases.isEmpty())
        assertFalse(restarted.syncPending())
        assertEquals(1, f.creates.size)

        restarted.retry(f.id)
        assertNull(restarted.row(f.id)!!.duplicateFlight)
        f.createHandler = { id, input -> f.ack(id, input, f.v1) }
        assertFalse(restarted.syncPending())
        assertEquals(listOf(Triple(f.id, local.rowVersion, f.v1)), f.releases)
    }

    @Test fun rejectedFrozenAttemptDoesNotTurnANewerCorrectionIntoADuplicate() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        val flight = repo.newFlight(f.id, f.input)
        repo.save(flight, f.input) {}
        f.createHandler = { _, _ -> throw IOException("Lost response") }
        assertTrue(repo.syncPending())
        val corrected = f.input.copy(scheduledArrivalUtc = "2026-11-13T10:15:00Z")
        repo.save(flight, corrected) {}
        f.createHandler = { id, input ->
            if (input == f.input) throw ApiException(409, duplicateProblem)
            f.ack(id, input, f.v1)
        }
        assertTrue(repo.syncPending())
        assertNull(repo.row(f.id)!!.duplicateFlight)
        assertFalse(repo.syncPending())
        assertEquals(listOf(f.input, f.input, corrected), f.creates.map { it.second })
        assertEquals("acknowledged", repo.row(f.id)!!.status)
    }

    @Test fun duplicateOnEditKeepsReviewedVersionAndDoesNotLinkAnInaccessibleFlight() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        val recorded = f.ack(f.id, f.input, f.v1)
        val edit = f.input.copy(scheduledArrivalUtc = "2026-11-13T10:30:00Z")
        f.updateHandler = { _, _, _ -> throw ApiException(409,
            """{"code":"Operations.Flight.DuplicateArrival","detail":"Already scheduled."}""") }
        repo.save(recorded, edit) {}
        assertFalse(repo.syncPending())
        val row = repo.pending.first().single()
        assertEquals(DuplicateFlight("Already scheduled."), row.duplicateFlight)
        assertEquals(f.v1, row.attemptRowVersion)
        assertEquals(edit.scheduledArrivalUtc, repo.recoveryFlight(f.id)!!.scheduledArrivalUtc)
        assertEquals(listOf(Triple(f.id, edit, f.v1)), f.updates)
        assertTrue(f.planningAcks.isEmpty())
    }

    @Test fun unavailableDuplicateCheckKeepsLocalSavesAndUnrelatedConflictsUseExistingErrors() = runBlocking {
        for (failure in listOf(IOException("Connection lost"), ApiException(404, "No check endpoint"))) {
            val f = Fixture()
            val repo = f.repository()
            repo.refreshContext()
            f.checkHandler = { _, _ -> throw failure }
            repo.save(repo.newFlight(f.id, f.input), f.input) {}
            assertEquals("pending", repo.row(f.id)!!.status)
            f.createHandler = { _, _ -> throw ApiException(409, """{"code":"Other","detail":"Different conflict."}""") }
            assertFalse(repo.syncPending())
            assertNull(repo.row(f.id)!!.duplicateFlight)
            assertEquals("Different conflict.", repo.row(f.id)!!.error)
        }
    }

    @Test fun openingScratchFlightUsesCachedContextDuringAnOnlineRefresh() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        val response = CompletableDeferred<AdHocFlightContext>()
        f.contextHandler = { response.await() }
        val refreshing = launch(start = CoroutineStart.UNDISPATCHED) { repo.refreshContext() }

        val editor = async(start = CoroutineStart.UNDISPATCHED) { repo.newFlight(f.id, f.input) }
        assertTrue(editor.isCompleted)
        assertEquals(f.station, editor.await().stationId)
        assertNull(repo.row(f.id))

        response.complete(f.context)
        refreshing.join()
    }

    @Test fun offlineCreationAndDependentWorkSurviveRepositoryRecreationAndWaitForCreationAcknowledgment() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        f.online = false
        val flight = repo.newFlight(f.id, f.input)
        repo.save(flight, f.input) { f.work[f.id] = flight.rowVersion }
        assertEquals(1, f.scheduled)
        assertTrue(f.creates.isEmpty())
        assertTrue(f.releases.isEmpty())
        val restarted = f.repository()
        assertEquals(f.input.flightNumber, restarted.localFlight(f.id)!!.flightNumber)
        assertFalse(restarted.localFlight(f.id)!!.canEditFlightDetails)
        assertTrue(restarted.localFlight(f.id)!!.assignedEmployees.isEmpty())
        f.online = true
        assertFalse(restarted.syncPending())
        assertEquals(listOf(f.id to f.input), f.creates)
        assertEquals(listOf(Triple(f.id, LOCAL_ADHOC_VERSION, f.v1)), f.releases)
        assertEquals(f.v1, f.work[f.id])
        assertEquals("acknowledged", restarted.row(f.id)!!.status)
    }

    @Test fun oldOfflineCreationRequiresManualCorrectionAndKeepsDependentWork() = runBlocking {
        for (unconfirmed in listOf(false, true)) {
            val f = Fixture()
            val repo = f.repository()
            repo.refreshContext()
            val flight = repo.newFlight(f.id, f.input)
            repo.save(flight, f.input) { f.work[f.id] = flight.rowVersion }
            val legacy = """{"customerId":"${f.input.customerId}","flightNumber":"SV123/124",
                "scheduledArrivalUtc":"${f.input.scheduledArrivalUtc}","scheduledDepartureUtc":"${f.input.scheduledDepartureUtc}"}"""
            f.dao.put(repo.row(f.id)!!.copy(inputJson = legacy, attemptOperation = "create".takeIf { unconfirmed },
                attemptInputJson = legacy.takeIf { unconfirmed }))

            val restarted = f.repository()
            assertEquals("failed", restarted.pending.first().single().status)
            assertFalse(restarted.syncPending())
            assertEquals(legacy, restarted.row(f.id)!!.inputJson)
            assertTrue(f.creates.isEmpty())
            assertTrue(f.releases.isEmpty())
            assertTrue(runCatching { restarted.retry(f.id) }.isFailure)
            val saved = restarted.recoveryFlight(f.id)!!
            assertNull(saved.flightNumber)
            assertEquals(f.input.scheduledArrivalUtc, saved.scheduledArrivalUtc)
            assertTrue(runCatching { restarted.save(saved, f.input) {} }.isFailure)
            assertTrue(runCatching { restarted.save(saved, saved.adHocPlanningInput(), reviewedNumbers = true) {} }.isFailure)
            assertTrue(runCatching {
                restarted.save(saved, f.input.copy(scheduledArrivalUtc = "2026-11-13T10:29:00Z"), reviewedNumbers = true) {}
            }.isFailure)
            val corrected = f.input.copy(customerCode = "XY", arrivalFlightNumber = "0001", departureFlightNumber = "1234")
            restarted.save(saved, corrected, reviewedNumbers = true) {}
            assertFalse(restarted.row(f.id)!!.requiresNumberReview)
            if (unconfirmed) assertTrue(runCatching { restarted.discard(f.id) }.isFailure)
            assertEquals("XY 0001/1234", restarted.localFlight(f.id)!!.flightNumber)
            assertFalse(restarted.syncPending())
            assertEquals(listOf(f.id to corrected), f.creates)
            assertEquals(listOf(Triple(f.id, LOCAL_ADHOC_VERSION, f.v1)), f.releases)
        }
    }

    @Test fun oldCreationAlreadyCommittedKeepsCorrectedDraftAndWorkLockedForManualReconciliation() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        val flight = repo.newFlight(f.id, f.input)
        repo.save(flight, f.input) { f.work[f.id] = flight.rowVersion }
        val legacy = """{"customerId":"${f.input.customerId}","flightNumber":"SV123",
            "scheduledArrivalUtc":"${f.input.scheduledArrivalUtc}","scheduledDepartureUtc":"${f.input.scheduledDepartureUtc}"}"""
        f.dao.put(repo.row(f.id)!!.copy(inputJson = legacy, attemptOperation = "create", attemptInputJson = legacy))
        f.createHandler = { _, _ -> throw ApiException(409, """{"code":"Operations.AdHoc.IdConflict"}""") }
        val corrected = f.input.copy(arrivalFlightNumber = "0123")
        repo.save(repo.recoveryFlight(f.id)!!, corrected, reviewedNumbers = true) {}
        assertFalse(repo.syncPending())
        val restarted = f.repository()
        val conflict = restarted.pending.first().single()
        assertTrue(conflict.hasCreationConflict)
        assertFalse(conflict.attemptRejected)
        assertNotNull(conflict.attemptInputJson)
        assertEquals("SV 0123", restarted.recoveryFlight(f.id)!!.flightNumber)
        assertTrue(runCatching { restarted.discard(f.id) }.isFailure)
        assertTrue(runCatching { restarted.retry(f.id) }.isFailure)
        assertTrue(runCatching { restarted.save(flight, f.input) {} }.isFailure)
        assertFalse(restarted.syncPending())
        assertEquals(listOf(f.id to corrected), f.creates)
        assertEquals(flight.rowVersion, f.work[f.id])
        assertTrue(f.releases.isEmpty())
        assertTrue(f.updates.isEmpty())
    }

    @Test fun nonFlightCanBeSavedWithOnlyCustomerAtTheEmployeesStation() = runBlocking {
        val f = Fixture()
        val repository = f.repository()
        repository.refreshContext()
        f.online = false
        val input = AdHocFlightInput(f.input.customerId, isFlight = false)

        repository.save(repository.newFlight(f.id, input), input) {}
        val restored = checkNotNull(f.repository().localFlight(f.id))

        assertEquals(f.station, restored.stationId)
        assertFalse(restored.isFlight)
        assertNull(restored.flightNumber)
        assertNull(restored.scheduledArrivalUtc)
        assertNull(restored.scheduledDepartureUtc)
        assertNotNull(input.copy(isFlight = true).validationMessage())
        assertNotNull(input.copy(arrivalFlightNumber = "12//1").validationMessage())
    }

    @Test fun aircraftSelectionIsRequiredForNewFlightsAndSurvivesAnOfflineEdit() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        f.online = false
        val blank = f.input.copy(aircraftTypeId = null)
        val flight = repo.newFlight(f.id, blank)
        for (id in listOf(null, "not-an-id", "00000000-0000-0000-0000-000000000000")) {
            val save = runCatching { repo.save(flight, blank.copy(aircraftTypeId = id)) { fail("Staged dependent work") } }
            assertTrue(save.exceptionOrNull() is IllegalStateException)
        }
        assertNull(repo.row(f.id))
        assertNull(blank.validationMessage(f.ack(f.id, blank, f.v1)))
        repo.save(flight, f.input, aircraftTypeModel = "A320") {}
        val local = f.repository().localFlight(f.id)!!
        assertEquals(f.input.aircraftTypeId, local.aircraftTypeId)
        assertEquals("A320", local.aircraftTypeModel)
        f.online = true
        assertFalse(repo.syncPending())
        val existing = repo.localFlight(f.id)!!
        assertNotNull(blank.validationMessage(existing))
        val edit = f.input.copy(aircraftTypeId = "77777777-7777-7777-7777-777777777777")
        f.online = false
        repo.save(existing, edit, aircraftTypeModel = "B737") {}
        assertEquals("B737", f.repository().localFlight(f.id)!!.aircraftTypeModel)
        f.online = true
        assertFalse(repo.syncPending())
        assertEquals(listOf(Triple(f.id, edit, f.v1)), f.updates)
    }

    @Test fun optionalAircraftCanBeClearedOnAnExistingNonFlight() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        val input = f.input.copy(isFlight = false)
        val original = f.ack(f.id, input, f.v1)
        repo.save(original, input.copy(aircraftTypeId = null)) {}
        val local = f.repository().localFlight(f.id)!!
        assertNull(local.aircraftTypeId)
        assertNull(local.aircraftTypeModel)
        assertFalse(repo.syncPending())
        assertEquals(input.copy(aircraftTypeId = null, aircraftTypeChanged = true), f.updates.single().second)
    }

    @Test fun olderCreationWaitsForATypeUnlessTheServerMayHaveAlreadyAcceptedIt() = runBlocking {
        for (attempted in listOf(false, true)) {
            val f = Fixture()
            val repo = f.repository()
            repo.refreshContext()
            val blank = f.input.copy(aircraftTypeId = null)
            val flight = repo.newFlight(f.id, blank)
            val json = com.nags.operations.data.api.HttpClientFactory.json
            val payload = json.encodeToString(blank)
            f.work[f.id] = flight.rowVersion
            f.dao.put(AdHocFlightPendingEntity(f.firstOwner, f.id, f.station, payload,
                json.encodeToString(flight), flight.rowVersion, f.context.asOfUtc,
                attemptOperation = "create".takeIf { attempted }, attemptInputJson = payload.takeIf { attempted }))
            assertFalse(repo.syncPending())
            if (attempted) {
                assertEquals(listOf(f.id to blank), f.creates)
            } else {
                assertTrue(f.creates.isEmpty())
                assertTrue(repo.row(f.id)!!.requiresAircraftReview)
                val recovered = repo.recoveryFlight(f.id)!!
                assertTrue(recovered.canEditFlightDetails)
                assertTrue(runCatching { repo.save(recovered, f.input.copy(arrivalFlightNumber = "001")) {} }.isFailure)
                repo.save(recovered, f.input, aircraftTypeModel = "A320") {}
                assertFalse(repo.syncPending())
                assertEquals(listOf(f.id to f.input), f.creates)
            }
            assertEquals(f.v1, f.work[f.id])
        }
    }

    @Test fun invalidFlightNumbersCannotBeQueuedOfflineOrSaveDependentWork() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        f.online = false
        val flight = repo.newFlight(f.id, f.input).copy(customerIataCode = "SV")
        for (number in listOf("SV", "12345", "SV12345", "AB/1", "12/12345", "12//34", " 123", "123 ", "AB 12",
            "AB-12", "١٢٣", "ß", "ABCDEFGHIJK")) {
            val result = runCatching { repo.save(flight, f.input.copy(arrivalFlightNumber = number)) { fail("Saved dependent work") } }
            assertTrue(number, result.exceptionOrNull() is IllegalStateException)
        }
        assertNull(repo.row(f.id))
        assertEquals(0, f.scheduled)

        repo.save(flight, f.input.copy(customerCode = "ab")) {}
        assertEquals("AB 123", repo.localFlight(f.id)!!.flightNumber)
    }

    @Test fun savesOnlySeparateNumbersPreservingZeroesAndEditableCode() {
        val f = Fixture()
        val input = f.input.copy(customerCode = "5y", arrivalFlightNumber = "0001", departureFlightNumber = "0000")
        assertNull(input.validationMessage())
        val json = com.nags.operations.data.api.HttpClientFactory.json
        val wire = json.encodeToString(input.normalized())
        assertFalse(wire.contains("\"flightNumber\""))
        val decoded = json.decodeFromString<AdHocFlightInput>(wire)
        assertEquals("5Y", decoded.customerCode)
        assertEquals("0001", decoded.arrivalFlightNumber)
        assertEquals("0000", decoded.departureFlightNumber)
        assertEquals("5Y 0001/0000", decoded.flightNumber)
        assertEquals("5Y 0001", decoded.copy(departureFlightNumber = null).flightNumber)
        assertEquals("5Y 0000", decoded.copy(isFlight = false, arrivalFlightNumber = null).flightNumber)
        for (bad in listOf("12345", "A", "RJ12", "1/2", " 2", "٣")) {
            assertNotNull(bad, input.copy(arrivalFlightNumber = bad).validationMessage())
            assertNotNull(bad, input.copy(departureFlightNumber = bad, isFlight = false).validationMessage())
        }
        for (bad in listOf("ABC", "AB9Z", "A ", "a-", "ß")) {
            assertNotNull(bad, input.copy(customerCode = bad).validationMessage())
        }
        assertNull(input.copy(customerCode = "A").validationMessage())
        assertNull(input.copy(customerCode = null).validationMessage())
        assertNotNull(input.copy(arrivalFlightNumber = null).validationMessage())
        assertNull(input.copy(arrivalFlightNumber = null, isFlight = false).validationMessage())
    }

    @Test fun historicalNumberIsNotDisplayedAndDoesNotBlockUnrelatedWork() = runBlocking {
        val f = Fixture()
        val input = f.input.copy(customerCode = null, arrivalFlightNumber = null)
        val json = com.nags.operations.data.api.HttpClientFactory.json
        val legacy = json.encodeToString(f.ack(f.id, input, f.v1)).dropLast(1) + ""","flightNumber":"A-123"}"""
        val existing = json.decodeFromString<FlightDetail>(legacy)
        assertNull(existing.flightNumber)
        assertNull(input.validationMessage(existing))
        assertNotNull(input.copy(customerId = "55555555-5555-5555-5555-555555555555").validationMessage(existing))
        assertNotNull(input.validationMessage(existing.copy(rowVersion = LOCAL_ADHOC_VERSION)))
        val repo = f.repository()
        repo.refreshContext()
        val revised = input.copy(scheduledArrivalUtc = "2026-11-13T10:10:00Z", scheduledDepartureUtc = "2026-11-13T11:10:00Z")
        repo.save(existing, revised) {}
        assertFalse(repo.syncPending())
        assertEquals(listOf(Triple(f.id, revised, f.v1)), f.updates)
        assertNull(repo.localFlight(f.id)!!.flightNumber)
    }

    @Test fun lostCreationResponseRetriesTheExactOriginalFingerprintBeforeAnyNewPlanningDetails() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        val flight = repo.newFlight(f.id, f.input)
        repo.save(flight, f.input) {}
        f.createHandler = { _, _ -> throw IOException("Lost response") }
        assertTrue(repo.syncPending())
        val frozen = repo.row(f.id)!!.attemptInputJson
        val correction = f.input.copy(arrivalFlightNumber = "202")
        repo.save(flight, correction) {}
        assertEquals(frozen, repo.row(f.id)!!.attemptInputJson)
        f.createHandler = { id, input -> f.ack(id, input, f.v1) }
        assertTrue(f.repository().syncPending())
        assertEquals(listOf(f.id to f.input, f.id to f.input), f.creates)
        assertTrue(f.updates.isEmpty())
        assertEquals("pending", repo.row(f.id)!!.status)
        assertFalse(f.repository().syncPending())
        assertEquals(listOf(Triple(f.id, correction.normalized(), f.v1)), f.updates)
        assertEquals("SV 202", repo.localFlight(f.id)!!.flightNumber)
        assertEquals(listOf(Triple(f.id, LOCAL_ADHOC_VERSION, f.v1), Triple(f.id, f.v1, "AAAAAAAAAAI=")), f.planningAcks)
    }

    @Test fun lateSectionOrMediaStagingFailureRollsBackCreationAndKeepsEarlierOwnedInput() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        val existingId = "77777777-7777-7777-7777-777777777777"
        f.work[existingId] = "earlier-owned-version"
        val flight = repo.newFlight(f.id, f.input)
        assertTrue(runCatching { repo.save(flight, f.input) {
            f.work[f.id] = flight.rowVersion
            throw IOException("Selected attachment cannot be copied")
        } }.isFailure)
        assertNull(repo.row(f.id))
        assertEquals(mapOf(existingId to "earlier-owned-version"), f.work)
        assertEquals(0, f.scheduled)
        assertTrue(f.creates.isEmpty())
    }

    @Test fun aFrozenOperationalAttemptCannotBeRetargetedByAPlanningSave() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        val recorded = f.ack(f.id, f.input, f.v1)
        f.work[f.id] = f.v1
        f.frozenWork = true
        // The fixture rejects the same hold that the actual coordinator rejects for frozen requests.
        assertTrue(runCatching { repo.save(recorded, f.input.copy(arrivalFlightNumber = "201")) {} }.isFailure)
        assertNull(repo.row(f.id))
        assertEquals(f.v1, f.work[f.id])
        assertTrue(f.releases.isEmpty())
    }

    @Test fun knownStationChangesAndDeniedContextRemoveLocalMembershipButRetainRecoverableIntent() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        repo.save(repo.newFlight(f.id, f.input), f.input) {}
        repo.confirmStation("88888888-8888-8888-8888-888888888888")
        assertTrue(repo.localFlights().isEmpty())
        assertNotNull(repo.recoveryFlight(f.id))
        assertEquals(1, repo.pending.first().size)
        repo.refreshContext()
        f.contextHandler = { throw ApiException(403, "Denied") }
        assertTrue(runCatching { repo.refreshContext() }.isFailure)
        assertNull(repo.cachedContext())
        assertTrue(repo.localFlights().isEmpty())
        assertNotNull(repo.row(f.id))
    }

    @Test fun switchedAccountCannotPublishAnOldCreationResponseOrExposeItsLocalFlight() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        repo.save(repo.newFlight(f.id, f.input), f.input) {}
        val started = CompletableDeferred<Unit>()
        val response = CompletableDeferred<FlightDetail>()
        f.createHandler = { _, _ -> started.complete(Unit); response.await() }
        val pending = async { repo.syncPending() }
        started.await()
        f.owner.value = "other-api|other-account"
        response.complete(f.ack(f.id, f.input, f.v1))
        assertFalse(pending.await())
        assertTrue(repo.localFlights().isEmpty())
        assertTrue(repo.pending.first().isEmpty())
        assertTrue(f.releases.isEmpty())
        f.owner.value = f.firstOwner
        assertNull(repo.row(f.id)!!.materializedDetailJson)
        assertNotNull(repo.row(f.id)!!.attemptInputJson)
    }

    @Test fun transmittedUnknownCreationCannotBeDiscardedButDefinitiveFailureCanBeDiscardedWithDependentWork() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        val flight = repo.newFlight(f.id, f.input)
        repo.save(flight, f.input) { f.work[f.id] = flight.rowVersion }
        f.createHandler = { _, _ -> throw IOException("Unknown outcome") }
        repo.syncPending()
        assertTrue(runCatching { repo.discard(f.id) }.isFailure)
        assertNotNull(repo.row(f.id))
        assertEquals(1, f.work.size)
        f.createHandler = { _, _ -> throw ApiException(400, "Rejected before creation") }
        assertFalse(repo.syncPending())
        assertTrue(repo.row(f.id)!!.attemptRejected)
        repo.discard(f.id)
        assertNull(repo.row(f.id))
        assertTrue(f.work.isEmpty())
    }

    @Test fun onlyMaterializedFlightsAreRevokedByACompleteServerManifestAndPreparedOnesReleaseTheirFallback() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        repo.save(repo.newFlight(f.id, f.input), f.input) {}
        repo.syncPending()
        val newId = "77777777-7777-7777-7777-777777777777"
        repo.save(repo.newFlight(newId, f.input), f.input) {}
        repo.reconcileManifest(emptySet(), false)
        assertEquals(listOf(newId), repo.localFlights().map { it.id })
        assertNotNull(repo.recoveryFlight(f.id))
        repo.reconcileManifest(setOf(f.id), true)
        assertNull(repo.row(f.id))
        assertNotNull(repo.row(newId))
    }

    @Test fun arrivalOrWorkImmediatelyLocksPreviouslyUnsentFlightDetails() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        val flight = repo.newFlight(f.id, f.input)
        repo.save(flight, f.input) { f.work[f.id] = flight.rowVersion }
        val before = repo.row(f.id)
        assertTrue(runCatching { repo.save(flight, f.input.copy(arrivalFlightNumber = "201")) {} }.isFailure)
        assertEquals(before, repo.row(f.id))
    }

    @Test fun localSourceHintsIgnoreInitialStateAndAttemptBookkeepingWithoutSuppressingRealIdentityChanges() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        var hints = 0
        val collector = launch(start = CoroutineStart.UNDISPATCHED) { repo.localChanges.collect { hints++ } }
        try {
            repeat(20) { yield() }
            assertEquals(0, hints)
            repo.refreshContext()
            repeat(20) { yield() }
            assertEquals(0, hints)
            repo.save(repo.newFlight(f.id, f.input), f.input) {}
            repeat(20) { yield() }
            assertEquals(1, hints)
            f.createHandler = { _, _ -> throw IOException("Lost response") }
            repo.syncPending()
            repeat(20) { yield() }
            assertEquals(1, hints)
            repo.retry(f.id)
            repeat(20) { yield() }
            assertEquals(1, hints)
            f.createHandler = { id, input -> f.ack(id, input, f.v1) }
            repo.syncPending()
            repeat(20) { yield() }
            assertEquals(2, hints)
        } finally { collector.cancel() }
    }

    @Test fun aPendingCustomerCorrectionKeepsItsSelectedCaptionAndRejectsOutOfWindowStaging() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        repo.save(repo.newFlight(f.id, f.input), f.input) {}
        repo.syncPending()
        val customer = "66666666-6666-6666-6666-666666666666"
        val corrected = f.input.copy(customerId = customer)
        repo.save(f.ack(f.id, f.input, f.v1).copy(customerName = "Selected customer", customerIataCode = "XY"), corrected) {}
        assertEquals(customer, repo.localFlight(f.id)!!.customerId)
        assertEquals("Selected customer", repo.localFlight(f.id)!!.customerName)
        assertEquals("XY", repo.localFlight(f.id)!!.customerIataCode)
        val before = repo.row(f.id)
        assertTrue(runCatching { repo.save(f.ack(f.id, f.input, f.v1),
            corrected.copy(scheduledArrivalUtc = "2026-11-15T10:00:00Z", scheduledDepartureUtc = "2026-11-15T11:00:00Z")) {} }.isFailure)
        assertEquals(before, repo.row(f.id))
    }

    @Test fun revokedMaterializedRecoveryRedactsOtherEmployeesGraphAndKeepsOnlyTheRetainedIdentity() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        val colleague = AssignedEmployee("66666666-6666-6666-6666-666666666666", "Colleague", "E2")
        val arrived = f.ack(f.id, f.input, f.v1).copy(assignedEmployees = listOf(colleague),
            arrivalSubmissions = listOf(FlightArrivalSubmission("77777777-7777-7777-7777-777777777777", colleague,
                f.context.asOfUtc, "88888888-8888-8888-8888-888888888888", "Aircraft", "TAIL", receivedByEmployee = colleague,
                isAccepted = true, createdAtUtc = f.context.asOfUtc)),
            services = listOf(FlightServiceRecord("99999999-9999-9999-9999-999999999999", f.context.allowedServiceIds.single(),
                "Service", f.context.asOfUtc, createdByUserId = "colleague", createdAtUtc = f.context.asOfUtc)))
        f.dao.put(AdHocFlightPendingEntity(f.firstOwner, f.id, f.station,
            com.nags.operations.data.api.HttpClientFactory.json.encodeToString(f.input),
            com.nags.operations.data.api.HttpClientFactory.json.encodeToString(arrived), f.v1, f.context.asOfUtc,
            materializedDetailJson = com.nags.operations.data.api.HttpClientFactory.json.encodeToString(arrived), viewRevoked = true))
        val recovered = repo.recoveryFlight(f.id)!!
        assertEquals(f.input.flightNumber, recovered.flightNumber)
        assertTrue(recovered.arrivalSubmissions.isEmpty())
        assertTrue(recovered.departureSubmissions.isEmpty())
        assertTrue(recovered.services.isEmpty())
        assertTrue(recovered.tasks.isEmpty())
        assertTrue(recovered.cancellationSubmissions.isEmpty())
        assertTrue(recovered.assignedEmployees.isEmpty())
        assertFalse(recovered.canEditFlightDetails)
        assertFalse(recovered.canSaveArrival || recovered.canSaveDeparture || recovered.canSaveServices || recovered.canSaveTasks || recovered.canSaveCancellation)
    }

    @Test fun discardingMaterializedPlanningPreservesTheDependentOperationalIntentAtItsOriginalReviewedVersion() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        val recorded = f.ack(f.id, f.input, f.v1)
        repo.save(recorded, f.input.copy(arrivalFlightNumber = "203")) { f.work[f.id] = f.v1 }
        assertNotNull(repo.row(f.id))
        repo.discard(f.id)
        assertNull(repo.row(f.id))
        assertEquals(mapOf(f.id to f.v1), f.work)
        assertEquals(listOf(Triple(f.id, f.v1, f.v1)), f.releases)
    }

    @Test fun recoveredCreationWithChangedPlanningAdoptsCurrentDisplayButKeepsTheOriginalWorkForReview() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        val flight = repo.newFlight(f.id, f.input)
        repo.save(flight, f.input) { f.work[f.id] = flight.rowVersion }
        val current = f.input.copy(arrivalFlightNumber = "204", scheduledDepartureUtc = "2026-11-13T12:00:00Z")
        f.createHandler = { id, _ -> f.ack(id, current, f.v1) }
        repo.syncPending()
        assertEquals("SV 204", repo.localFlight(f.id)!!.flightNumber)
        assertEquals(current.scheduledDepartureUtc, repo.localFlight(f.id)!!.scheduledDepartureUtc)
        assertEquals(f.input, com.nags.operations.data.api.HttpClientFactory.json.decodeFromString<AdHocFlightInput>(
            checkNotNull(repo.row(f.id)!!.acknowledgedCreationInputJson)))
        assertEquals(LOCAL_ADHOC_VERSION, f.work[f.id])
        assertTrue(f.heldReviews.containsKey(f.id))
        assertTrue(f.releases.isEmpty())
        assertTrue(f.planningAcks.isEmpty())
    }

    @Test fun recoveredCreationWithAColleaguesArrivalHoldsInitialWorkAndPreservesLaterDesiredPlanning() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        val flight = repo.newFlight(f.id, f.input)
        repo.save(flight, f.input) {}
        f.createHandler = { _, _ -> throw IOException("Lost response") }
        repo.syncPending()
        val later = f.input.copy(arrivalFlightNumber = "205")
        repo.save(flight, later) { f.work[f.id] = flight.rowVersion }
        val colleague = AssignedEmployee("66666666-6666-6666-6666-666666666666", "Colleague", "E2")
        f.createHandler = { id, original -> f.ack(id, original, f.v1).copy(canEditFlightDetails = false,
            arrivalSubmissions = listOf(FlightArrivalSubmission("77777777-7777-7777-7777-777777777777", colleague,
                f.context.asOfUtc, "88888888-8888-8888-8888-888888888888", "Aircraft", "TAIL", receivedByEmployee = colleague,
                isAccepted = true, createdAtUtc = f.context.asOfUtc))) }
        assertTrue(repo.syncPending())
        assertEquals(later, com.nags.operations.data.api.HttpClientFactory.json.decodeFromString<AdHocFlightInput>(repo.row(f.id)!!.inputJson))
        assertEquals("pending", repo.row(f.id)!!.status)
        assertEquals(LOCAL_ADHOC_VERSION, f.work[f.id])
        assertTrue(f.heldReviews.containsKey(f.id))
        assertTrue(f.releases.isEmpty())
        assertTrue(f.planningAcks.isEmpty())
    }

    @Test fun confirmedPartialWorkLocksMaterializedPlanningAfterThePendingQueueClearsAndRestart() = runBlocking {
        for (kind in listOf("arrival", "service", "task", "cancellation")) {
            val f = Fixture()
            val repo = f.repository()
            repo.refreshContext()
            repo.save(repo.newFlight(f.id, f.input), f.input) {}
            repo.syncPending()
            assertTrue(repo.localFlight(f.id)!!.canEditFlightDetails)
            f.work[f.id] = f.v1
            val employee = AssignedEmployee(f.staff, "Employee", "E1")
            val acknowledged = f.ack(f.id, f.input, "AAAAAAAAAAI=").let { detail -> when (kind) {
                "arrival" -> detail.copy(arrivalSubmissions = listOf(FlightArrivalSubmission("arrival", employee,
                    f.context.asOfUtc, "aircraft", "Aircraft", "TAIL", receivedByEmployee = employee,
                    isAccepted = true, createdAtUtc = f.context.asOfUtc)))
                "service" -> detail.copy(services = listOf(FlightServiceRecord("service", "service-type", "Service",
                    f.context.asOfUtc, createdByUserId = "user", createdAtUtc = f.context.asOfUtc)))
                "task" -> detail.copy(tasks = listOf(FlightTaskRecord("task", 0, f.context.asOfUtc,
                    createdByUserId = "user", createdAtUtc = f.context.asOfUtc)))
                else -> detail.copy(hasCancellationSubmission = true, cancellationSubmissions = listOf(
                    FlightCancellationSubmission("cancel", employee, f.context.asOfUtc, isAccepted = true, createdAtUtc = f.context.asOfUtc)))
            } }
            // Legacy section responses preserve the old canEdit=true value until the cache projects the known work.
            assertTrue(acknowledged.canEditFlightDetails)
            repo.recordAcknowledged(acknowledged)
            f.work.clear()
            val restarted = f.repository().localFlight(f.id)!!
            assertFalse(kind, restarted.canEditFlightDetails)
            assertTrue(restarted.canSaveArrival && restarted.canSaveDeparture && restarted.canSaveServices && restarted.canSaveTasks)
            assertEquals("AAAAAAAAAAI=", restarted.rowVersion)
            assertTrue(runCatching { f.repository().save(restarted, f.input.copy(arrivalFlightNumber = "201")) {} }.isFailure)
        }
    }

    @Test fun anOlderManifestCanRevokeOnlyFallbacksAlreadyMaterializedWhenItsReadBegan() = runBlocking {
        val f = Fixture()
        val repo = f.repository()
        repo.refreshContext()
        repo.save(repo.newFlight(f.id, f.input), f.input) {}
        repo.syncPending()
        assertNotNull(repo.localFlight(f.id))
        repo.reconcileManifest(emptySet(), false, materializedAtReadStart = emptySet())
        assertNotNull(repo.localFlight(f.id))
        assertFalse(repo.row(f.id)!!.viewRevoked)
        repo.reconcileManifest(emptySet(), true, materializedAtReadStart = setOf(f.id))
        assertNull(repo.localFlight(f.id))
        assertNotNull(repo.row(f.id)) // Confirmed loss hides the fallback; retained input remains recoverable.
        assertTrue(repo.row(f.id)!!.viewRevoked)
    }

    private class Fixture {
        val firstOwner = "api|account"
        val owner = MutableStateFlow<String?>(firstOwner)
        val dao = MemoryAdHocDao()
        var online = true
        val id = "11111111-1111-1111-1111-111111111111"
        val station = "22222222-2222-2222-2222-222222222222"
        val staff = "33333333-3333-3333-3333-333333333333"
        val input = AdHocFlightInput("44444444-4444-4444-4444-444444444444", "SV", "123", null,
            "2026-11-13T10:00:00Z", "2026-11-13T11:00:00Z", aircraftTypeId = "88888888-8888-8888-8888-888888888888")
        val v1 = "AAAAAAAAAAE="
        val context = AdHocFlightContext(station, "AAA", "Station", "Etc/UTC", staff, true, true, true, true, true,
            listOf("55555555-5555-5555-5555-555555555555"), "2026-11-13T10:00:00Z", "2026-11-12T22:00:00Z", "2026-11-13T22:00:00Z")
        var contextHandler: suspend () -> AdHocFlightContext = { context }
        var checkHandler: suspend (String, AdHocFlightInput) -> Unit = { _, _ -> }
        val work = linkedMapOf<String, String>()
        var frozenWork = false
        var scheduled = 0
        val creates = mutableListOf<Pair<String, AdHocFlightInput>>()
        val updates = mutableListOf<Triple<String, AdHocFlightInput, String>>()
        val releases = mutableListOf<Triple<String, String, String>>()
        val planningAcks = mutableListOf<Triple<String, String, String>>()
        val heldReviews = mutableMapOf<String, String>()
        var createHandler: suspend (String, AdHocFlightInput) -> FlightDetail = { id, input -> ack(id, input, v1) }
        var updateHandler: suspend (String, AdHocFlightInput, String) -> FlightDetail = { id, input, _ -> ack(id, input, "AAAAAAAAAAI=") }
        fun ack(id: String, input: AdHocFlightInput, version: String) = FlightDetail(id, input.arrivalFlightNumber, input.customerId,
            customerCode = input.customerCode, departureFlightNumber = input.departureFlightNumber, isFlight = input.isFlight,
            aircraftTypeId = input.aircraftTypeId, aircraftTypeModel = input.aircraftTypeId?.let { "A320" },
            customerName = "Customer", stationId = station, stationIata = "AAA", stationName = "Station",
            operationTypeId = ADHOC_OPERATION_TYPE_ID, operationTypeName = "AdHoc", scheduledArrivalUtc = input.scheduledArrivalUtc,
            scheduledDepartureUtc = input.scheduledDepartureUtc, isPerLanding = false, createdAtUtc = context.asOfUtc,
            rowVersion = version, stationTimeZoneId = context.stationTimeZoneId, currentStaffMemberId = staff,
            canSaveArrival = true, canSaveDeparture = true, canSaveServices = true, canSaveTasks = true,
            isAdHocFlight = true, canEditFlightDetails = true)
        private suspend fun transaction(block: suspend () -> Unit) {
            val rows = dao.pending.value.toList(); val contexts = dao.contexts.value.toList(); val oldWork = work.toMap()
            try { block() } catch (error: Throwable) {
                dao.pending.value = rows; dao.contexts.value = contexts; work.clear(); work.putAll(oldWork); throw error
            }
        }
        fun repository() = AdHocFlightsRepository(dao, owner, { owner.value }, { staff }, { "Employee" }, { online },
            { contextHandler() }, { id, input -> creates += id to input; createHandler(id, input) },
            { id, input, version -> updates += Triple(id, input, version); updateHandler(id, input, version) },
            { id, input -> checkHandler(id, input) },
            FlightOperationsGate(),
            commit = { identity, sections, after -> transaction { identity(); sections(); after() } },
            holdWork = { id -> check(!frozenWork); work[id] },
            releaseWork = { id, before, after -> work[id]?.let { check(it == before); work[id] = after; releases += Triple(id, before, after) } },
            removeWork = { work.remove(it); Unit }, hasWork = { it in work }, transaction = { transaction(it) },
            schedule = { scheduled++ }, now = { context.asOfUtc },
            onPlanningAcknowledged = { id, before, after -> planningAcks += Triple(id, before, after) },
            holdWorkForReview = { id, message -> heldReviews[id] = message })
    }
}

private class MemoryAdHocDao : AdHocFlightDao {
    val contexts = MutableStateFlow<List<AdHocFlightContextEntity>>(emptyList())
    val pending = MutableStateFlow<List<AdHocFlightPendingEntity>>(emptyList())
    override suspend fun context(owner: String) = contexts.value.firstOrNull { it.ownerSubject == owner }
    override fun observeContext(owner: String) = contexts.map { rows -> rows.firstOrNull { it.ownerSubject == owner } }
    override suspend fun putContext(row: AdHocFlightContextEntity) { contexts.value = contexts.value.filterNot { it.ownerSubject == row.ownerSubject } + row }
    override suspend fun deleteContext(owner: String) { contexts.value = contexts.value.filterNot { it.ownerSubject == owner } }
    override suspend fun rows(owner: String) = pending.value.filter { it.ownerSubject == owner }
    override fun observe(owner: String) = pending.map { rows -> rows.filter { it.ownerSubject == owner } }
    override suspend fun put(row: AdHocFlightPendingEntity) { pending.value = pending.value.filterNot { it.ownerSubject == row.ownerSubject && it.flightId == row.flightId } + row }
    override suspend fun delete(owner: String, id: String) { pending.value = pending.value.filterNot { it.ownerSubject == owner && it.flightId == id } }
    override suspend fun clearRows() { pending.value = emptyList() }
    override suspend fun clearContexts() { contexts.value = emptyList() }
}
