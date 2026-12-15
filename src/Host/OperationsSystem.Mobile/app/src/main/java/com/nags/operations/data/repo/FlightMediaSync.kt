package com.nags.operations.data.repo

import com.nags.operations.data.ApiException
import com.nags.operations.data.FlightDetail
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch

/** The scheduler serializes refreshes. Only flight IDs survive the metadata pass. */
internal class FlightMediaSync(
    private val currentOwner: suspend () -> String?,
    private val cachedFlight: suspend (String) -> FlightDetail?,
    private val prefetch: suspend (FlightDetail) -> Boolean,
    private val retryDelayMs: Long = 30_000L,
) {
    private val candidates = mutableSetOf<String>()
    private var downloads: Job? = null

    fun track(flight: FlightDetail) {
        if (flight.services.any { it.attachments.isNotEmpty() } ||
            flight.tasks.any { it.attachments.isNotEmpty() } ||
            flight.departureSubmissions.any { it.hasSignature } ||
            flight.returnToRamps.any { ramp ->
                (ramp.departedAtUtc != null && ramp.hasSignature) ||
                    ramp.services.any { it.attachments.isNotEmpty() } ||
                    ramp.tasks.any { it.attachments.isNotEmpty() }
            }) candidates += flight.id
    }

    suspend fun refresh(session: CoroutineScope, refreshFlights: suspend () -> Unit) {
        val owner = currentOwner() ?: return
        candidates.clear()
        val ids = try {
            refreshFlights()
            candidates.toList()
        } finally {
            candidates.clear()
        }
        downloads?.cancelAndJoin()
        if (ids.isEmpty()) return
        // A reconnect or logout cancels this child with the scheduler's signed-in session.
        downloads = session.launch {
            try {
                val missing = ids.filterNot { prepare(owner, it) }
                if (missing.isNotEmpty()) {
                    delay(retryDelayMs)
                    for (id in missing) prepare(owner, id)
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                // Stop on access changes or cache read failures. The next refresh rechecks eligibility.
            }
        }
    }

    private suspend fun prepare(owner: String, id: String): Boolean {
        currentCoroutineContext().ensureActive()
        check(currentOwner() == owner)
        // Re-read membership and versions for every pass, including the delayed retry.
        val flight = cachedFlight(id) ?: return true
        check(currentOwner() == owner)
        return prefetch(flight)
    }
}

/** A failed file must not skip its siblings. Access loss and cancellation end the media pass. */
internal suspend fun cacheFlightMedia(load: suspend () -> Any?): Boolean = try {
    load() != null
} catch (cancelled: CancellationException) {
    throw cancelled
} catch (error: ApiException) {
    if (error.statusCode == 401 || error.statusCode == 403) throw error
    false
} catch (_: Exception) {
    false
}
