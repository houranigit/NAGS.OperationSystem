package com.nags.operations.ui.flights

import java.time.ZoneId

internal data class AdjustedResources(
    val drafts: FlightResourceDrafts,
    val edits: Map<String, WorkPeriodEdit> = emptyMap(),
    val conflict: FlightResourceDraft? = null,
)

// The same record ID can occur in different collections. Keep undo scoped to the edited row.
private inline fun FlightResourceDrafts.mapTimedRows(
    change: (String, FlightResourceDraft) -> FlightResourceDraft,
): FlightResourceDrafts {
    var result = this
    for (kind in FlightWorkResourceKind.entries) {
        val rows = rows(kind)
        if (rows.isEmpty()) continue
        result = result.withRows(kind, rows.map { row ->
            if (row.isTimedPeriod()) change("${kind.fieldKey}.${row.id}", row) else row
        })
    }
    return result
}

/** Use the flight departure or, for a task resource, the earlier task end. */
internal fun FlightResourceDrafts.fitDeparture(atd: String?, zone: ZoneId): AdjustedResources {
    val latest = flightWorkTimeBounds(null, atd).upperUtc ?: return AdjustedResources(this)
    val edits = mutableMapOf<String, WorkPeriodEdit>()
    var conflict: FlightResourceDraft? = null
    val adjusted = mapTimedRows { key, row ->
        val before = row.period
        val start = periodInstant(before.start, before.originalStartUtc, zone) ?: return@mapTimedRows row
        if (start > latest) {
            if (conflict == null) conflict = row
            return@mapTimedRows row
        }
        val after = before.closeAt(latest, zone)
        if (before == after) return@mapTimedRows row
        edits[key] = WorkPeriodEdit(before, after)
        row.copy(period = after)
    }
    return AdjustedResources(if (edits.isEmpty()) this else adjusted, edits, conflict)
}

internal fun FlightResourceDrafts.undoDeparture(edits: Map<String, WorkPeriodEdit>): FlightResourceDrafts {
    if (edits.isEmpty()) return this
    return mapTimedRows { key, row ->
        val edit = edits[key] ?: return@mapTimedRows row
        row.copy(period = edit.restore(row.period))
    }
}
