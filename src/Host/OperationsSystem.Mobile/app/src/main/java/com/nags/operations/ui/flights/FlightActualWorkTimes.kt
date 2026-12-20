package com.nags.operations.ui.flights

import com.nags.operations.R
import com.nags.operations.data.*
import com.nags.operations.data.db.entities.FlightServicePendingEntity
import com.nags.operations.data.db.entities.FlightTaskPendingEntity
import com.nags.operations.ui.util.operationLocalTime
import java.time.Instant
import java.time.OffsetDateTime
import java.time.ZoneId
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

@Serializable
internal data class WorkPeriodEdit(val before: FlightWorkPeriod, val after: FlightWorkPeriod) {
    val becameZero get() = before != after && after.start.isNotBlank() && after.start == after.end
    val closesOpenEnd get() = before.end.isBlank() && after.end.isNotBlank() &&
        before.start == after.start && before.originalStartUtc == after.originalStartUtc

    // Undo only our boundary. The other picker or a manual edit may have changed the other side.
    fun restore(current: FlightWorkPeriod): FlightWorkPeriod {
        if (current == after) return before
        if (before.end == after.end && current.start == after.start && current.originalStartUtc == after.originalStartUtc)
            return current.copy(start = before.start, originalStartUtc = before.originalStartUtc)
        if (before.start == after.start && current.end == after.end && current.originalEndUtc == after.originalEndUtc)
            return current.copy(end = before.end, originalEndUtc = before.originalEndUtc)
        return current
    }
}

@Serializable
internal data class ActualWorkEdit(
    val id: String,
    val serviceName: String?,
    val number: Int,
    val period: WorkPeriodEdit,
    val employees: Map<String, WorkPeriodEdit>,
    val resources: Map<String, WorkPeriodEdit> = emptyMap(),
)

internal data class AdjustedFlightWork(val work: FlightWorkDrafts, val edits: List<ActualWorkEdit> = emptyList())

internal fun ActualWorkEdit.permitted(flight: FlightDetail): Boolean {
    fun allowed(canEdit: Boolean, canSetEnd: Boolean, canCloseOnly: Boolean): Boolean {
        if (canEdit) return canSetEnd || period.before.end == period.after.end &&
            period.before.originalEndUtc == period.after.originalEndUtc
        if (!canSetEnd || !period.closesOpenEnd) return false
        if (employees.isEmpty() && resources.isEmpty()) return true
        return canCloseOnly && employees.values.all { it.closesOpenEnd } && resources.values.all { it.closesOpenEnd }
    }
    return if (serviceName != null) {
        val row = flight.services.firstOrNull { it.id == id }
        flight.canSaveServices && (row == null || allowed(row.canEdit, row.canSetEnd, row.canCloseOnly))
    } else {
        val row = flight.tasks.firstOrNull { it.id == id }
        flight.canSaveTasks && (row == null || allowed(row.canEdit, row.canSetEnd, row.canCloseOnly))
    }
}

internal fun FlightResourceDraft.isTimedPeriod() = calculationType == 1 ||
    calculationType == null && quantity.isBlank() && period.start.isNotBlank()

/** Leave an impossible period intact for correction, including the original station-time offset. */
internal fun FlightWorkPeriod.closeAt(latest: Instant, zone: ZoneId): FlightWorkPeriod {
    val from = periodInstant(start, originalStartUtc, zone) ?: return this
    if (from > latest) return this
    if (end.isNotBlank()) {
        val to = periodInstant(end, originalEndUtc, zone) ?: return this
        if (to <= latest) return this
    }
    val until = latest.toString()
    return copy(end = operationLocalTime(until, zone), originalEndUtc = until)
}

private fun FlightTaskDraft.resources() = FlightResourceDrafts(tools, materials, generalSupports)

internal data class DepartureConflict(
    val start: String,
    val number: Int = 0,
    val serviceName: String? = null,
    val employee: String? = null,
    val resource: String? = null,
)

internal fun FlightResourceDraft.departureConflict() = DepartureConflict(period.start, resource = resourceName)

/** Report the offending row at the picker even when its editor is collapsed. */
internal fun FlightWorkDrafts.departureConflict(atd: String?, zone: ZoneId): DepartureConflict? {
    val limit = flightWorkTimeBounds(null, atd).upperUtc ?: return null
    fun FlightWorkPeriod.tooLate() = periodInstant(start, originalStartUtc, zone)?.let { it > limit } == true
    fun conflict(period: FlightWorkPeriod, staff: List<FlightEmployeeDraft>, number: Int, service: String?): DepartureConflict? {
        if (period.tooLate()) return DepartureConflict(period.start, number, service)
        val late = staff.firstOrNull { it.period.tooLate() } ?: return null
        return DepartureConflict(late.period.start, number, service, employee = late.employeeName)
    }
    services.forEachIndexed { index, row ->
        if (row.period.start.isBlank()) return@forEachIndexed
        conflict(row.period, row.employees, index + 1, row.serviceName)?.let { return it }
    }
    tasks.forEachIndexed { index, row ->
        if (row.period.start.isBlank()) return@forEachIndexed
        conflict(row.period, row.employees, index + 1, null)?.let { return it }
        val resource = (row.tools + row.materials + row.generalSupports).firstOrNull {
            it.isTimedPeriod() && it.period.tooLate()
        }
        if (resource != null) return resource.departureConflict().copy(number = index + 1)
    }
    return null
}

/** ATA trims early starts. ATD closes open work without moving a start to hide a conflict. */
internal fun FlightWorkDrafts.fitActual(arrival: Boolean, utc: String, zone: ZoneId): AdjustedFlightWork {
    val boundary = runCatching { OffsetDateTime.parse(utc).toInstant() }.getOrNull() ?: return AdjustedFlightWork(this)
    val local = operationLocalTime(utc, zone)
    val edits = mutableListOf<ActualWorkEdit>()
    fun fit(period: FlightWorkPeriod, latest: Instant = boundary): FlightWorkPeriod {
        if (!arrival) return period.closeAt(latest, zone)
        val start = periodInstant(period.start, period.originalStartUtc, zone) ?: return period
        if (start >= boundary) return period
        val end = periodInstant(period.end, period.originalEndUtc, zone)
        if (period.end.isNotBlank() && (end == null || end < start)) return period
        val adjusted = period.copy(start = local, originalStartUtc = utc)
        return if (end != null && end < boundary) adjusted.copy(end = local, originalEndUtc = utc) else adjusted
    }
    fun latest(period: FlightWorkPeriod) =
        periodInstant(period.end, period.originalEndUtc, zone)?.coerceAtMost(boundary) ?: boundary

    fun adjustStaff(id: String, name: String?, number: Int, old: FlightWorkPeriod, period: FlightWorkPeriod,
        employees: List<FlightEmployeeDraft>, resourceEdits: Map<String, WorkPeriodEdit> = emptyMap()): List<FlightEmployeeDraft> {
        if (arrival && old == period) return employees
        val limit = latest(period)
        val shifts = mutableMapOf<String, WorkPeriodEdit>()
        val staff = employees.map { person ->
            val adjusted = fit(person.period, limit)
            if (adjusted == person.period) person else {
                shifts[person.id] = WorkPeriodEdit(person.period, adjusted)
                person.copy(period = adjusted)
            }
        }
        if (old != period || shifts.isNotEmpty() || resourceEdits.isNotEmpty())
            edits += ActualWorkEdit(id, name, number, WorkPeriodEdit(old, period), shifts, resourceEdits)
        return staff
    }
    val services = services.mapIndexed { index, row ->
        if (row.period.start.isBlank()) return@mapIndexed row
        val period = fit(row.period)
        val staff = adjustStaff(row.id, row.serviceName, index + 1, row.period, period, row.employees)
        row.copy(period = period, employees = staff)
    }
    val tasks = tasks.mapIndexed { index, row ->
        if (row.period.start.isBlank()) return@mapIndexed row
        val period = fit(row.period)
        val resources = if (arrival) null else row.resources().fitDeparture(latest(period).toString(), zone)
        val staff = adjustStaff(row.id, null, index + 1, row.period, period, row.employees, resources?.edits.orEmpty())
        row.copy(period = period, employees = staff, tools = resources?.drafts?.tools ?: row.tools,
            materials = resources?.drafts?.materials ?: row.materials,
            generalSupports = resources?.drafts?.generalSupports ?: row.generalSupports)
    }
    return AdjustedFlightWork(FlightWorkDrafts(services, tasks), edits)
}

internal fun FlightWorkDrafts.undoActualEdits(edits: List<ActualWorkEdit>): FlightWorkDrafts {
    if (edits.isEmpty()) return this
    fun ActualWorkEdit.restoreStaff(staff: List<FlightEmployeeDraft>) = staff.map { person ->
        employees[person.id]?.let { person.copy(period = it.restore(person.period)) } ?: person
    }
    return FlightWorkDrafts(services.map { row ->
        edits.firstOrNull { it.serviceName != null && it.id == row.id }?.let {
            row.copy(period = it.period.restore(row.period), employees = it.restoreStaff(row.employees))
        } ?: row
    }, tasks.map { row ->
        edits.firstOrNull { it.serviceName == null && it.id == row.id }?.let {
            val resources = row.resources().undoDeparture(it.resources)
            row.copy(period = it.period.restore(row.period), employees = it.restoreStaff(row.employees),
                tools = resources.tools, materials = resources.materials, generalSupports = resources.generalSupports)
        } ?: row
    })
}

internal data class ActualWorkCorrection(
    val edits: List<ActualWorkEdit> = emptyList(),
    val services: List<FlightServiceChange> = emptyList(),
    val tasks: List<FlightTaskChange> = emptyList(),
    val error: Int? = null,
    val conflict: DepartureConflict? = null,
    val resourceChange: FlightResourceBatchChange? = null,
    val resourceEdits: Map<String, WorkPeriodEdit> = emptyMap(),
) {
    val hasChanges get() = edits.isNotEmpty() || resourceChange != null
}

/** Independent corrections affect only recorded or queued rows. Keep other drafts and media untouched. */
internal fun actualWorkCorrection(
    flight: FlightDetail, isArrival: Boolean, time: String, zone: ZoneId,
    pendingServices: List<FlightServicePendingEntity>, pendingTasks: List<FlightTaskPendingEntity>,
    adjust: Boolean = true, pendingResources: PendingFlightResources? = null,
    catalogs: FlightOperationsCatalogs = FlightOperationsCatalogs(),
): ActualWorkCorrection {
    if (!flight.isFlight || time.isBlank()) return ActualWorkCorrection()
    val arrival = time.takeIf { isArrival }
    val departure = time.takeUnless { isArrival }
    val queuedServices = pendingServices.filter { it.status == "pending" }
    val queuedTasks = pendingTasks.filter { it.status == "pending" }
    val original = FlightWorkDrafts(initialServiceEditorDraft(flight, catalogs, queuedServices, null, zone).services,
        initialTaskEditorDraft(flight, catalogs, queuedTasks, null, zone))
    val (work, edits) = if (adjust) original.fitActual(isArrival, time, zone) else AdjustedFlightWork(original)
    fun blocked(message: Int) = ActualWorkCorrection(error = message)
    val resourceDrafts = if (!isArrival && adjust)
        flight.resourceDrafts(pendingResources?.change?.desired, catalogs, zone) else null
    val resources = resourceDrafts?.fitDeparture(departure, zone)
    val conflict = work.departureConflict(departure, zone) ?: resources?.conflict?.departureConflict()
    if (conflict != null) return ActualWorkCorrection(edits = edits, resourceEdits = resources?.edits.orEmpty(),
        error = R.string.work_departure_conflict, conflict = conflict)
    val resourceChange = if (resources != null && resources.edits.isNotEmpty()) {
        if (!flight.canEditWorkOrderResources) return blocked(R.string.work_time_locked)
        if (pendingResources != null && pendingResources.status !in setOf("pending", "waiting-creation"))
            return blocked(R.string.review_resources_online)
        FlightResourceBatchChange(pendingResources?.change?.rowVersion ?: flight.rowVersion,
            resources.drafts.inputs(zone).changedSince(resourceDrafts.inputs(zone)),
            pendingResources?.change?.reviewed ?: flight.resourceCollections())
    } else null
    if (serviceActualBoundsValidation(work.services, zone, arrival, departure).isNotEmpty())
        return blocked(R.string.actuals_service_bounds)
    if (taskActualBoundsValidation(work.tasks, zone, arrival, departure).isNotEmpty())
        return blocked(R.string.actuals_task_bounds)
    val services = mutableListOf<FlightServiceChange>()
    val tasks = mutableListOf<FlightTaskChange>()
    for (edit in edits) {
        if (!edit.permitted(flight)) return blocked(R.string.work_time_locked)
        if (edit.serviceName != null) {
            val pending = pendingServices.firstOrNull { it.serviceRecordId == edit.id }
            if (pending != null && pending.status != "pending") return blocked(R.string.service_sync_review)
            val saved = flight.services.firstOrNull { it.id == edit.id }
            val before = (if (pending == null) saved?.input() else pending.inputJson?.let {
                runCatching { Json.decodeFromString<SaveFlightServiceRequest>(it).normalized() }.getOrNull()
            }) ?: return blocked(R.string.service_sync_review)
            val updated = work.services.first { it.id == edit.id }.serviceInput(zone)
            val input = before.copy(startUtc = updated.startUtc, endUtc = updated.endUtc,
                performers = updated.performers, attachments = null)
            if (input.validationErrors(flight.rowVersion, arrival, departure, flight.allowedServiceIds?.toSet()).isNotEmpty())
                return blocked(R.string.actuals_service_bounds)
            services += FlightServiceChange(edit.id, input, expectedInput = before)
        } else {
            val pending = pendingTasks.firstOrNull { it.taskRecordId == edit.id }
            if (pending != null && pending.status != "pending") return blocked(R.string.task_sync_review)
            val saved = flight.tasks.firstOrNull { it.id == edit.id }
            val before = (if (pending == null) saved?.input() else pending.inputJson?.let {
                runCatching { Json.decodeFromString<SaveFlightTaskRequest>(it).normalized() }.getOrNull()
            }) ?: return blocked(R.string.task_sync_review)
            val updated = work.tasks.first { it.id == edit.id }.taskInput(zone)
            val input = before.copy(startUtc = updated.startUtc, endUtc = updated.endUtc,
                performers = updated.performers, tools = updated.tools, materials = updated.materials,
                generalSupports = updated.generalSupports, attachments = null)
            val issues = input.validationErrors(flight.rowVersion, arrival, departure, baseline = saved)
            if (issues.any { it.startsWith("tools.") || it.startsWith("materials.") || it.startsWith("generalSupports.") })
                return blocked(R.string.work_time_resource_conflict)
            if (issues.isNotEmpty()) return blocked(R.string.actuals_task_bounds)
            tasks += FlightTaskChange(edit.id, input, expectedInput = before)
        }
    }
    if (!isArrival && departureTaskCompletionValidation(work.tasks, flight.tasks, queuedTasks, tasks, zone).isNotEmpty())
        return blocked(R.string.departure_tasks_incomplete)
    if (services.isNotEmpty() && serviceOverlapValidation(work.services, zone, services.map { it.serviceRecordId }.toSet()).isNotEmpty())
        return blocked(R.string.actuals_service_bounds)
    return ActualWorkCorrection(edits, services, tasks, resourceChange = resourceChange, resourceEdits = resources?.edits.orEmpty())
}
