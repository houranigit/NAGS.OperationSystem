package com.nags.operations.ui.flights

import com.nags.operations.data.arrivalInputTime
import java.time.Instant
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.temporal.ChronoUnit

/** Optional actual/service limits affect defaults only; validation still owns entered values. */
internal data class FlightWorkTimeBounds(val lowerUtc: Instant? = null, val upperUtc: Instant? = null) {
    fun within(period: FlightWorkPeriod, zone: ZoneId) = FlightWorkTimeBounds(
        listOfNotNull(lowerUtc, periodInstant(period.start, period.originalStartUtc, zone)).maxOrNull(),
        listOfNotNull(upperUtc, periodInstant(period.end, period.originalEndUtc, zone)).minOrNull(),
    )
}

internal fun flightWorkTimeBounds(arrivalUtc: String?, departureUtc: String?) = FlightWorkTimeBounds(
    arrivalUtc?.let { runCatching { OffsetDateTime.parse(it).toInstant() }.getOrNull() },
    departureUtc?.let { runCatching { OffsetDateTime.parse(it).toInstant() }.getOrNull() },
)

internal fun seedBlankWorkStart(period: FlightWorkPeriod, zone: ZoneId, bounds: FlightWorkTimeBounds,
    now: Instant = Instant.now()): FlightWorkPeriod {
    if (period.start.isNotBlank()) return period
    val seed = boundedMinute(now, bounds)
    return period.copy(start = seed.atZone(zone).toLocalDateTime().toString(), originalStartUtc = seed.toString())
}

internal fun seedBlankWorkEnd(period: FlightWorkPeriod, zone: ZoneId, bounds: FlightWorkTimeBounds,
    preferNow: Boolean, now: Instant = Instant.now()): FlightWorkPeriod {
    if (period.end.isNotBlank()) return period
    val start = periodInstant(period.start, period.originalStartUtc, zone)
    val limits = bounds.copy(lowerUtc = listOfNotNull(bounds.lowerUtc, start).maxOrNull())
    val seed = boundedMinute(if (preferNow) now else start ?: now, limits)
    return period.copy(end = seed.atZone(zone).toLocalDateTime().toString(), originalEndUtc = seed.toString())
}

/** Only work and its performers start at the lower bound. Resources and RTR actuals keep their own defaults. */
internal fun seedWorkStart(period: FlightWorkPeriod, zone: ZoneId, bounds: FlightWorkTimeBounds,
    now: Instant = Instant.now()): FlightWorkPeriod =
    seedBlankWorkStart(period, zone, bounds, bounds.lowerUtc ?: now)

/** Apply a confirmed work edit, never a picker preview, sync refresh or employee edit. */
internal fun List<FlightEmployeeDraft>.adjustedToWorkPeriod(
    work: FlightWorkPeriod,
    zone: ZoneId,
    editable: Boolean,
    canCompleteEnd: (String) -> Boolean = { false },
): List<FlightEmployeeDraft> {
    val start = periodInstant(work.start, work.originalStartUtc, zone) ?: return this
    val end = periodInstant(work.end, work.originalEndUtc, zone)
    if (work.end.isNotBlank() && (end == null || end < start)) return this

    return map { employee ->
        val period = employee.period
        val from = periodInstant(period.start, period.originalStartUtc, zone)
        val to = periodInstant(period.end, period.originalEndUtc, zone)
        if (period.start.isNotBlank() && from == null || period.end.isNotBlank() && to == null ||
            from != null && to != null && to < from) return@map employee

        val outside = to != null && to < start || end != null && from != null && from > end
        if (outside) {
            // No complete replacement exists until the work has both boundaries.
            if (end == null || !editable) return@map employee
            return@map employee.copy(period = work, periodBeforeReset = employee.periodBeforeReset ?: period)
        }
        var adjusted = period
        if (editable && (from == null || from < start)) {
            adjusted = adjusted.copy(start = work.start, originalStartUtc = work.originalStartUtc)
        }
        if (end != null && (editable || canCompleteEnd(employee.id)) && (to == null || to > end)) {
            adjusted = adjusted.copy(end = work.end, originalEndUtc = work.originalEndUtc)
        }
        if (adjusted == period) employee else employee.copy(period = adjusted)
    }
}

/** Extend only the edited boundary. Blank work times still require an explicit work action. */
internal fun FlightWorkPeriod.extendedForEmployeeEdit(
    previous: FlightWorkPeriod,
    edited: FlightWorkPeriod,
    zone: ZoneId,
    bounds: FlightWorkTimeBounds,
    canEditStart: Boolean = false,
    canEditEnd: Boolean = false,
): FlightWorkPeriod {
    val startChanged = canEditStart && previous.start != edited.start && start.isNotBlank()
    val endChanged = canEditEnd && previous.end != edited.end && end.isNotBlank()
    if (!startChanged && !endChanged) return this
    val from = periodInstant(edited.start, edited.originalStartUtc, zone) ?: return this
    val to = periodInstant(edited.end, edited.originalEndUtc, zone)
    if (edited.end.isNotBlank() && (to == null || to < from)) return this
    fun withinActuals(time: Instant) = (bounds.lowerUtc == null || time >= bounds.lowerUtc) &&
        (bounds.upperUtc == null || time <= bounds.upperUtc)

    var work = this
    if (startChanged && withinActuals(from) && periodInstant(start, originalStartUtc, zone)?.let { from < it } == true)
        work = work.copy(start = edited.start, originalStartUtc = edited.originalStartUtc)
    if (endChanged && to != null && withinActuals(to) && periodInstant(end, originalEndUtc, zone)?.let { to > it } == true)
        work = work.copy(end = edited.end, originalEndUtc = edited.originalEndUtc)
    return work
}

internal fun periodInstant(raw: String, original: String?, zone: ZoneId): Instant? =
    runCatching { Instant.parse(arrivalInputTime(raw, original, zone)) }.getOrNull()

private fun boundedMinute(preferred: Instant, bounds: FlightWorkTimeBounds): Instant {
    val candidate = preferred.truncatedTo(ChronoUnit.MINUTES)
    val lower = bounds.lowerUtc?.let { instant -> instant.truncatedTo(ChronoUnit.MINUTES).let {
        if (it < instant) it.plusSeconds(60) else it
    } }
    val upper = bounds.upperUtc?.truncatedTo(ChronoUnit.MINUTES)
    // No selectable minute fits: retain the ordinary default for existing field validation.
    // Do not widen actual bounds or manufacture a different business rule.
    if (lower != null && upper != null && lower > upper) return candidate
    return when {
        lower != null && candidate < lower -> lower
        upper != null && candidate > upper -> upper
        else -> candidate
    }
}
