package com.nags.operations.ui.flights

import com.nags.operations.data.ApiException
import com.nags.operations.data.FlightCategory
import com.nags.operations.data.FlightDiscoverySource
import com.nags.operations.data.FlightListItem
import com.nags.operations.data.FlightPage
import com.nags.operations.data.parseFlightInstant
import com.nags.operations.data.repo.DiscoveryFlightsRepository
import com.nags.operations.data.repo.FlightsRepository
import java.io.IOException
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

enum class FlightFeed { Me, Station, NonFlights, History }

internal val FlightListItem.feedCategory: FlightCategory
    get() = when {
        !isFlight -> FlightCategory.NonFlights
        isAdHocFlight || isMyAdHocFlight -> FlightCategory.AdHoc
        isPerLanding -> FlightCategory.PerLanding
        else -> FlightCategory.MyFlights
    }

internal fun FlightListItem.assignedToMe() = feedCategory == FlightCategory.MyFlights && isMyFlight

internal fun FlightListItem.createdByMe(subject: String?): Boolean =
    (feedCategory == FlightCategory.AdHoc || !isFlight) &&
        !subject.isNullOrBlank() && createdByUserId.equals(subject, true)

internal fun FlightFeed.merge(
    register: List<FlightListItem>,
    station: List<FlightListItem>,
    owner: String,
): List<FlightListItem> = (register + station).distinctBy { it.id }
    .filter { this != FlightFeed.Me || it.assignedToMe() || it.createdByMe(owner) }
    .sortedByDescending { flight ->
        val time = if (this == FlightFeed.History) flight.lastInteractionAtUtc else flight.scheduledArrivalUtc
        time?.let { runCatching { parseFlightInstant(it) }.getOrNull() }
            ?: flight.scheduledLocalDate?.let {
                runCatching { LocalDate.parse(it).atStartOfDay(ZoneId.of(flight.stationTimeZoneId)).toInstant() }.getOrNull()
            } ?: Instant.MIN
    }

/**
 * Read complete, authorized indexes for local searching and accurate filter counts. The regular
 * discovery membership stays separate from the account's assignment manifest in storage.
 */
internal class FlightFeedReader(
    private val feed: FlightFeed,
    private val register: FlightsRepository,
    private val discovery: DiscoveryFlightsRepository,
    private val account: suspend () -> String?,
) {
    suspend fun read(cached: Boolean): FlightPage? = withContext(Dispatchers.Default) {
        val owner = account() ?: return@withContext null
        suspend fun discovered(source: FlightDiscoverySource) = readPages { page ->
            if (cached) discovery.cachedPage(source, "", page, 100)
            else discovery.page(source, "", page, 100)
        }
        val primary = when (feed) {
            FlightFeed.History -> discovered(FlightDiscoverySource.History)
            FlightFeed.NonFlights -> readPages { page ->
                if (cached) register.cachedFlights(FlightCategory.NonFlights, page, 100, null)
                else register.flights(FlightCategory.NonFlights, page, 100)
            }
            else -> readPages { page ->
                if (cached) register.cachedFlights(null, page, 100, null)
                else register.flights(page, 100)
            }
        }
        val station = if (feed != FlightFeed.Station) null else try {
            discovered(FlightDiscoverySource.Search)
        } catch (error: ApiException) {
            // Search has its own permission and cache. A denied source must contribute no rows,
            // but an independently authorized register is still usable. Propagate session loss.
            if (primary == null || error.statusCode !in setOf(403, 404)) throw error
            null
        }
        if (account() != owner) throw IOException("The flight session changed. Refresh this list.")
        val base = primary ?: station ?: return@withContext null
        if (station != null && primary != null && station.stationId != primary.stationId)
            throw IOException("The flight station changed. Refresh this list.")
        val items = feed.merge(primary?.items.orEmpty(), station?.items.orEmpty(), owner)
        base.copy(items = items, page = 1, pageSize = items.size, totalCount = items.size.toLong(),
            totalPages = 1, hasNextPage = false, hasPreviousPage = false,
            fromCache = base.fromCache || station?.fromCache == true)
    }

    private suspend fun readPages(load: suspend (Int) -> FlightPage?): FlightPage? {
        val first = load(1) ?: return null
        if (!first.hasNextPage) return first
        var page = first
        var fromCache = first.fromCache
        val rows = first.items.toMutableList()
        while (page.hasNextPage) {
            val next = load(page.page + 1) ?: return null
            if (next.page != page.page + 1 || next.stationId != first.stationId || next.page > first.totalPages)
                throw IOException("The flight list changed. Pull to refresh.")
            rows.addAll(next.items)
            fromCache = fromCache || next.fromCache
            page = next
        }
        return first.copy(items = rows, fromCache = fromCache)
    }
}
