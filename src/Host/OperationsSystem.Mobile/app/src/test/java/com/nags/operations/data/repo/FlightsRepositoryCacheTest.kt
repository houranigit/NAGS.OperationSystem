package com.nags.operations.data.repo

import com.nags.operations.data.CustomerLogoDownload
import com.nags.operations.data.withVisibilityReports

import com.nags.operations.data.ApiException
import com.nags.operations.data.AssignedEmployee
import com.nags.operations.data.FlightCategory
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightDetailsBatch
import com.nags.operations.data.FlightReturnToRampRecord
import com.nags.operations.data.FlightListItem
import com.nags.operations.data.FlightPage
import com.nags.operations.data.LOCAL_ADHOC_VERSION
import com.nags.operations.data.db.dao.FlightCacheDao
import com.nags.operations.data.db.entities.FlightDetailCacheEntity
import com.nags.operations.data.db.entities.FlightSnapshotEntity
import java.io.IOException
import java.time.Instant
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import java.nio.file.Files
import kotlinx.coroutines.CoroutineName
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.withContext
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.*
import org.junit.Test

class FlightsRepositoryCacheTest {
    private val dao = MemoryFlightCacheDao()
    private val owner = MutableStateFlow<String?>("http://branch/|account")
    private var online = true
    private var clock = "2026-11-04T10:00:00Z"
    private var serverItems = listOf(item("one"), item("two"))
    private var listFailure: Exception? = null
    private var detailFailure: Exception? = null
    private val detailReads = mutableListOf<String>()
    private val pageReads = mutableListOf<Pair<Int, Int>>()
    private var detailNumber = "123"
    private var prepareOffline: suspend (FlightDetail) -> Unit = {}
    private var invitationReads = 0
    private var invitationWrites = 0
    private var logoStore: CustomerLogoStore? = null
    private var serverStation = "station"
    private var includeScope = true
    private val categoryReads = mutableListOf<FlightCategory?>()
    private var pageLoader: suspend (Int, Int, String?) -> FlightPage = { page, size, _ ->
        listFailure?.let { throw it }
        pageReads += page to size
        val totalPages = if (serverItems.isEmpty()) 0 else (serverItems.size - 1) / size + 1
        FlightPage(serverItems.drop((page - 1) * size).take(size), page, size,
            serverItems.size.toLong(), totalPages, page > 1, page < totalPages)
    }
    private var detailLoader: suspend (String) -> FlightDetail = { id ->
        detailFailure?.let { throw it }
        detailReads += id
        detail(id, detailNumber)
    }

    private fun repository(localAdHocFlights: suspend () -> List<FlightDetail> = { emptyList() },
        recordAdHoc: suspend (FlightDetail) -> Unit = {},
        unmaterializedAdHoc: suspend (String) -> Boolean = { false },
        reconcileAdHoc: suspend (Set<String>, Boolean, Set<String>) -> Unit = { _, _, _ -> },
        onPreparationFailure: (Exception) -> Unit = {},
        additionalCachedFlight: suspend (String) -> FlightDetail? = { null },
        fetchFlightBatch: (suspend (List<String>) -> FlightDetailsBatch?)? = null,
        operationGate: FlightOperationsGate = FlightOperationsGate(),
        hasPendingWork: suspend (String) -> Boolean = { false },
        sendDeletion: suspend (String, String) -> Unit = { _, _ -> fail("Unexpected deletion") },
        revokeAdHoc: suspend (String, String?) -> Unit = { _, _ -> },
        revokeAdditional: suspend (String, String?, (suspend () -> Unit)?) -> Unit = { _, _, _ -> },
    ) = FlightsRepository(
        fetchFlights = { page, size, search, category ->
            categoryReads += category
            pageLoader(page, size, search).let { result ->
                val filtered = result.copy(items = result.items.filter { category == null || when (category) {
                    FlightCategory.MyFlights -> it.isMyFlight
                    FlightCategory.PerLanding -> it.isPerLanding && !it.isMyAdHocFlight
                    FlightCategory.AdHoc -> it.isMyAdHocFlight
                    FlightCategory.NonFlights -> !it.isFlight
                } })
                if (includeScope) scoped(filtered) else filtered
            }
        },
        fetchFlight = { detailLoader(it) },
        fetchFlightBatch = fetchFlightBatch,
        fetchInvitationOptions = { invitationReads++; emptyList() },
        sendInvitation = { _, _, _ -> invitationWrites++ },
        operationGate = operationGate, hasPendingWork = hasPendingWork, sendDeletion = sendDeletion,
        revokeAdHoc = revokeAdHoc, revokeAdditional = revokeAdditional,
        logoStore = logoStore, prepareOffline = { prepareOffline(it) },
        localAdHocFlights = localAdHocFlights, recordAdHoc = recordAdHoc, unmaterializedAdHoc = unmaterializedAdHoc,
        reconcileAdHoc = reconcileAdHoc, onPreparationFailure = onPreparationFailure, additionalCachedFlight = additionalCachedFlight,
        dao = dao, ownerFlow = owner, currentOwner = { owner.value }, isOnline = { online }, now = { clock },
    )

    @Test fun cancellationValidationInsideRoomDoesNotWaitForACacheMutationThatIsWaitingForRoom() = runBlocking {
        val repository = repository()
        detailLoader = { detail(it).copy(hasCancellationSubmission = true) }
        repository.refreshCache()
        val roomTransaction = Mutex()
        val backgroundWaitingForRoom = CompletableDeferred<Unit>()
        roomTransaction.lock()
        dao.beforeSnapshotRead = {
            if (currentCoroutineContext()[CoroutineName]?.name != "local-save") {
                backgroundWaitingForRoom.complete(Unit)
                roomTransaction.withLock { }
            }
        }
        val background = launch(CoroutineName("cache-update"), start = CoroutineStart.UNDISPATCHED) { repository.pruneExpired() }
        backgroundWaitingForRoom.await()
        try {
            withContext(CoroutineName("local-save")) {
                assertTrue(withTimeout(1_000) { repository.hasCachedCancellationForSave("one") })
            }
        } finally {
            roomTransaction.unlock()
            background.join()
            dao.beforeSnapshotRead = {}
        }
    }

    @Test fun cancellationEvidenceUsesOnlyAuthorizedCurrentWindowMembershipWithoutPruningOrCrossingOwners() = runBlocking {
        val repository = repository()
        detailLoader = { detail(it).copy(hasCancellationSubmission = true) }
        repository.refreshCache()
        val snapshot = dao.snapshot(owner.value!!)!!
        val cached = dao.detail(owner.value!!, "one")!!
        assertTrue(repository.hasCachedCancellationForSave("one"))
        dao.putDetails(listOf(cached.copy(flightId = "orphan", payloadJson = Json.encodeToString(detail("orphan").copy(hasCancellationSubmission = true)))))
        assertFalse(repository.hasCachedCancellationForSave("orphan"))
        dao.putSnapshot(snapshot.copy(permissionDenied = true))
        assertFalse(repository.hasCachedCancellationForSave("one"))
        dao.putSnapshot(snapshot)
        dao.putDetails(listOf(cached.copy(payloadJson = Json.encodeToString(detail("one").copy(stationId = "foreign", hasCancellationSubmission = true)))))
        assertFalse(repository.hasCachedCancellationForSave("one"))
        dao.putDetails(listOf(cached))
        clock = "2026-11-05T01:00:00Z"
        assertFalse(repository.hasCachedCancellationForSave("one"))
        assertEquals(snapshot, dao.snapshot(owner.value!!))
        assertEquals(cached, dao.detail(owner.value!!, "one"))
        clock = "2026-11-04T10:00:00Z"
        dao.beforeSnapshotRead = { owner.value = "different-account" }
        assertTrue(runCatching { repository.hasCachedCancellationForSave("one") }.isFailure)
        dao.beforeSnapshotRead = {}
        assertFalse(repository.hasCachedCancellationForSave("one"))
        owner.value = null
        assertFalse(repository.hasCachedCancellationForSave("one"))
    }

    @Test fun cancellationEvidenceIncludesAdHocAndDiscoveryFallbacksButRejectsSessionRevocationDuringTheirRead() = runBlocking {
        val local = detail("local").copy(isAdHocFlight = true, hasCancellationSubmission = true)
        val discovered = detail("discovered").copy(isUnassignedSearchFlight = true, hasCancellationSubmission = true)
        val repository = repository(localAdHocFlights = { listOf(local) }, additionalCachedFlight = { if (it == discovered.id) discovered else null })
        assertTrue(repository.hasCachedCancellationForSave(local.id))
        assertTrue(repository.hasCachedCancellationForSave(discovered.id))
        assertNull(dao.snapshot(owner.value!!)) // This read cannot initialize or broaden normal membership.
        lateinit var revoked: FlightsRepository
        revoked = repository(localAdHocFlights = { revoked.clearLocal(); listOf(local) })
        assertTrue(runCatching { revoked.hasCachedCancellationForSave(local.id) }.isFailure)
    }

    @Test fun partialWorkAcknowledgmentUpdatesTheLocalCreationFallbackWithoutNormalManifestMembership() = runBlocking {
        var fallback = detail("local").copy(isAdHocFlight = true, canEditFlightDetails = true,
            canSaveServices = true, canSaveTasks = true, canAddServices = true, canAddTasks = true)
        val repository = repository(localAdHocFlights = { listOf(fallback) }, recordAdHoc = { fallback = it })
        val service = com.nags.operations.data.FlightServiceRecord("service", "service-type", "Service", clock,
            createdByUserId = "user", createdAtUtc = clock)
        repository.recordService("local", com.nags.operations.data.FlightServiceSaved(service, "ack"))
        assertNull(dao.detail(owner.value!!, "local"))
        online = false
        val saved = repository.cachedFlight("local")!!
        assertEquals(listOf(service), saved.services)
        assertEquals("ack", saved.rowVersion)
        assertFalse(saved.canEditFlightDetails)
        assertTrue(saved.canSaveServices && saved.canSaveTasks)
        assertEquals(true, saved.canAddServices)
        assertEquals(true, saved.canAddTasks)
    }

    @Test
    fun registerWithoutRequiredStationTimeMetadataUsesTheExistingRefreshPolicy() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        repository.flight("one")
        val snapshot = dao.snapshot(owner.value!!)!!
        val payload = Json.parseToJsonElement(snapshot.payloadJson).jsonObject
        val oldRows = JsonArray(payload.getValue("items").jsonArray.map { row ->
            JsonObject(row.jsonObject - "stationTimeZoneId")
        })
        dao.putSnapshot(snapshot.copy(payloadJson = JsonObject(payload + ("items" to oldRows)).toString()))

        online = false
        assertTrue(runCatching { repository.flights() }.isFailure)
        assertTrue(runCatching { repository.flight("one") }.isFailure)
        online = true
        repository.refreshCache()
        assertEquals("Asia/Riyadh", repository.flights().items.first().stationTimeZoneId)
    }

    @Test
    fun detailWithoutRequiredStationTimeMetadataRequiresTheExistingOnlineRead() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        repository.flight("one")
        val cached = dao.detail(owner.value!!, "one")!!
        val oldDetail = JsonObject(Json.parseToJsonElement(cached.payloadJson).jsonObject - "stationTimeZoneId")
        dao.putDetails(listOf(cached.copy(payloadJson = oldDetail.toString())))

        online = false
        assertEquals(2, repository.flights().items.size)
        assertTrue(runCatching { repository.flight("one") }.isFailure)
        online = true
        assertEquals("Asia/Riyadh", repository.flight("one").stationTimeZoneId)
        online = false
        assertEquals("Asia/Riyadh", repository.flight("one").stationTimeZoneId)
    }

    @Test
    fun acceptedArrivalDoesNotDependOnDecodingAnOlderDetailCache() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        repository.flight("one")
        val cached = dao.detail(owner.value!!, "one")!!
        val oldDetail = JsonObject(Json.parseToJsonElement(cached.payloadJson).jsonObject - "stationTimeZoneId")
        dao.putDetails(listOf(cached.copy(payloadJson = oldDetail.toString())))
        val employee = com.nags.operations.data.AssignedEmployee("staff", "Employee", "E1")
        val arrival = com.nags.operations.data.FlightArrivalSubmission("arrival", employee,
            "2026-11-04T10:00:00Z", "aircraft", "A320", "HZ-TEST", receivedByEmployee = employee,
            isAccepted = true, createdAtUtc = "2026-11-04T10:00:00Z")

        repository.recordArrival("one", com.nags.operations.data.FlightArrivalSaved(arrival, "new-version"))

        online = false
        assertTrue(runCatching { repository.flight("one") }.isFailure)
    }

    @Test
    fun notificationLinksReadLocalMyFlightsWithoutNetworkOrDetailRequests() = runBlocking {
        val id = "legacy-flight-id"
        serverItems = listOf(item(id))
        val repository = repository()
        repository.refreshCache()
        val readsBefore = pageReads.toList()
        val detailReadsBefore = detailReads.toList()
        pageLoader = { _, _, _ -> throw AssertionError("A notification lookup must not fetch flights") }
        detailLoader = { throw AssertionError("A notification lookup must not fetch details") }

        assertEquals(setOf(id), repository.syncedMyFlightIds.first { it.isNotEmpty() })
        online = false
        assertEquals(setOf(id), repository.syncedMyFlightIds.first { it.isNotEmpty() })
        assertEquals(readsBefore, pageReads)
        assertEquals(detailReadsBefore, detailReads)
        assertEquals(listOf(id), dao.details(owner.value!!).map { it.flightId })
    }

    @Test
    fun notificationMembershipUsesTheSameMyFlightsPredicateAsTheTab() = runBlocking {
        serverItems = listOf(
            item("assigned"),
            item("landing").copy(isMyFlight = false, isPerLanding = true),
            item("ad-hoc").copy(isMyFlight = false, isMyAdHocFlight = true),
            item("mixed").copy(isMyFlight = false, isPerLanding = true, isMyAdHocFlight = true),
            // The server tab flag remains authoritative even for legacy mixed flags.
            item("my-flight-flag").copy(isPerLanding = true, isMyAdHocFlight = true),
        )
        val repository = repository()
        repository.refreshCache()
        val expected = repository.flights(FlightCategory.MyFlights).items.map { it.id }.toSet()
        assertEquals(setOf("assigned", "my-flight-flag"), expected)
        val readsBefore = pageReads.toList()
        val detailReadsBefore = detailReads.toList()
        pageLoader = { _, _, _ -> throw AssertionError("Notification membership must not request another page") }
        detailLoader = { throw AssertionError("Notification membership must not fetch details") }

        assertEquals(expected, repository.syncedMyFlightIds.first { it.isNotEmpty() })
        online = false
        assertEquals(expected, repository.syncedMyFlightIds.first { it.isNotEmpty() })
        assertEquals(readsBefore, pageReads)
        assertEquals(detailReadsBefore, detailReads)
    }

    @Test
    fun notificationMembershipChangesWithTheAccountWithoutFetchingFlights() = runBlocking {
        val firstId = java.util.UUID(0, 1).toString()
        val secondId = java.util.UUID(0, 2).toString()
        val firstOwner = owner.value!!
        val repository = repository()
        serverItems = listOf(item(firstId))
        repository.refreshCache()
        owner.value = "http://other-api/|another-account"
        serverItems = listOf(item(secondId))
        repository.refreshCache()
        val readsBefore = pageReads.toList()
        val detailReadsBefore = detailReads.toList()
        val observed = MutableStateFlow(emptySet<String>())
        val collector = launch(start = CoroutineStart.UNDISPATCHED) {
            repository.syncedMyFlightIds.collect { observed.value = it }
        }
        try {
            observed.first { it == setOf(secondId) }
            owner.value = firstOwner
            assertEquals(setOf(firstId), observed.first { it == setOf(firstId) })
            owner.value = null
            assertTrue(observed.first { it.isEmpty() }.isEmpty())
            assertEquals(readsBefore, pageReads)
            assertEquals(detailReadsBefore, detailReads)
        } finally { collector.cancel() }
    }

    @Test
    fun clearingLocalFlightsRemovesNotificationMembershipWithoutFetchingAgain() = runBlocking {
        serverItems = listOf(item("my-flight"))
        val repository = repository()
        repository.refreshCache()
        val readsBefore = pageReads.toList()
        val detailReadsBefore = detailReads.toList()
        val observed = MutableStateFlow(emptySet<String>())
        val collector = launch(start = CoroutineStart.UNDISPATCHED) {
            repository.syncedMyFlightIds.collect { observed.value = it }
        }
        try {
            observed.first { it == setOf("my-flight") }

            repository.clearLocal()

            assertTrue(observed.first { it.isEmpty() }.isEmpty())
            assertEquals(readsBefore, pageReads)
            assertEquals(detailReadsBefore, detailReads)
        } finally { collector.cancel() }
    }

    @Test
    fun confirmedStationChangesRemoveNotificationTargetsUntilTheNewManifestIsSynced() = runBlocking {
        val oldId = java.util.UUID(0, 1).toString()
        val newId = java.util.UUID(0, 2).toString()
        serverItems = listOf(item(oldId))
        val repository = repository()
        repository.refreshCache()
        val observed = MutableStateFlow(emptySet<String>())
        val collector = launch(start = CoroutineStart.UNDISPATCHED) {
            repository.syncedMyFlightIds.collect { observed.value = it }
        }
        try {
            observed.first { it == setOf(oldId) }
            serverStation = "new-station"
            serverItems = listOf(item(newId).copy(stationId = serverStation))
            repository.flights() // Existing flight reads confirm new station metadata; lookup itself does not fetch.
            assertTrue(observed.first { it.isEmpty() }.isEmpty())
            assertNull(dao.snapshot(owner.value!!)?.lastSuccessUtc)
            repository.refreshCache()
            assertEquals(setOf(newId), observed.first { it == setOf(newId) })
            assertEquals(listOf(oldId, newId), detailReads)
        } finally { collector.cancel() }
    }

    @Test
    fun expiredOrRevokedSyncedFlightsAreRemovedFromLocalNotificationMembership() = runBlocking {
        val id = java.util.UUID(0, 1).toString()
        serverItems = listOf(item(id))
        val repository = repository()
        repository.refreshCache()
        val observed = MutableStateFlow(emptySet<String>())
        val collector = launch(start = CoroutineStart.UNDISPATCHED) {
            repository.syncedMyFlightIds.collect { observed.value = it }
        }
        try {
            observed.first { it == setOf(id) }
            val readsBeforePrune = pageReads.toList()
            clock = "2026-11-04T23:00:00.001Z"
            repository.pruneExpired()
            assertTrue(observed.first { it.isEmpty() }.isEmpty())
            assertEquals(readsBeforePrune, pageReads)

            clock = "2026-11-04T10:00:00Z"
            repository.refreshCache()
            observed.first { it == setOf(id) }
            listFailure = ApiException(403, "Flight access revoked")
            assertTrue(runCatching { repository.flights() }.isFailure)
            assertTrue(observed.first { it.isEmpty() }.isEmpty())
            assertTrue(dao.snapshot(owner.value!!)!!.permissionDenied)
        } finally { collector.cancel() }
    }

    @Test
    fun apiOffsetTimestampsSupportLiveReadsAndOfflineFlightSnapshots() = runBlocking {
        val arrival = "2026-11-04T13:00:00+03:00"
        val departure = "2026-11-04T11:00:00+00:00"
        val response = FlightPage(items = listOf(item("one").copy(
            scheduledArrivalUtc = arrival, scheduledDepartureUtc = departure)), totalCount = 1,
            totalPages = 1, stationId = serverStation, asOfUtc = "2026-11-04T10:00:00.1234567+00:00",
            windowStartUtc = "2026-11-03T22:00:00.1234567+00:00",
            windowEndUtc = "2026-11-04T22:00:00.1234567+00:00")
        pageLoader = { page, size, _ -> response.copy(page = page, pageSize = size) }
        detailLoader = { id -> detail(id).copy(scheduledArrivalUtc = arrival, scheduledDepartureUtc = departure) }
        val repository = repository()

        assertEquals(listOf("one"), repository.flights(FlightCategory.MyFlights).items.map { it.id })
        repository.refreshCache()
        assertNull(repository.syncStatus.first().error)
        assertEquals(1, repository.syncStatus.first().itemCount)
        assertEquals(departure, repository.flight("one").scheduledDepartureUtc)
        online = false
        assertEquals(listOf("one"), repository.flights().items.map { it.id })
        assertTrue(repository.flights().fromCache)
        assertTrue(repository.flight("one").fromCache)
    }

    @Test
    fun completePagedListsAreCachedWithServerOrderAndOfflineSearchPaging() = runBlocking {
        serverItems = (1..101).map { item(it.toString(), if (it == 101) "999" else "123").copy(customerCode = "XY", customerIataCode = "SV") }
        val repository = repository()
        repository.refreshCache()
        assertEquals(listOf(1 to 100, 2 to 100), pageReads)
        assertEquals(serverItems.map { it.id }, detailReads)
        assertEquals(101, repository.syncStatus.first().itemCount)
        assertEquals(clock, repository.syncStatus.first().lastSuccessUtc)
        online = false
        val second = repository.flights(page = 2, pageSize = 100)
        assertTrue(second.fromCache)
        assertEquals(listOf("101"), second.items.map { it.id })
        assertFalse(second.hasNextPage)
        val searched = repository.flights(search = "XY-999")
        assertEquals(listOf("101"), searched.items.map { it.id })
        assertEquals(1L, searched.totalCount)
        assertEquals(listOf("101"), repository.flights(search = "XY 999").items.map { it.id })
    }

    @Test
    fun everyEligibleDetailIsPreparedWithoutOpeningAndLostVisibilityPrunesIt() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        detailNumber = "456"
        repository.refreshCache()
        assertEquals(listOf("one", "two", "one", "two"), detailReads)
        online = false
        val cached = repository.flight("one")
        assertEquals("456", cached.flightNumber)
        assertTrue(cached.fromCache)
        assertEquals("456", repository().flight("two").flightNumber)
        online = true
        serverItems = listOf(item("two"))
        repository.refreshCache()
        assertEquals(listOf("one", "two", "one", "two", "two"), detailReads)
        online = false
        assertTrue(runCatching { repository.flight("one") }.isFailure)
        assertEquals(listOf("two"), repository.flights().items.map { it.id })
    }

    @Test
    fun incompletePaginationAndTransientReadsRetainTheLastSuccessfulSnapshot() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        repository.flight("one")
        val before = dao.snapshot(owner.value!!)!!
        clock = "2026-11-04T10:01:00Z"
        pageLoader = { page, size, _ ->
            if (page == 2) throw IOException("Disconnected")
            FlightPage(listOf(item("new")), page, size, 2, 2, false, true)
        }
        repository.refreshCache()
        val after = dao.snapshot(owner.value!!)!!
        assertEquals(before.payloadJson, after.payloadJson)
        assertEquals(before.lastSuccessUtc, after.lastSuccessUtc)
        assertEquals(before.lastDurationMs, after.lastDurationMs)
        assertEquals(clock, after.lastAttemptUtc)
        assertNotNull(after.error)
        assertNotNull(dao.detail(owner.value!!, "one"))
        listFailure = IOException("Disconnected")
        pageLoader = { _, _, _ -> throw listFailure!! }
        assertTrue(repository.flights().fromCache)
        detailFailure = ApiException(503, "Unavailable")
        assertTrue(repository.flight("one").fromCache)
    }

    @Test
    fun listPermissionDenialClearsFlightsAndDetailsWithoutOfflineFallback() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        repository.flight("one")
        listFailure = ApiException(403, "Denied")
        val failure = runCatching { repository.flights() }.exceptionOrNull()
        assertTrue(failure is ApiException && failure.statusCode == 403)
        val status = repository.syncStatus.first()
        assertTrue(status.permissionDenied)
        assertEquals(0, status.itemCount)
        assertNull(status.lastSuccessUtc)
        assertTrue(dao.details(owner.value!!).isEmpty())
        online = false
        assertTrue(runCatching { repository.flights() }.isFailure)
    }

    @Test
    fun missingOrDeniedDetailsAreEvictedInsteadOfReturnedFromCache() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        repository.flight("one")
        repository.flight("two")
        detailFailure = ApiException(404, "Missing")
        assertTrue(runCatching { repository.flight("one") }.exceptionOrNull() is ApiException)
        online = false
        assertEquals(listOf("two"), repository.flights().items.map { it.id })
        assertTrue(runCatching { repository.flight("one") }.isFailure)
        online = true
        detailFailure = ApiException(403, "Denied")
        assertTrue(runCatching { repository.flight("two") }.exceptionOrNull() is ApiException)
        assertTrue(dao.details(owner.value!!).isEmpty())
        online = false
        assertTrue(repository.flights().items.isEmpty())
    }

    @Test
    fun unauthorizedResponseClearsFlightsEvenAfterTokenStoreRemovedTheOwner() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        repository.flight("one")
        pageLoader = { _, _, _ -> owner.value = null; throw ApiException(401, "Expired") }
        assertTrue(runCatching { repository.flights() }.exceptionOrNull() is ApiException)
        assertFalse(dao.hasAnyCache())
        owner.value = "http://branch/|account"
        online = false
        assertTrue(runCatching { repository.flights() }.isFailure)
    }

    @Test
    fun accountAndApiEnvironmentChangesNeverExposeAnotherFlightSnapshot() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        repository.flight("one")
        online = false
        owner.value = "http://other-api/|account"
        assertTrue(runCatching { repository.flights() }.isFailure)
        assertTrue(runCatching { repository.flight("one") }.isFailure)
        assertEquals(0, repository.syncStatus.first().itemCount)
        owner.value = "http://branch/|different-account"
        assertTrue(runCatching { repository.flights() }.isFailure)
        owner.value = null
        assertTrue(runCatching { repository.flights() }.isFailure)
    }

    @Test
    fun lateFullResponsesCannotRestoreDataAfterSameAccountCleanup() = runBlocking {
        val response = CompletableDeferred<FlightPage>()
        pageLoader = { _, _, _ -> response.await() }
        val repository = repository()
        val pending = launch(start = CoroutineStart.UNDISPATCHED) { repository.refreshCache() }
        assertTrue(repository.isSyncing.value)
        repository.clearLocal()
        response.complete(FlightPage(listOf(item("old")), 1, 100, 1, 1))
        pending.join()
        assertNull(dao.snapshot(owner.value!!)?.lastSuccessUtc)
        assertTrue(dao.details(owner.value!!).isEmpty())
        assertFalse(repository.isSyncing.value)
    }

    @Test
    fun aLateDetailCannotUndoAFullVisibilityRecheck() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        val response = CompletableDeferred<FlightDetail>()
        detailLoader = { response.await() }
        val pending = launch(start = CoroutineStart.UNDISPATCHED) { runCatching { repository.flight("one") } }
        serverItems = emptyList()
        val fullRefresh = launch(start = CoroutineStart.UNDISPATCHED) { repository.refreshCache() }
        response.complete(detail("one"))
        pending.join()
        fullRefresh.join()
        assertTrue(dao.details(owner.value!!).isEmpty())
        assertEquals(0, repository.syncStatus.first().itemCount)
    }

    @Test
    fun aLateOnlineListReturnsTheLatestScopedSnapshotAfterFullSync() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        val stalePage = CompletableDeferred<FlightPage>()
        pageLoader = { page, size, _ ->
            if (size == 20) stalePage.await()
            else FlightPage(emptyList(), page, size, 0, 0)
        }
        val pending = async(start = CoroutineStart.UNDISPATCHED) { repository.flights() }
        repository.refreshCache()
        stalePage.complete(FlightPage(serverItems, 1, 20, 2, 1))

        val current = pending.await()

        assertTrue(current.fromCache)
        assertTrue(current.items.isEmpty())
        assertEquals(0L, current.totalCount)
    }

    @Test
    fun openingAnotherDetailDuringFullSyncIsImmediateAndPreservesTheNewDetail() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        repository.flight("one")
        val firstDetail = CompletableDeferred<FlightDetail>()
        detailLoader = { id -> if (id == "one") firstDetail.await() else detail(id, "newer") }
        val fullRefresh = launch(start = CoroutineStart.UNDISPATCHED) { repository.refreshCache() }
        val interactive = async(start = CoroutineStart.UNDISPATCHED) { repository.flight("two") }
        assertEquals("newer", withTimeout(1_000) { interactive.await() }.flightNumber)
        assertNotNull(dao.detail(owner.value!!, "two"))
        firstDetail.complete(detail("one"))
        fullRefresh.join()
        interactive.join()
        online = false
        assertEquals("newer", repository.flight("two").flightNumber)
        assertEquals(2, dao.details(owner.value!!).size)
    }

    @Test
    fun knownDeniedDetailsStayEvictedWhenALaterDetailRefreshFails() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        repository.flight("one")
        repository.flight("two")
        detailLoader = { id ->
            if (id == "one") throw ApiException(403, "Denied")
            throw IOException("Disconnected")
        }

        repository.refreshCache()

        assertNotNull(repository.syncStatus.first().error)
        online = false
        assertEquals(listOf("two"), repository.flights().items.map { it.id })
        assertTrue(runCatching { repository.flight("one") }.isFailure)
        assertTrue(repository.flight("two").fromCache)
    }

    @Test
    fun failedReadsForAlreadyEmptyCachesDoNotEmitRepeatedReloadEvents() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        var changes = 0
        val observer = launch(start = CoroutineStart.UNDISPATCHED) { repository.cacheChanges.collect { changes++ } }
        listFailure = ApiException(403, "Denied")
        runCatching { repository.flights() }
        kotlinx.coroutines.yield()
        assertEquals(1, changes)
        repeat(3) { runCatching { repository.flights() } }
        detailFailure = ApiException(404, "Missing")
        repeat(3) { runCatching { repository.flight("absent") } }
        kotlinx.coroutines.yield()
        assertEquals(1, changes)
        observer.cancel()
    }

    @Test
    fun missingCustomerLogoDoesNotBlockFirstSyncOrOtherLogosAndCanRecoverLater() = runBlocking {
        val folder = Files.createTempDirectory("missing-flight-logo").toFile()
        val connected = MutableStateFlow(true)
        var missing = true
        val logos = CustomerLogoStore(folder, { id, version ->
            if (id == "customer" && missing) null else CustomerLogoDownload(version!!, id.toByteArray())
        }, owner, { owner.value }, connected, this, Dispatchers.Unconfined)
        logoStore = logos
        try {
            serverItems = listOf(
                item("one").copy(customerId = "customer", customerLogoVersion = "v1"),
                item("two").copy(customerId = "other", customerLogoVersion = "v1"),
            )
            val repository = repository()
            repository.refreshCache()

            val status = repository.syncStatus.first()
            assertNull(status.error)
            assertEquals(clock, status.lastSuccessUtc)
            assertEquals(2, status.itemCount)
            online = false
            connected.value = false
            assertEquals(listOf("one", "two"), repository.flights().items.map { it.id })
            assertTrue(repository.flight("one").fromCache)
            assertNull(logos.load("customer"))
            assertArrayEquals("other".toByteArray(), logos.load("other"))

            missing = false
            online = true
            connected.value = true
            repository.refreshCache()
            connected.value = false
            assertArrayEquals("customer".toByteArray(), logos.load("customer"))
        } finally { folder.deleteRecursively() }
    }

    @Test
    fun listSearchAndUnchangedSyncReuseLogosWhileLostFlightAccessPurgesThem() = runBlocking {
        val folder = Files.createTempDirectory("flight-logos").toFile()
        var reads = 0
        logoStore = CustomerLogoStore(folder, { _, version -> reads++; CustomerLogoDownload(version!!, byteArrayOf(1)) },
            owner, { owner.value }, MutableStateFlow(true), this, Dispatchers.Unconfined)
        try {
            serverItems = listOf(item("one").copy(customerId = "customer", customerLogoVersion = "v1"))
            val repository = repository()
            repository.refreshCache()
            assertArrayEquals(byteArrayOf(1), logoStore!!.load("customer"))
            repository.flights(search = "123")
            repository.refreshCache()
            assertArrayEquals(byteArrayOf(1), logoStore!!.load("customer"))
            assertEquals(1, reads)
            listFailure = ApiException(403, "Denied")
            assertTrue(runCatching { repository.flights() }.isFailure)
            assertFalse(folder.walkTopDown().any { it.isFile })
        } finally { folder.deleteRecursively() }
    }

    @Test
    fun cachedPagesCannotKeepCustomerFilesAfterAFreshCompleteVisibilityRevocation() = runBlocking {
        val folder = Files.createTempDirectory("revoked-flight-logos").toFile()
        logoStore = CustomerLogoStore(folder, { _, version -> CustomerLogoDownload(version!!, byteArrayOf(1)) },
            owner, { owner.value }, MutableStateFlow(true), this, Dispatchers.Unconfined)
        try {
            serverItems = listOf(item("one").copy(customerId = "customer", customerLogoVersion = "v1"))
            val repository = repository()
            repository.refreshCache()
            logoStore!!.load("customer")
            val response = CompletableDeferred<FlightPage>()
            pageLoader = { _, _, _ -> response.await() }
            val refresh = launch(start = CoroutineStart.UNDISPATCHED) { repository.refreshCache() }
            online = false
            assertEquals(1, repository.flights().items.size)
            online = true
            response.complete(FlightPage(emptyList(), page = 1, pageSize = 100))
            refresh.join()
            assertNull(logoStore!!.load("customer"))
            assertFalse(folder.walkTopDown().any { it.extension == "img" })
        } finally { folder.deleteRecursively() }
    }

    @Test fun confirmedDeletionEvictsEveryMembershipAndLateReadsCannotRestoreTheFlight() = runBlocking {
        val sent = mutableListOf<Pair<String, String>>()
        val revoked = mutableListOf<String>()
        val repo = repository(sendDeletion = { id, version -> sent += id to version },
            revokeAdHoc = { _, id -> revoked += "adhoc/$id" }, revokeAdditional = { _, id, _ -> revoked += "additional/$id" })
        detailLoader = { detail(it).copy(approvalStatus = "Approved", hasCancellationSubmission = true, canDelete = true) }
        repo.refreshCache()
        val confirmed = repo.flight("one")
        val response = CompletableDeferred<FlightDetail>()
        detailLoader = { response.await() }
        val late = async(start = CoroutineStart.UNDISPATCHED) { runCatching { repo.flight("one") } }

        repo.deleteFlight(confirmed)
        response.complete(confirmed)
        assertTrue(late.await().isFailure)
        assertEquals(listOf("one" to confirmed.rowVersion), sent)
        assertEquals(setOf("adhoc/one", "additional/one"), revoked.toSet())
        online = false
        assertEquals(listOf("two"), repo.flights().items.map { it.id })
        assertTrue(runCatching { repo.flight("one") }.isFailure)
    }

    @Test fun deletionRequiresALivePermittedFlightAndRechecksPendingWorkAfterAnInProgressSave() = runBlocking {
        val gate = FlightOperationsGate()
        var pending = false
        var sends = 0
        val repo = repository(operationGate = gate, hasPendingWork = { pending }, sendDeletion = { _, _ -> sends++ })
        val target = detail("one").copy(canDelete = true)
        for (invalid in listOf(detail("one"), target.copy(fromCache = true), target.copy(rowVersion = LOCAL_ADHOC_VERSION))) {
            assertTrue(runCatching { repo.deleteFlight(invalid) }.isFailure)
        }
        online = false
        assertTrue(runCatching { repo.deleteFlight(target) }.isFailure)
        online = true
        val commit = CompletableDeferred<Unit>()
        val save = launch(start = CoroutineStart.UNDISPATCHED) { gate.withLock { commit.await(); pending = true } }
        val deletion = async(start = CoroutineStart.UNDISPATCHED) { runCatching { repo.deleteFlight(target) } }
        assertFalse(deletion.isCompleted)
        commit.complete(Unit)
        save.join()
        assertTrue(deletion.await().isFailure)
        assertEquals(0, sends)
    }

    @Test fun lostDeleteResponseKeepsCachedDataAndDoesNotQueueARetry() = runBlocking {
        var requests = 0
        val repo = repository(sendDeletion = { _, _ -> requests++; throw IOException("Lost response") })
        detailLoader = { detail(it).copy(canDelete = true) }
        repo.refreshCache()
        val target = repo.flight("one")
        assertTrue(runCatching { repo.deleteFlight(target) }.exceptionOrNull() is IOException)
        online = false
        assertTrue(repo.flight("one").fromCache)
        online = true
        repo.refreshCache()
        assertEquals(1, requests)
    }

    @Test
    fun invitationsRemainOnlineOnlyAndNeverQueueLocalWrites() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        online = false
        assertTrue(runCatching { repository.invitationOptions("one") }.isFailure)
        assertTrue(runCatching { repository.invite("one", listOf("employee"), "version") }.isFailure)
        assertEquals(0, invitationReads)
        assertEquals(0, invitationWrites)
        online = true
        repository.invitationOptions("one")
        repository.invite("one", listOf("employee"), "version")
        assertEquals(1, invitationReads)
        assertEquals(1, invitationWrites)
    }

    @Test
    fun offlineTabsUseServerMembershipAndKeepAdHocPrecedenceForMixedFlights() = runBlocking {
        serverItems = listOf(
            item("mine"),
            item("per-landing").copy(isMyFlight = false, isPerLanding = true),
            item("ad-hoc").copy(isMyFlight = false, isMyAdHocFlight = true),
            item("mixed").copy(isMyFlight = false, isPerLanding = true, isMyAdHocFlight = true),
        )
        val repository = repository()
        repository.refreshCache()
        assertEquals(listOf<FlightCategory?>(null), categoryReads)
        online = false

        assertEquals(listOf("mine"), repository.flights(FlightCategory.MyFlights).items.map { it.id })
        assertEquals(listOf("per-landing"), repository.flights(FlightCategory.PerLanding).items.map { it.id })
        assertEquals(listOf("ad-hoc", "mixed"), repository.flights(FlightCategory.AdHoc).items.map { it.id })
        assertEquals(4, repository.flights().items.size)
        online = true
        repository.flights(FlightCategory.AdHoc)
        assertEquals(FlightCategory.AdHoc, categoryReads.last())
    }

    @Test
    fun legacyBroadSnapshotAndOrphanDetailsAreNeverUsedOffline() = runBlocking {
        val subject = owner.value!!
        dao.putSnapshot(FlightSnapshotEntity(subject, Json.encodeToString(serverItems), serverItems.size,
            lastSuccessUtc = clock))
        dao.putDetails(listOf(FlightDetailCacheEntity(subject, "one", Json.encodeToString(detail("one")))))
        online = false
        val repository = repository()

        assertNull(repository.syncStatus.first().lastSuccessUtc)
        assertTrue(runCatching { repository.flights() }.isFailure)
        assertTrue(runCatching { repository.flight("one") }.isFailure)
        assertTrue(dao.details(subject).isEmpty())
        assertNull(dao.snapshot(subject)!!.lastSuccessUtc)
        assertFalse(dao.snapshot(subject)!!.payloadJson.startsWith("["))
    }

    @Test
    fun terminalRetentionPrunesSavedRowsAndTheirDetailsAtTheInclusiveBoundary() = runBlocking {
        serverItems = listOf(
            item("long").copy(scheduledArrivalUtc = "2026-11-02T00:00:00Z"),
            item("boundary").copy(scheduledArrivalUtc = "2026-11-03T21:00:00Z",
                scheduledDepartureUtc = "2026-11-03T22:00:00Z"),
        )
        val employee = AssignedEmployee("staff", "Employee", "E1")
        detailLoader = { id ->
            val row = serverItems.first { it.id == id }
            detail(id).copy(scheduledArrivalUtc = row.scheduledArrivalUtc, scheduledDepartureUtc = row.scheduledDepartureUtc,
                departureSubmissions = listOf(com.nags.operations.data.FlightDepartureSubmission(id, employee,
                    requireNotNull(row.scheduledDepartureUtc), employee, isAccepted = true, createdAtUtc = clock)))
        }
        val repository = repository()
        repository.refreshCache()
        repository.flight("boundary")
        online = false
        assertEquals(listOf("long", "boundary"), repository.flights().items.map { it.id })
        clock = "2026-11-04T10:00:00.001Z"

        repository.pruneExpired()

        assertEquals(listOf("long"), repository.flights().items.map { it.id })
        assertNull(dao.detail(owner.value!!, "boundary"))
        assertTrue(runCatching { repository.flight("boundary") }.isFailure)
        assertEquals(1, repository.syncStatus.first().itemCount)
        clock = "2026-11-05T00:00:00Z"
        assertTrue(repository.flights().items.isEmpty())
        assertEquals(0, repository.syncStatus.first().itemCount)
    }

    @Test
    fun liveDetailsRequireCompleteScopedMembershipBeforeTheyCanBeSavedOffline() = runBlocking {
        val repository = repository()
        assertFalse(repository.flight("one").fromCache)
        assertTrue(dao.details(owner.value!!).isEmpty())
        online = false
        assertTrue(runCatching { repository.flight("one") }.isFailure)
        online = true
        repository.refreshCache()
        repository.flight("one")
        online = false
        assertTrue(repository.flight("one").fromCache)
    }

    @Test
    fun missingScopeAndWrongStationResponsesCannotBecomeAnOfflineSnapshot() = runBlocking {
        includeScope = false
        val repository = repository()
        assertTrue(runCatching { repository.flights() }.exceptionOrNull() is IOException)
        repository.refreshCache()
        assertNull(repository.syncStatus.first().lastSuccessUtc)
        includeScope = true
        serverItems = listOf(item("foreign").copy(stationId = "other-station"))
        repository.refreshCache()
        assertNull(repository.syncStatus.first().lastSuccessUtc)
        online = false
        assertTrue(runCatching { repository.flights() }.isFailure)
    }

    @Test
    fun newlyConfirmedStationCannotFallBackToThePreviousStationSnapshot() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        repository.flight("one")
        serverStation = "new-station"
        serverItems = listOf(item("new").copy(stationId = serverStation))

        assertEquals(listOf("new"), repository.flights().items.map { it.id })

        assertTrue(dao.details(owner.value!!).isEmpty())
        online = false
        assertTrue(runCatching { repository.flights() }.isFailure)
        assertTrue(runCatching { repository.flight("one") }.isFailure)
    }

    @Test
    fun pendingFullSnapshotCannotRestoreAPreviouslyConfirmedStation() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        repository.flight("one")
        val oldResponse = scoped(FlightPage(serverItems, 1, 100, 2, 1))
        val delayed = CompletableDeferred<FlightPage>()
        pageLoader = { page, size, _ ->
            if (size == 100) delayed.await()
            else FlightPage(serverItems, page, size, serverItems.size.toLong(), 1)
        }
        val pending = launch(start = CoroutineStart.UNDISPATCHED) { repository.refreshCache() }
        serverStation = "new-station"
        serverItems = listOf(item("new").copy(stationId = serverStation))
        assertEquals(listOf("new"), repository.flights().items.map { it.id })

        delayed.complete(oldResponse)
        pending.join()

        assertNull(repository.syncStatus.first().lastSuccessUtc)
        assertTrue(dao.details(owner.value!!).isEmpty())
        online = false
        assertTrue(runCatching { repository.flights() }.isFailure)
        assertTrue(runCatching { repository.flight("one") }.isFailure)
    }

    @Test
    fun newStationMetadataRevokesOldCacheEvenWhenBackgroundPaginationFails() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        repository.flight("one")
        var changes = 0
        val observer = launch(start = CoroutineStart.UNDISPATCHED) { repository.cacheChanges.collect { changes++ } }
        serverStation = "new-station"
        pageLoader = { page, size, _ ->
            if (page == 2) throw IOException("Disconnected")
            FlightPage(listOf(item("new").copy(stationId = serverStation)), page, size, 2, 2, false, true)
        }

        repository.refreshCache()
        kotlinx.coroutines.yield()

        assertEquals(1, changes)
        assertNull(repository.syncStatus.first().lastSuccessUtc)
        assertTrue(dao.details(owner.value!!).isEmpty())
        online = false
        assertTrue(runCatching { repository.flights() }.isFailure)
        assertTrue(runCatching { repository.flight("one") }.isFailure)
        observer.cancel()
    }

    @Test fun flightResourcesRemainAvailableOfflineAfterResourceOnlyAcknowledgment() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        val flight = repository.flight("one")
        val tool = com.nags.operations.data.FlightTaskResourceRecord("tool", "catalog-tool", "Tool", 1, startUtc = clock)
        val saved = flight.copy(rowVersion = "saved", tools = listOf(tool), canSaveFlightResources = true)
        repository.recordOperationsBatch(saved)
        online = false

        val cached = repository().flight("one")
        assertEquals(saved.tools, cached.tools)
        assertTrue(cached.tasks.isEmpty())
        assertTrue(cached.canEditWorkOrderResources)
        assertEquals("saved", cached.rowVersion)
    }

    @Test fun repeatedServiceAcknowledgmentsRetainWorkAndAuthoritativeCountsOffline() = runBlocking {
        serverItems = listOf(item("one").copy(activeWorkCount = 0, completedWorkCount = 2))
        val repository = repository()
        repository.refreshCache()
        val original = repository.flight("one")
        val service = com.nags.operations.data.FlightServiceRecord("service", "catalog-service", "Maintenance", clock,
            createdByUserId = "actor", createdAtUtc = clock, canEdit = true)
        val saved = com.nags.operations.data.FlightServiceSaved(service, "saved-version", activeWorkCount = 1, completedWorkCount = 2)
        repeat(2) { repository.recordService("one", saved) }
        online = false
        val restarted = repository()
        val cached = restarted.flight("one")
        assertEquals(listOf(service), cached.services)
        assertEquals("saved-version", cached.rowVersion)
        assertEquals(original.scheduledArrivalUtc, cached.scheduledArrivalUtc)
        assertEquals(1, restarted.flights().items.single().activeWorkCount)
        assertEquals(2, restarted.flights().items.single().completedWorkCount)
    }

    @Test fun serviceRemovalAcknowledgmentPreservesOtherRecordsAndReplacesCountsIdempotently() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        repository.flight("one")
        val first = com.nags.operations.data.FlightServiceRecord("first", "catalog", "Maintenance", clock,
            createdByUserId = "actor", createdAtUtc = clock)
        val second = first.copy(id = "second")
        repository.recordService("one", com.nags.operations.data.FlightServiceSaved(first, "first-version", 1, 0))
        repository.recordService("one", com.nags.operations.data.FlightServiceSaved(second, "second-version", 2, 0))
        repeat(2) { repository.recordServiceDeleted("one", com.nags.operations.data.FlightServiceDeleted(first.id, "deleted-version", 1, 0)) }
        online = false
        assertEquals(listOf(second), repository().flight("one").services)
        assertEquals(1, repository().flights().items.first { it.id == "one" }.activeWorkCount)
    }

    @Test fun acknowledgedDepartureIsAvailableOfflineWithoutReplacingPlanningDetails() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        val original = repository.flight("one")
        val employee = com.nags.operations.data.AssignedEmployee("employee", "Employee", "E1")
        val submission = com.nags.operations.data.FlightDepartureSubmission("departure", employee,
            "2026-11-04T11:15:00Z", employee, remarks = "Departed", isAccepted = true, createdAtUtc = clock)
        repository.recordDeparture("one", com.nags.operations.data.FlightDepartureSaved(submission, "saved-version"))
        online = false
        val cached = repository.flight("one")
        assertEquals(listOf(submission), cached.departureSubmissions)
        assertEquals("saved-version", cached.rowVersion)
        assertEquals(original.scheduledArrivalUtc, cached.scheduledArrivalUtc)
        assertEquals(original.scheduledDepartureUtc, cached.scheduledDepartureUtc)
        assertEquals(original.arrivalSubmissions, cached.arrivalSubmissions)
    }

    @Test fun acknowledgedReportsRemainOnOfflineCardsAndRevertsPreserveOtherCancellationReports() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        val planned = repository.flight("one")
        val employee = com.nags.operations.data.AssignedEmployee("staff", "Employee", "E1")
        val arrival = com.nags.operations.data.FlightArrivalSubmission("arrival", employee, clock, "actual-aircraft", "A320", "TAIL",
            receivedByEmployee = employee, isAccepted = false, createdAtUtc = clock)
        val departure = com.nags.operations.data.FlightDepartureSubmission("departure", employee, clock, employee,
            isAccepted = false, createdAtUtc = clock)
        val other = employee.copy(staffMemberId = "other")
        val cancellation = com.nags.operations.data.FlightCancellationSubmission("cancel", other, clock,
            isAccepted = false, createdAtUtc = clock)
        repository.recordArrival("one", com.nags.operations.data.FlightArrivalSaved(arrival, "arrival-version"))
        repository.recordDeparture("one", com.nags.operations.data.FlightDepartureSaved(departure, "departure-version"))
        repository.recordCancellation("one", com.nags.operations.data.FlightCancellationSaved(cancellation, "cancel-version"))
        online = false
        val reads = detailReads.toList()
        val reopened = repository().flights().items.first { it.id == "one" }
        assertEquals(true, reopened.hasArrivalSubmission)
        assertEquals(true, reopened.hasDepartureSubmission)
        assertEquals(true, reopened.hasCancellationSubmission)
        assertEquals(planned.scheduledArrivalUtc, reopened.scheduledArrivalUtc)
        assertEquals(planned.scheduledDepartureUtc, reopened.scheduledDepartureUtc)
        assertEquals(listOf("one", "two"), repository.flights().items.map { it.id })
        assertNull(reopened.aircraftTypeModel) // Actual aircraft does not replace planning.
        assertEquals("A320", reopened.displayAircraftTypeModel)

        repository.recordCancellationReverted("one", com.nags.operations.data.FlightCancellationReverted(listOf(cancellation), "retained-version"))
        assertEquals(true, repository.flights().items.first().hasCancellationSubmission)
        repository.recordCancellationReverted("one", com.nags.operations.data.FlightCancellationReverted(emptyList(), "reverted-version"))
        val reverted = repository().flights().items.first()
        assertEquals(false, reverted.hasCancellationSubmission)
        assertEquals(true, reverted.hasArrivalSubmission)
        assertEquals(true, reverted.hasDepartureSubmission)
        assertEquals(reads, detailReads)
        assertEquals(2, repository.syncStatus.first().itemCount)
    }

    @Test fun correctedArrivalKeepsItsSelectionAndCannotBeOverwrittenByAnOlderListResponse() = runBlocking {
        val employee = com.nags.operations.data.AssignedEmployee("first", "Employee", "E1")
        val first = com.nags.operations.data.FlightArrivalSubmission("first-arrival", employee, clock, "first-type", "A320", "TAIL",
            receivedByEmployee = employee, isAccepted = false, createdAtUtc = "2026-11-04T08:00:00Z")
        val second = first.copy(id = "second-arrival", submittedByEmployee = employee.copy(staffMemberId = "second"),
            aircraftTypeId = "second-type", aircraftTypeModel = "B737", createdAtUtc = "2026-11-04T09:00:00Z")
        serverItems = listOf(item("one").copy(aircraftTypeModel = "E190", hasArrivalSubmission = true, arrivalAircraftTypeModel = "A320"))
        detailLoader = { id -> detail(id).copy(currentStaffMemberId = "viewer", arrivalSubmissions = listOf(first, second)) }
        val repository = repository()
        repository.refreshCache()
        val requested = CompletableDeferred<Unit>()
        val response = CompletableDeferred<FlightPage>()
        pageLoader = { _, _, _ -> requested.complete(Unit); response.await() }
        val pending = async(start = CoroutineStart.UNDISPATCHED) { repository.flights(FlightCategory.MyFlights) }
        requested.await()

        val corrected = first.copy(aircraftTypeId = "corrected-type", aircraftTypeModel = "A321")
        repository.recordArrival("one", com.nags.operations.data.FlightArrivalSaved(corrected, "saved-version"))
        response.complete(FlightPage(serverItems, 1, 20, 1, 1))

        assertEquals("A321", pending.await().items.single().displayAircraftTypeModel)
        online = false
        val reopened = repository().flights().items.single()
        assertEquals("A321", reopened.displayAircraftTypeModel)
        assertEquals("E190", reopened.aircraftTypeModel)
    }

    @Test fun acknowledgedArrivalAndDeparturePreserveCurrentCycleWorkSummaries() = runBlocking {
        serverItems = listOf(item("one").copy(hasOpenReturnToRamp = true, latestReturnToRampSequence = 2,
            activeWorkCount = 1, completedWorkCount = 3))
        val repository = repository()
        repository.refreshCache()
        val employee = com.nags.operations.data.AssignedEmployee("staff", "Employee", "E1")
        val arrival = com.nags.operations.data.FlightArrivalSubmission("arrival", employee, clock, "aircraft", "A320", "TAIL",
            receivedByEmployee = employee, isAccepted = false, createdAtUtc = clock)
        val departure = com.nags.operations.data.FlightDepartureSubmission("departure", employee, clock, employee,
            isAccepted = false, createdAtUtc = clock)
        repository.recordArrival("one", com.nags.operations.data.FlightArrivalSaved(arrival, "arrival-version"))
        repository.recordDeparture("one", com.nags.operations.data.FlightDepartureSaved(departure, "departure-version"))
        online = false

        val cached = repository().flights().items.single()
        assertEquals(true, cached.hasOpenReturnToRamp)
        assertEquals(2, cached.latestReturnToRampSequence)
        assertEquals(1, cached.activeWorkCount)
        assertEquals(3, cached.completedWorkCount)
    }

    @Test fun cancellationCorrectionAndReversionRecomputeTheLatestKnownReportTime() = runBlocking {
        val employee = com.nags.operations.data.AssignedEmployee("staff", "Employee", "E1")
        val original = com.nags.operations.data.FlightCancellationSubmission("mine", employee, "2026-11-04T09:45:00Z",
            isAccepted = false, createdAtUtc = clock)
        val other = original.copy(id = "other", submittedByEmployee = employee.copy(staffMemberId = "other"),
            canceledAtUtc = "2026-11-04T12:30:00+03:00")
        serverItems = listOf(item("one").copy(hasCancellationSubmission = true,
            latestCancellationAtUtc = original.canceledAtUtc))
        detailLoader = { id -> detail(id).copy(cancellationSubmissions = listOf(original, other), hasCancellationSubmission = true) }
        val repository = repository()
        repository.refreshCache()
        repository.flight("one")
        val corrected = original.copy(canceledAtUtc = "2026-11-04T09:10:00Z")
        repository.recordCancellation("one", com.nags.operations.data.FlightCancellationSaved(corrected, "corrected-version"))
        online = false
        assertEquals(other.canceledAtUtc, repository().flights().items.single().latestCancellationAtUtc)

        repository.recordCancellationReverted("one", com.nags.operations.data.FlightCancellationReverted(listOf(corrected), "remaining-version"))
        assertEquals(corrected.canceledAtUtc, repository().flights().items.single().latestCancellationAtUtc)
        repository.recordCancellationReverted("one", com.nags.operations.data.FlightCancellationReverted(emptyList(), "empty-version"))
        assertNull(repository().flights().items.single().latestCancellationAtUtc)
    }

    @Test fun aPartialCancellationAcknowledgementDoesNotInventTheLatestReportTime() = runBlocking {
        serverItems = listOf(item("one").copy(hasCancellationSubmission = true,
            latestCancellationAtUtc = "2026-11-04T09:45:00Z"))
        val repository = repository()
        repository.refreshCache()
        val employee = com.nags.operations.data.AssignedEmployee("staff", "Employee", "E1")
        val correction = com.nags.operations.data.FlightCancellationSubmission("mine", employee, "2026-11-04T09:10:00Z",
            isAccepted = false, createdAtUtc = clock)
        dao.deleteDetails(owner.value!!) // A pre-feature snapshot may still lack complete detail evidence.
        repository.recordCancellation("one", com.nags.operations.data.FlightCancellationSaved(correction, "corrected-version"))
        online = false

        assertEquals(true, repository().flights().items.single().hasCancellationSubmission)
        assertNull(repository().flights().items.single().latestCancellationAtUtc)
    }

    @Test fun legacyCardFlagsUseExistingScopedDetailWithoutOverridingANewerExplicitServerFalse() = runBlocking {
        val employee = com.nags.operations.data.AssignedEmployee("staff", "Employee", "E1")
        val arrival = com.nags.operations.data.FlightArrivalSubmission("arrival", employee, clock, "aircraft", "A320", "TAIL",
            receivedByEmployee = employee, isAccepted = true, createdAtUtc = clock)
        detailLoader = { id -> detail(id).copy(arrivalSubmissions = listOf(arrival)) }
        val repository = repository()
        repository.refreshCache()
        repository.flight("one")
        val snapshot = dao.snapshot(owner.value!!)!!
        val payload = Json.parseToJsonElement(snapshot.payloadJson).jsonObject
        val oldRows = JsonArray(payload.getValue("items").jsonArray.map { row ->
            JsonObject(row.jsonObject - setOf("hasArrivalSubmission", "hasDepartureSubmission", "hasCancellationSubmission",
                "arrivalAircraftTypeModel", "visibilityPolicyVersion"))
        })
        dao.putSnapshot(snapshot.copy(payloadJson = JsonObject(payload + ("items" to oldRows)).toString()))
        val oneDetail = dao.detail(owner.value!!, "one")!!
        dao.deleteDetails(owner.value!!) // Older snapshots only retained previously opened details.
        dao.putDetails(listOf(oneDetail))
        online = false
        val reads = detailReads.toList()
        val legacy = repository.flights().items
        assertEquals(true, legacy.first { it.id == "one" }.hasArrivalSubmission)
        assertEquals("A320", legacy.first { it.id == "one" }.displayAircraftTypeModel)
        assertNull(legacy.first { it.id == "two" }.hasArrivalSubmission)
        assertNull(legacy.first { it.id == "two" }.displayAircraftTypeModel)
        val knownRows = JsonArray(oldRows.map { row ->
            JsonObject(row.jsonObject + mapOf("hasArrivalSubmission" to kotlinx.serialization.json.JsonPrimitive(false),
                "hasDepartureSubmission" to kotlinx.serialization.json.JsonPrimitive(false),
                "hasCancellationSubmission" to kotlinx.serialization.json.JsonPrimitive(false)))
        })
        dao.putSnapshot(snapshot.copy(payloadJson = JsonObject(payload + ("items" to knownRows)).toString()))
        val current = repository.flights().items.first()
        assertEquals(false, current.hasArrivalSubmission)
        assertNull(current.arrivalAircraftTypeModel)
        assertEquals(reads, detailReads)
    }

    @Test fun resolvingEmptyLegacyDetailMetadataDoesNotDiscardNewerPlanningListValues() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        val requested = CompletableDeferred<Unit>()
        val response = CompletableDeferred<FlightPage>()
        pageLoader = { _, _, _ -> requested.complete(Unit); response.await() }
        val pending = async(start = CoroutineStart.UNDISPATCHED) { repository.flights(FlightCategory.MyFlights) }
        requested.await()
        repository.flight("one") // No reports: unknown legacy metadata becomes explicit false.
        response.complete(FlightPage(listOf(item("one", "456")), 1, 20, 1, 1))
        assertEquals("456", pending.await().items.single().flightNumber)
    }

    @Test fun aListReadStartedBeforeAnAcknowledgedReportCannotRestoreItsOldBadgeFlags() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        repository.flight("one")
        val requested = CompletableDeferred<Unit>()
        val response = CompletableDeferred<FlightPage>()
        pageLoader = { _, _, _ -> requested.complete(Unit); response.await() }
        val pending = async(start = CoroutineStart.UNDISPATCHED) { repository.flights(FlightCategory.MyFlights) }
        requested.await()
        val employee = com.nags.operations.data.AssignedEmployee("staff", "Employee", "E1")
        val arrival = com.nags.operations.data.FlightArrivalSubmission("arrival", employee, clock, "aircraft", "A320", "TAIL",
            receivedByEmployee = employee, isAccepted = false, createdAtUtc = clock)
        repository.recordArrival("one", com.nags.operations.data.FlightArrivalSaved(arrival, "saved-version"))
        response.complete(FlightPage(listOf(item("one").copy(hasArrivalSubmission = false)), 1, 20, 1, 1))
        assertEquals(true, pending.await().items.first().hasArrivalSubmission)
        online = false
        assertEquals(true, repository().flights().items.first().hasArrivalSubmission)
    }

    @Test fun aListReadStartedBeforeACancellationTimeCorrectionCannotRestoreItsOldTime() = runBlocking {
        val employee = com.nags.operations.data.AssignedEmployee("staff", "Employee", "E1")
        val original = com.nags.operations.data.FlightCancellationSubmission("cancel", employee, "2026-11-04T09:05:00Z",
            isAccepted = true, createdAtUtc = clock)
        val oldRow = item("one").copy(hasCancellationSubmission = true, latestCancellationAtUtc = original.canceledAtUtc)
        serverItems = listOf(oldRow)
        detailLoader = { id -> detail(id).copy(cancellationSubmissions = listOf(original), hasCancellationSubmission = true) }
        val repository = repository()
        repository.refreshCache()
        repository.flight("one")
        val requested = CompletableDeferred<Unit>()
        val response = CompletableDeferred<FlightPage>()
        pageLoader = { _, _, _ -> requested.complete(Unit); response.await() }
        val pending = async(start = CoroutineStart.UNDISPATCHED) { repository.flights(FlightCategory.MyFlights) }
        requested.await()
        repository.recordCancellation("one", com.nags.operations.data.FlightCancellationSaved(
            original.copy(canceledAtUtc = clock), "corrected-version"))
        response.complete(FlightPage(listOf(oldRow), 1, 20, 1, 1))

        assertEquals(clock, pending.await().items.single().latestCancellationAtUtc)
        online = false
        assertEquals(clock, repository().flights().items.single().latestCancellationAtUtc)
    }

    @Test fun flightSyncCompletesBeforeMediaAndOnlyMissingPreviewsAreRetriedWithoutAnotherRefresh() = runBlocking {
        val repository = repository()
        val signed = FlightReturnToRampRecord("rtr", 1, clock, "staff", "Employee", departedAtUtc = clock,
            hasSignature = true, createdByUserId = "staff", createdAtUtc = clock)
        detailLoader = { id ->
            detailReads += id
            detail(id).copy(returnToRamps = listOf(signed))
        }
        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val requests = mutableListOf<String>()
        val media = FlightMediaSync({ owner.value }, repository::cachedFlight, { flight ->
            requests += flight.id
            started.complete(Unit)
            release.await()
            flight.id != "one"
        }, retryDelayMs = 0)
        prepareOffline = { media.track(it); media.track(it) } // Also present in discovery.

        withTimeout(5_000) {
            coroutineScope {
                media.refresh(this, repository::refreshCache)
                started.await()
                assertFalse(repository.isSyncing.value)
                assertEquals(clock, repository.syncStatus.first().lastSuccessUtc)
                assertNull(repository.syncStatus.first().error)
                assertTrue(repository.cachedFlight("one")!!.returnToRamps.single().hasSignature)
                release.complete(Unit)
            }
        }
        assertEquals(listOf("one", "two", "one"), requests)
        assertEquals(1, pageReads.size)
        assertEquals(listOf("one", "two"), detailReads)
        assertNull(repository.syncStatus.first().error)
    }

    @Test fun mediaRetrySkipsFlightsThatLostAccessAndStopsWhenTheAccountChanges() = runBlocking {
        val signed = FlightReturnToRampRecord("rtr", 1, clock, "staff", "Employee", departedAtUtc = clock,
            hasSignature = true, createdByUserId = "staff", createdAtUtc = clock)
        val flight = detail("one").copy(returnToRamps = listOf(signed))
        for (switchOwner in listOf(false, true)) {
            var eligible: FlightDetail? = flight
            var requests = 0
            val media = FlightMediaSync({ owner.value }, { eligible }, {
                requests++
                if (switchOwner) owner.value = "other" else eligible = null
                false
            }, retryDelayMs = 0)
            coroutineScope { media.refresh(this) { media.track(flight) } }
            assertEquals(1, requests)
        }
    }

    @Test fun failedDetailPreparationKeepsGoodDataAndDoesNotPublishAnIncompleteManifest() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        val before = dao.snapshot(owner.value!!)!!
        serverItems = listOf(item("one"), item("new"))
        detailNumber = "changed"
        clock = "2026-11-04T10:01:00Z"
        val prepared = mutableListOf<String>()
        val read = detailLoader
        detailLoader = { id ->
            prepared += id
            if (id == "new") throw IOException("Detail download interrupted")
            read(id)
        }

        repository.refreshCache()

        val after = dao.snapshot(owner.value!!)!!
        assertEquals(listOf("one", "new"), prepared)
        assertEquals(before.lastSuccessUtc, after.lastSuccessUtc)
        assertEquals(clock, after.lastAttemptUtc)
        assertTrue(after.error!!.contains("incomplete"))
        online = false
        // A complete manifest revoked missing membership even though a later detail read failed.
        assertEquals(listOf("one"), repository().flights().items.map { it.id })
        assertEquals("123", repository().flight("one").flightNumber)
        assertTrue(runCatching { repository().flight("two") }.isFailure)
        assertTrue(runCatching { repository().flight("new") }.isFailure)
        online = true
        detailLoader = read
        repository.refreshCache()
        online = false
        assertEquals("changed", repository().flight("new").flightNumber)
        assertNull(repository.syncStatus.first().error)
    }

    @Test fun canceledPreparationIsIncompleteAndRetainsThePreviousSuccessfulSnapshot() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        val before = dao.snapshot(owner.value!!)!!
        val started = CompletableDeferred<Unit>()
        prepareOffline = { started.complete(Unit); CompletableDeferred<Unit>().await() }
        clock = "2026-11-04T10:01:00Z"
        val interrupted = launch(start = CoroutineStart.UNDISPATCHED) { repository.refreshCache() }
        started.await()
        interrupted.cancel()
        interrupted.join()

        assertEquals(before.lastSuccessUtc, repository.syncStatus.first().lastSuccessUtc)
        assertNotNull(repository.syncStatus.first().error)
        assertFalse(repository.isSyncing.value)
        online = false
        assertEquals("123", repository().flight("two").flightNumber)
    }

    @Test fun sessionCleanupDuringPreparationCannotPublishNeverOpenedDetails() = runBlocking {
        val repository = repository()
        val started = CompletableDeferred<Unit>()
        val response = CompletableDeferred<Unit>()
        prepareOffline = { started.complete(Unit); response.await() }
        val inFlight = launch(start = CoroutineStart.UNDISPATCHED) { repository.refreshCache() }
        started.await()
        repository.clearLocal()
        response.complete(Unit)
        inFlight.join()

        assertNull(dao.snapshot(owner.value!!)?.lastSuccessUtc)
        assertTrue(dao.details(owner.value!!).isEmpty())
        online = false
        assertTrue(runCatching { repository().flight("one") }.isFailure)
    }

    @Test fun validatedExistingOfflineScopeRemainsStationAuthorityAfterAnAdditiveDatabaseUpgrade() = runBlocking {
        repository().refreshCache()
        online = false
        assertEquals("station", repository().trustedCachedStation())
        assertTrue(repository().flight("one").fromCache)
        val original = dao.snapshot(owner.value!!)!!
        dao.putSnapshot(original.copy(permissionDenied = true))
        assertNull(repository().trustedCachedStation())
        dao.putSnapshot(original.copy(payloadJson = "{\"version\":0,\"items\":[]}"))
        assertNull(repository().trustedCachedStation())
        dao.putSnapshot(original)
        owner.value = "http://other-api/|account"
        assertNull(repository().trustedCachedStation())
    }

    @Test fun aLateExternalSourceCannotRestoreThePreviouslyConfirmedStation() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        val old = checkNotNull(repository.beginExternalScopeRead())
        val oldPage = scoped(FlightPage(serverItems, 1, 20, 2, 1))
        serverStation = "new-station"
        val current = scoped(FlightPage(emptyList(), 1, 20, 0, 0))
        repository.confirmExternalPage(current, repository.beginExternalScopeRead())
        assertTrue(runCatching { repository.confirmExternalPage(oldPage, old) }.isFailure)
        assertEquals(serverStation, repository.trustedCachedStation())
        online = false
        assertTrue(runCatching { repository.flight("one") }.isFailure)
    }

    @Test fun blockedFullDetailPreparationDoesNotBlockAnUncachedFreshReadOrWriteAcknowledgment() = runBlocking {
        var current = detail("one")
        detailLoader = { id -> if (id == "one") current else detail(id) }
        val failures = mutableListOf<Exception>()
        val repository = repository(onPreparationFailure = { failures += it })
        repository.refreshCache()
        val before = repository.syncStatus.first().lastSuccessUtc
        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var blocked = false
        prepareOffline = { if (!blocked) { blocked = true; started.complete(Unit); release.await() } }
        clock = "2026-11-04T10:01:00Z"
        val sync = launch(start = CoroutineStart.UNDISPATCHED) { repository.refreshCache() }
        started.await()
        val fresh = withTimeout(1_000) { repository.flight("uncached") }
        assertEquals("uncached", fresh.id)
        assertFalse(fresh.fromCache)
        assertNull(dao.detail(owner.value!!, "uncached")) // A live read is not new offline membership.
        current = current.copy(rowVersion = "ack-version")
        withTimeout(1_000) { repository.recordOperationsBatch(current) }
        assertEquals("ack-version", Json.decodeFromString<FlightDetail>(dao.detail(owner.value!!, "one")!!.payloadJson).rowVersion)
        assertEquals(before, repository.syncStatus.first().lastSuccessUtc)
        release.complete(Unit)
        withTimeout(2_000) { sync.join() }
        assertTrue(failures.isNotEmpty())
        online = false
        assertEquals("ack-version", repository.flight("one").rowVersion)
        assertNull(repository.syncStatus.first().error)
    }

    @Test fun preparationReadsAheadWithBoundedRequestsWhileProcessingDetails() = runBlocking {
        withTimeout(5_000) {
            val ids = (1..5).map { "flight-$it" }
            serverItems = ids.map { item(it) }
            val requested = Channel<String>(Channel.UNLIMITED)
            val responses = ids.associateWith { CompletableDeferred<FlightDetail>() }
            val preparationStarted = CompletableDeferred<Unit>()
            val preparationFinished = CompletableDeferred<Unit>()
            val prepared = mutableListOf<String>()
            detailLoader = { id -> requested.send(id); responses.getValue(id).await() }
            prepareOffline = { detail ->
                prepared += detail.id
                if (detail.id == ids.first()) {
                    preparationStarted.complete(Unit)
                    preparationFinished.await()
                }
            }
            val repository = repository()
            val sync = launch { repository.refreshCache() }

            assertEquals(ids.take(3), List(3) { requested.receive() })
            assertTrue(requested.tryReceive().isFailure)
            responses.getValue(ids.first()).complete(detail(ids.first()))
            preparationStarted.await()
            assertEquals(ids[3], requested.receive())
            assertTrue(requested.tryReceive().isFailure)
            assertEquals(listOf(ids.first()), prepared)
            assertNull(repository.syncStatus.first().lastSuccessUtc)

            responses.forEach { (id, response) -> response.complete(detail(id)) }
            preparationFinished.complete(Unit)
            sync.join()
            assertEquals(ids, prepared)
            assertNotNull(repository.syncStatus.first().lastSuccessUtc)
            online = false
            for (id in ids) assertTrue(repository.flight(id).fromCache)
        }
    }

    @Test fun largeRegisterUsesBoundedBatchReadsAndKeepsEveryEligibleDetailOffline() = runBlocking {
        val ids = (1..154).map { "flight-$it" }
        val deniedId = ids[23]
        serverItems = ids.map { item(it) }
        val batches = mutableListOf<List<String>>()
        val prepared = mutableListOf<String>()
        prepareOffline = { prepared += it.id }
        val repository = repository(fetchFlightBatch = { batch ->
            batches += batch
            FlightDetailsBatch(batch.filterNot { it == deniedId }.map { detail(it) }, batch.filter { it == deniedId })
        })

        repository.refreshCache()

        assertEquals(ids.chunked(20), batches)
        assertTrue(detailReads.isEmpty())
        assertEquals(ids.filterNot { it == deniedId }, prepared)
        assertEquals(153, repository.syncStatus.first().itemCount)
        assertNull(repository.syncStatus.first().error)
        online = false
        assertTrue(repository.flight(ids.last()).fromCache)
        assertNull(repository.cachedFlight(deniedId))
    }

    @Test fun malformedBatchLeavesThePreviousOfflineCacheAndSuccessTimeIntact() = runBlocking {
        var malformed = false
        val repository = repository(fetchFlightBatch = { batch ->
            if (malformed) FlightDetailsBatch(listOf(detail(batch.first())), listOf(batch.first()))
            else FlightDetailsBatch(batch.map { detail(it) }, emptyList())
        })
        repository.refreshCache()
        val successfulAt = repository.syncStatus.first().lastSuccessUtc
        malformed = true
        clock = "2026-11-04T10:01:00Z"
        repository.refreshCache()

        val status = repository.syncStatus.first()
        assertNotNull(successfulAt)
        assertEquals(successfulAt, status.lastSuccessUtc)
        assertNotNull(status.error)
        assertTrue(detailReads.isEmpty())
        online = false
        assertTrue(repository.flight("one").fromCache)
        assertTrue(repository.flight("two").fromCache)
    }

    @Test fun missingBatchRouteFallsBackToIndividualDetailReadsForTheWholeRegister() = runBlocking {
        val ids = (1..24).map { "flight-$it" }
        serverItems = ids.map { item(it) }
        val batches = mutableListOf<List<String>>()
        val repository = repository(fetchFlightBatch = { ids -> batches += ids; null })
        repository.refreshCache()

        assertEquals(listOf(ids.take(20)), batches)
        assertEquals(ids, detailReads)
        assertEquals(24, repository.syncStatus.first().itemCount)
        assertNull(repository.syncStatus.first().error)
    }

    @Test fun olderPreparationDenialCannotRevokeANewerConfirmedUnchangedDetail() = runBlocking {
        withTimeout(5_000) {
            serverItems = listOf(item("one"))
            val repository = repository()
            val unchanged = detail("one")
            detailLoader = { unchanged }
            repository.refreshCache()
            val originalSuccess = repository.syncStatus.first().lastSuccessUtc
            val oldRequestStarted = CompletableDeferred<Unit>()
            val oldResponse = CompletableDeferred<FlightDetail>()
            var firstRead = true
            detailLoader = {
                if (firstRead) {
                    firstRead = false
                    oldRequestStarted.complete(Unit)
                    oldResponse.await()
                } else unchanged
            }
            clock = "2026-11-04T10:01:00Z"
            val sync = launch { repository.refreshCache() }
            oldRequestStarted.await()
            assertEquals(unchanged, repository.flight("one"))
            oldResponse.completeExceptionally(ApiException(403, "Old denial"))
            sync.join()

            val status = repository.syncStatus.first()
            assertNotEquals(originalSuccess, status.lastSuccessUtc)
            assertNull(status.error)
            online = false
            assertEquals(unchanged.copy(fromCache = true), repository.flight("one"))
        }
    }

    @Test fun newerPreparationDenialReportsAccessLossToAnOlderInteractiveRead() = runBlocking {
        withTimeout(5_000) {
            serverItems = listOf(item("one"))
            val repository = repository()
            repository.refreshCache()
            val started = CompletableDeferred<Unit>()
            val response = CompletableDeferred<FlightDetail>()
            var firstRead = true
            detailLoader = {
                if (!firstRead) throw ApiException(404, "Flight access was removed")
                firstRead = false
                started.complete(Unit)
                response.await()
            }
            val pending = async { runCatching { repository.flight("one") } }
            started.await()
            repository.refreshCache()
            response.complete(detail("one"))

            val error = pending.await().exceptionOrNull() as? ApiException
            assertEquals(404, error?.statusCode)
            assertNull(repository.cachedFlight("one"))
        }
    }

    @Test fun olderDetailSuccessOrDenialCannotUndoAnArrivalCorrectionWithUnchangedBadgeFlags() = runBlocking {
        val employee = AssignedEmployee("staff", "Employee", "E1")
        val original = com.nags.operations.data.FlightArrivalSubmission("arrival", employee, clock, "aircraft", "A320", "OLD",
            receivedByEmployee = employee, isAccepted = false, createdAtUtc = clock)
        serverItems = listOf(item("one").copy(hasArrivalSubmission = true))
        detailLoader = { detail(it).copy(arrivalSubmissions = listOf(original)) }
        val repository = repository()
        repository.refreshCache()
        for (deny in listOf(false, true)) {
            val response = CompletableDeferred<FlightDetail>()
            detailLoader = { response.await() }
            val get = async(start = CoroutineStart.UNDISPATCHED) { repository.flight("one") }
            val corrected = original.copy(aircraftTailNumber = if (deny) "TAIL-B" else "TAIL-A", remarks = "Changed remarks")
            repository.recordArrival("one", com.nags.operations.data.FlightArrivalSaved(corrected, "corrected-$deny"))
            if (deny) response.completeExceptionally(ApiException(403, "Old denial"))
            else response.complete(detail("one").copy(arrivalSubmissions = listOf(original)))
            val resolved = withTimeout(1_000) { get.await() }
            assertEquals("corrected-$deny", resolved.rowVersion)
            assertEquals(corrected.aircraftTailNumber, resolved.arrivalSubmissions.single().aircraftTailNumber)
            assertEquals(true, repository.flights().items.single().hasArrivalSubmission)
        }
    }

    @Test fun merelyStartingANewerGetCannotSuppressAnAuthoritativeOlderDenial() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        val older = CompletableDeferred<FlightDetail>()
        val newer = CompletableDeferred<FlightDetail>()
        var reads = 0
        detailLoader = { if (++reads == 1) older.await() else newer.await() }
        val oldGet = async(start = CoroutineStart.UNDISPATCHED) { runCatching { repository.flight("one") } }
        val newGet = async(start = CoroutineStart.UNDISPATCHED) { runCatching { repository.flight("one") } }
        older.completeExceptionally(ApiException(403, "Authoritative access loss"))
        assertTrue(oldGet.await().isFailure)
        assertNull(dao.detail(owner.value!!, "one"))
        newer.complete(detail("one"))
        assertTrue(newGet.await().isFailure) // It began before the confirmed access loss.
        online = false
        assertTrue(runCatching { repository.flight("one") }.isFailure)
        assertFalse(repository.flights().items.any { it.id == "one" })
    }

    @Test fun aNewerDetailResponseWinsEvenWhenAnOlderHttpReadFinishesLast() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        val first = CompletableDeferred<FlightDetail>()
        val second = CompletableDeferred<FlightDetail>()
        var reads = 0
        detailLoader = { if (++reads == 1) first.await() else second.await() }
        val oldRead = async(start = CoroutineStart.UNDISPATCHED) { repository.flight("one") }
        val newRead = async(start = CoroutineStart.UNDISPATCHED) { repository.flight("one") }
        second.complete(detail("one").copy(rowVersion = "newer", customerName = "Current name"))
        assertEquals("newer", newRead.await().rowVersion)
        first.complete(detail("one").copy(rowVersion = "older", customerName = "Old name"))
        assertEquals("newer", oldRead.await().rowVersion)
        online = false
        assertEquals("Current name", repository.flight("one").customerName)
    }

    @Test fun anOldFullDetailCannotReplaceANewerAckOrClaimItsUnpreparedGraphIsReady() = runBlocking {
        val employee = AssignedEmployee("staff", "Employee", "E1")
        val original = com.nags.operations.data.FlightArrivalSubmission("arrival", employee, clock, "aircraft", "A320", "OLD",
            receivedByEmployee = employee, isAccepted = false, createdAtUtc = clock)
        var current = detail("one").copy(arrivalSubmissions = listOf(original))
        serverItems = listOf(item("one").copy(hasArrivalSubmission = true))
        detailLoader = { current }
        val repository = repository()
        repository.refreshCache()
        val before = repository.syncStatus.first().lastSuccessUtc
        val response = CompletableDeferred<FlightDetail>()
        val started = CompletableDeferred<Unit>()
        var first = true
        detailLoader = { if (first) { first = false; started.complete(Unit); response.await() } else current }
        clock = "2026-11-04T10:01:00Z"
        val sync = launch(start = CoroutineStart.UNDISPATCHED) { repository.refreshCache() }
        started.await()
        val corrected = original.copy(aircraftTailNumber = "NEW", remarks = "Newest saved remarks")
        current = current.copy(rowVersion = "ack", arrivalSubmissions = listOf(corrected))
        repository.recordArrival("one", com.nags.operations.data.FlightArrivalSaved(corrected, "ack"))
        prepareOffline = { if (it.rowVersion == "ack") throw IOException("New flight details are not ready") }
        response.complete(detail("one").copy(arrivalSubmissions = listOf(original)))
        withTimeout(2_000) { sync.join() }
        assertEquals(before, repository.syncStatus.first().lastSuccessUtc)
        assertNotNull(repository.syncStatus.first().error)
        online = false
        assertEquals("NEW", repository.flight("one").arrivalSubmissions.single().aircraftTailNumber)
        assertEquals("ack", repository.flight("one").rowVersion)
    }

    @Test fun repeatedRefreshHintsCoalesceInsteadOfQueueingAHundredFullPreparations() = runBlocking {
        val repository = repository()
        repository.refreshCache()
        val pagesBefore = pageReads.size
        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var blocked = false
        prepareOffline = { if (!blocked) { blocked = true; started.complete(Unit); release.await() } }
        val sync = launch(start = CoroutineStart.UNDISPATCHED) { repository.refreshCache() }
        started.await()
        withTimeout(1_000) { repeat(100) { repository.refreshCache() } }
        assertEquals(pagesBefore + 1, pageReads.size)
        release.complete(Unit)
        withTimeout(2_000) { sync.join() }
        assertEquals(pagesBefore + 2, pageReads.size)
        assertNull(repository.syncStatus.first().error)
    }

    @Test fun planningAckRefreshesOfflineCardAndAnOlderListCannotRestoreItsOldIdentity() = runBlocking {
        serverItems = listOf(item("one").copy(isMyFlight = false, isMyAdHocFlight = true, isAdHocFlight = true))
        detailLoader = { detail(it).copy(isAdHocFlight = true) }
        val repository = repository()
        repository.refreshCache()
        val response = CompletableDeferred<FlightPage>()
        pageLoader = { _, _, _ -> response.await() }
        val oldList = async(start = CoroutineStart.UNDISPATCHED) { repository.flights(FlightCategory.AdHoc) }
        val updated = detail("one", "AD-NEW").copy(isAdHocFlight = true, customerName = "New customer",
            scheduledArrivalUtc = "2026-11-04T10:15:00Z", scheduledDepartureUtc = "2026-11-04T11:15:00Z", rowVersion = "planning-ack")
        repository.recordPlanningAcknowledged(updated)
        response.complete(FlightPage(serverItems, 1, 20, 1, 1))
        assertEquals("AD-NEW", oldList.await().items.single().flightNumber)
        online = false
        val card = repository.flights(FlightCategory.AdHoc).items.single()
        assertEquals("New customer", card.customerName)
        assertEquals(updated.scheduledArrivalUtc, card.scheduledArrivalUtc)
        assertEquals("planning-ack", repository.flight("one").rowVersion)
    }

    @Test fun aMaterializedCreationIsNeverRevokedByAManifestThatStartedWhileItWasLocal() = runBlocking {
        var fallback = detail("created").copy(isAdHocFlight = true, rowVersion = "local")
        var revoked = false
        val observedSets = mutableListOf<Set<String>>()
        val repository = repository(localAdHocFlights = { if (revoked) emptyList() else listOf(fallback) },
            unmaterializedAdHoc = { fallback.rowVersion == "local" },
            recordAdHoc = { fallback = it }, reconcileAdHoc = { ids, _, observed ->
                observedSets += observed
                if (fallback.rowVersion != "local" && fallback.id !in ids && fallback.id in observed) revoked = true
            })
        val response = CompletableDeferred<FlightPage>()
        val started = CompletableDeferred<Unit>()
        var first = true
        pageLoader = { page, size, _ ->
            if (first) { first = false; started.complete(Unit); response.await() }
            else FlightPage(listOf(item("created").copy(isMyFlight = false, isMyAdHocFlight = true, isAdHocFlight = true)), page, size, 1, 1)
        }
        detailLoader = { fallback }
        val sync = launch(start = CoroutineStart.UNDISPATCHED) { repository.refreshCache() }
        started.await()
        // Models the gap between durable creation ACK and its normal-cache notification hook.
        fallback = fallback.copy(rowVersion = "created-ack")
        response.complete(FlightPage(emptyList(), 1, 100, 0, 0))
        withTimeout(2_000) { sync.join() }
        assertFalse(revoked)
        assertFalse("created" in observedSets.first())
        assertTrue(observedSets.any { "created" in it })
        online = false
        assertEquals("created-ack", repository.flight("created").rowVersion)
    }

    @Test fun oldOnGroundFlightsSurviveFullSyncOfflinePruningAndDetailReads() = runBlocking {
        val employee = AssignedEmployee("staff", "Employee", "E1")
        val ground = detail("one").copy(scheduledArrivalUtc = "2026-10-01T10:00:00Z", scheduledDepartureUtc = "2026-10-01T11:00:00Z",
            arrivalSubmissions = listOf(com.nags.operations.data.FlightArrivalSubmission("arrival", employee, "2026-10-01T10:00:00Z",
                "aircraft", "A320", "TAIL", receivedByEmployee = employee, isAccepted = true, createdAtUtc = clock)))
        serverItems = listOf(item("one").copy(scheduledArrivalUtc = ground.scheduledArrivalUtc,
            scheduledDepartureUtc = ground.scheduledDepartureUtc).withVisibilityReports(ground))
        detailLoader = { ground }
        val repository = repository()
        repository.refreshCache()
        online = false
        clock = "2026-12-01T10:00:00Z"
        repository.pruneExpired()
        assertEquals(listOf("one"), repository.flights().items.map { it.id })
        assertTrue(repository.flight("one").fromCache)
        assertEquals(1, repository.syncStatus.first().itemCount)
    }

    @Test fun fullSyncDropsAutoClosedPerLandingFlightFromOfflineListAndDetails() = runBlocking {
        val overdue = detail("overdue").copy(isPerLanding = true,
            scheduledArrivalUtc = "2026-11-03T06:00:00Z", scheduledDepartureUtc = "2026-11-03T07:00:00Z")
        val overdueRow = item(overdue.id).copy(isPerLanding = true, isMyFlight = false,
            scheduledArrivalUtc = overdue.scheduledArrivalUtc, scheduledDepartureUtc = overdue.scheduledDepartureUtc)
            .withVisibilityReports(overdue)
        val employee = AssignedEmployee("staff", "Employee", "E1")
        val approved = detail("approved").copy(isPerLanding = true, approvalStatus = "Approved",
            departureSubmissions = listOf(com.nags.operations.data.FlightDepartureSubmission("departure", employee, clock,
                employee, isAccepted = true, createdAtUtc = clock)))
        val approvedRow = item(approved.id).copy(isPerLanding = true, isMyFlight = false).withVisibilityReports(approved)
        serverItems = listOf(overdueRow, approvedRow)
        detailLoader = { id -> if (id == overdue.id) overdue else approved }
        val repository = repository()
        repository.refreshCache()
        online = false
        assertEquals(listOf(overdue.id, approved.id), repository.flights(FlightCategory.PerLanding).items.map { it.id })
        assertTrue(repository.flight(overdue.id).fromCache)

        online = true
        serverItems = listOf(approvedRow)
        clock = "2026-11-04T10:01:00Z"
        repository.refreshCache()
        online = false
        assertEquals(listOf(approved.id), repository.flights(FlightCategory.PerLanding).items.map { it.id })
        assertNull(repository.cachedFlight(overdue.id))
        assertNull(dao.detail(owner.value!!, overdue.id))
        assertTrue(repository.flight(approved.id).isApprovalLocked)
        assertNull(repository.syncStatus.first().error)
    }

    @Test fun correctingDepartureToAnEarlierTimeRecomputesActualRetentionFromCompleteDetail() = runBlocking {
        val employee = AssignedEmployee("staff", "Employee", "E1")
        val original = com.nags.operations.data.FlightDepartureSubmission("departure", employee, clock,
            employee, isAccepted = true, createdAtUtc = clock)
        serverItems = listOf(item("one").withVisibilityReports(detail("one").copy(departureSubmissions = listOf(original))))
        detailLoader = { detail(it).copy(departureSubmissions = listOf(original)) }
        val repository = repository()
        repository.refreshCache()
        repository.recordDeparture("one", com.nags.operations.data.FlightDepartureSaved(
            original.copy(atd = "2026-11-03T23:00:00Z"), "new-version"))
        online = false
        assertEquals("2026-11-03T23:00:00Z", repository.flights().items.first { it.id == "one" }.latestDepartureAtUtc)
        clock = "2026-11-04T11:00:00.000000001Z"
        repository.pruneExpired()
        assertFalse(repository.flights().items.any { it.id == "one" })
        assertTrue(runCatching { repository.flight("one") }.isFailure)
    }

    private fun scoped(page: FlightPage): FlightPage {
        if (page.stationId != null) return page
        val at = Instant.parse(clock)
        return page.copy(stationId = serverStation, asOfUtc = clock,
            windowStartUtc = at.minusSeconds(12 * 60 * 60).toString(),
            windowEndUtc = at.plusSeconds(12 * 60 * 60).toString())
    }

    private fun item(id: String, number: String = "123") = FlightListItem(
        id, number, "XY", "Airline", "AAA", "Scheduled", "2026-11-04T10:00:00Z", "2026-11-04T11:00:00Z", false,
        stationId = "station", isMyFlight = true, stationTimeZoneId = "Asia/Riyadh",
    )
    private fun detail(id: String, number: String = "123") = FlightDetail(
        id, number, "customer", "XY", "Airline", serverStation, "AAA", "Station", "operation", "Scheduled",
        scheduledArrivalUtc = "2026-11-04T10:00:00Z", scheduledDepartureUtc = "2026-11-04T11:00:00Z",
        isPerLanding = false, createdAtUtc = "2026-11-03T10:00:00Z", rowVersion = "version", stationTimeZoneId = "Asia/Riyadh",
    )
}

private class MemoryFlightCacheDao : FlightCacheDao {
    private val snapshots = MutableStateFlow<Map<String, FlightSnapshotEntity>>(emptyMap())
    private val details = mutableMapOf<Pair<String, String>, FlightDetailCacheEntity>()
    override fun observe(ownerSubject: String): Flow<FlightSnapshotEntity?> = snapshots.map { it[ownerSubject] }
    var beforeSnapshotRead: suspend () -> Unit = {}
    override suspend fun snapshot(ownerSubject: String): FlightSnapshotEntity? {
        beforeSnapshotRead()
        return snapshots.value[ownerSubject]
    }
    override suspend fun details(ownerSubject: String) = details.values.filter { it.ownerSubject == ownerSubject }
    override suspend fun detail(ownerSubject: String, flightId: String) = details[ownerSubject to flightId]
    override suspend fun putSnapshot(snapshot: FlightSnapshotEntity) {
        snapshots.value = snapshots.value + (snapshot.ownerSubject to snapshot)
    }
    override suspend fun putDetails(details: List<FlightDetailCacheEntity>) {
        details.forEach { this.details[it.ownerSubject to it.flightId] = it }
    }
    override suspend fun deleteDetails(ownerSubject: String) {
        details.keys.removeAll { it.first == ownerSubject }
    }
    override suspend fun hasAnyCache() = snapshots.value.isNotEmpty() || details.isNotEmpty()
    override suspend fun deleteSnapshots() { snapshots.value = emptyMap() }
    override suspend fun deleteAllDetails() { details.clear() }
}
