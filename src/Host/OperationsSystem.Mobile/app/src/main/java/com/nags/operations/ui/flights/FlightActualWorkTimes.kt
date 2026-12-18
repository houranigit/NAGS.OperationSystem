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
)

internal data class AdjustedFlightWork(val work: FlightWorkDrafts, val edits: List<ActualWorkEdit> = emptyList())

internal fun ActualWorkEdit.permitted(flight: FlightDetail): Boolean {
    val changesEnd = period.before.end != period.after.end
    return if (serviceName != null) {
        val row = flight.services.firstOrNull { it.id == id }
        flight.canSaveServices && row?.canEdit != false && (!changesEnd || row?.canSetEnd != false)
    } else {
        val row = flight.tasks.firstOrNull { it.id == id }
        flight.canSaveTasks && row?.canEdit != false && (!changesEnd || row?.canSetEnd != false)
    }
}

/** Clip only the side moved by the actual. Preserve valid hours, open ends, and manual resource times. */
internal fun FlightWorkDrafts.fitActual(arrival: Boolean, utc: String, zone: ZoneId): AdjustedFlightWork {
    val boundary = runCatching { OffsetDateTime.parse(utc).toInstant() }.getOrNull() ?: return AdjustedFlightWork(this)
    val local = operationLocalTime(utc, zone)
    val edits = mutableListOf<ActualWorkEdit>()
    fun outside(value: Instant) = if (arrival) value < boundary else value > boundary
    fun fit(period: FlightWorkPeriod): FlightWorkPeriod {
        if (period.start.isBlank()) return period
        val start = periodInstant(period.start, period.originalStartUtc, zone) ?: return period
        val end = periodInstant(period.end, period.originalEndUtc, zone)
        if (period.end.isNotBlank() && (end == null || end < start)) return period
        var adjusted = period
        if (outside(start)) adjusted = adjusted.copy(start = local, originalStartUtc = utc)
        if (end != null && outside(end)) adjusted = adjusted.copy(end = local, originalEndUtc = utc)
        return adjusted
    }
    fun adjust(id: String, name: String?, number: Int, old: FlightWorkPeriod, employees: List<FlightEmployeeDraft>):
        Pair<FlightWorkPeriod, List<FlightEmployeeDraft>> {
        val period = fit(old)
        if (old == period) return old to employees
        val shifts = mutableMapOf<String, WorkPeriodEdit>()
        val staff = employees.map { person ->
            val adjusted = fit(person.period)
            if (adjusted == person.period) person else {
                shifts[person.id] = WorkPeriodEdit(person.period, adjusted)
                person.copy(period = adjusted)
            }
        }
        edits += ActualWorkEdit(id, name, number, WorkPeriodEdit(old, period), shifts)
        return period to staff
    }
    val services = services.mapIndexed { index, row ->
        val (period, staff) = adjust(row.id, row.serviceName, index + 1, row.period, row.employees)
        row.copy(period = period, employees = staff)
    }
    val tasks = tasks.mapIndexed { index, row ->
        val (period, staff) = adjust(row.id, null, index + 1, row.period, row.employees)
        row.copy(period = period, employees = staff)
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
            row.copy(period = it.period.restore(row.period), employees = it.restoreStaff(row.employees))
        } ?: row
    })
}

internal data class ActualWorkCorrection(
    val edits: List<ActualWorkEdit> = emptyList(),
    val services: List<FlightServiceChange> = emptyList(),
    val tasks: List<FlightTaskChange> = emptyList(),
    val error: Int? = null,
)

/** Independent corrections affect only recorded or queued rows. Keep other drafts and media untouched. */
internal fun actualWorkCorrection(
    flight: FlightDetail, isArrival: Boolean, time: String, zone: ZoneId,
    pendingServices: List<FlightServicePendingEntity>, pendingTasks: List<FlightTaskPendingEntity>,
    adjust: Boolean = true,
): ActualWorkCorrection {
    if (!flight.isFlight || time.isBlank()) return ActualWorkCorrection()
    val arrival = time.takeIf { isArrival }
    val departure = time.takeUnless { isArrival }
    val queuedServices = pendingServices.filter { it.status == "pending" }
    val queuedTasks = pendingTasks.filter { it.status == "pending" }
    val catalogs = FlightOperationsCatalogs()
    val original = FlightWorkDrafts(initialServiceEditorDraft(flight, catalogs, queuedServices, null, zone).services,
        initialTaskEditorDraft(flight, catalogs, queuedTasks, null, zone))
    val (work, edits) = if (adjust) original.fitActual(isArrival, time, zone) else AdjustedFlightWork(original)
    fun blocked(message: Int) = ActualWorkCorrection(error = message)
    if (serviceActualBoundsValidation(work.services, zone, arrival, departure).isNotEmpty())
        return blocked(R.string.actuals_service_bounds)
    if (taskActualBoundsValidation(work.tasks, zone, arrival, departure).isNotEmpty())
        return blocked(R.string.actuals_task_bounds)
    if (!isArrival && departureTaskCompletionValidation(work.tasks, flight.tasks, queuedTasks, emptyList(), zone).isNotEmpty())
        return blocked(R.string.departure_tasks_incomplete)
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
                performers = updated.performers, attachments = null)
            val issues = input.validationErrors(flight.rowVersion, arrival, departure, baseline = saved)
            if (issues.any { it.startsWith("tools.") || it.startsWith("materials.") || it.startsWith("generalSupports.") })
                return blocked(R.string.work_time_resource_conflict)
            if (issues.isNotEmpty()) return blocked(R.string.actuals_task_bounds)
            tasks += FlightTaskChange(edit.id, input, expectedInput = before)
        }
    }
    if (services.isNotEmpty() && serviceOverlapValidation(work.services, zone, services.map { it.serviceRecordId }.toSet()).isNotEmpty())
        return blocked(R.string.actuals_service_bounds)
    return ActualWorkCorrection(edits, services, tasks)
}
