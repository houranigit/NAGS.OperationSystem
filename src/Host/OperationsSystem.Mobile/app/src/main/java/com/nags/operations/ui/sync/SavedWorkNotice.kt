package com.nags.operations.ui.sync

import com.nags.operations.R
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.arrivalEditable
import com.nags.operations.data.hasOwnCancellation
import com.nags.operations.data.isInFlightWindow
import com.nags.operations.data.parseFlightInstant
import java.time.Instant

/** Hints reflect the most recent scoped snapshot. Only the editor decides what can be changed. */
internal enum class SavedWorkNotice(val title: Int, val detail: Int, val locked: Boolean = false) {
    Waiting(R.string.flight_actuals_saved_locally, R.string.hub_upload_wait),
    Offline(R.string.flight_actuals_saved_locally, R.string.hub_upload_offline),
    Order(R.string.hub_wait_order, R.string.hub_wait_order_hint),
    Held(R.string.hub_wait_review, R.string.hub_wait_review_hint),
    ArrivalMissing(R.string.review_missing_arrival, R.string.review_missing_arrival_hint),
    ArrivalReview(R.string.review_arrival_row, R.string.review_arrival_first_hint),
    Unconfirmed(R.string.review_unconfirmed, R.string.review_unconfirmed_hint, true),
    ReturnLocked(R.string.review_unconfirmed, R.string.review_rtr_locked, true),
    Locked(R.string.review_approval, R.string.review_approval_hint, true),
    Outside(R.string.hub_outside, R.string.hub_outside_hint, true),
    Duplicate(R.string.hub_duplicate, R.string.hub_duplicate_hint),
    Nearby(R.string.hub_possible, R.string.hub_possible_hint),
    CreationConflict(R.string.adhoc_creation_conflict, R.string.adhoc_creation_conflict_hint, true),
    FlightNumbers(R.string.adhoc_review_numbers, R.string.adhoc_review_numbers_hint),
    ScheduledAircraft(R.string.adhoc_review_aircraft, R.string.adhoc_review_aircraft_hint),
    FlightNumbersAndAircraft(R.string.adhoc_review_numbers_aircraft, R.string.adhoc_review_numbers_aircraft_hint),
    Schedule(R.string.hub_schedule_changed, R.string.hub_check_schedule),
    OrderEdit(R.string.hub_order_changed, R.string.hub_check_schedule),
    FlightCreation(R.string.hub_new_failed, R.string.hub_check_schedule),
    OrderCreation(R.string.hub_order_failed, R.string.hub_check_schedule),
    Resources(R.string.review_resources, R.string.review_resources_online),
    Removal(R.string.review_removal, R.string.review_resources_online),
    Canceled(R.string.review_actual_canceled, R.string.review_actual_check),
    Cancellation(R.string.hub_report_changed, R.string.hub_cancel_hint),
    Revert(R.string.hub_still_canceled, R.string.hub_revert_hint),
    Missing(R.string.work_review_missing, R.string.review_no_edit_hint, true),
    Permission(R.string.review_no_edit, R.string.review_no_edit_hint, true),
    NoDelete(R.string.work_review_delete_blocked, R.string.work_review_delete_blocked_hint, true),
    Deletion(R.string.hub_deletion, R.string.hub_delete_hint),
    Complete(R.string.work_review_end_only, R.string.work_review_end_only_hint),
    End(R.string.work_review_changed_end, R.string.work_review_changed_end_hint),
    Tasks(R.string.hub_saved_tasks, R.string.hub_tasks_hint),
    Combined(R.string.hub_saved_together, R.string.hub_combined_hint),
    NewRecord(R.string.review_no_online, R.string.review_check_details),
    Compare(R.string.hub_changed_online, R.string.review_compare),
    Check(R.string.hub_review_section, R.string.hub_check),
}

internal fun SavedWork.notice(flight: FlightDetail?, online: Boolean): SavedWorkNotice {
    if (status == "waiting-creation") return SavedWorkNotice.Order
    if (creationConflict) return SavedWorkNotice.CreationConflict
    if (uploadUnconfirmed) return if (section == SavedSection.Return && needsReview)
        SavedWorkNotice.ReturnLocked else SavedWorkNotice.Unconfirmed
    if (!needsReview) return when {
        batch?.held == true -> SavedWorkNotice.Held
        online -> SavedWorkNotice.Waiting
        else -> SavedWorkNotice.Offline
    }
    if (section == SavedSection.AdHoc) return when {
        flight?.isApprovalLocked == true -> SavedWorkNotice.Locked
        outsideWindow || flight?.isInFlightWindow(Instant.now()) == false -> SavedWorkNotice.Outside
        reviewNumbers && reviewAircraft -> SavedWorkNotice.FlightNumbersAndAircraft
        reviewNumbers -> SavedWorkNotice.FlightNumbers
        reviewAircraft -> SavedWorkNotice.ScheduledAircraft
        duplicate?.arrivalWarningConfirmation != null -> SavedWorkNotice.Nearby
        duplicate != null -> SavedWorkNotice.Duplicate
        isEdit && isFlight -> SavedWorkNotice.Schedule
        isEdit -> SavedWorkNotice.OrderEdit
        isFlight -> SavedWorkNotice.FlightCreation
        else -> SavedWorkNotice.OrderCreation
    }
    if (section == SavedSection.Cancellation) return if (revert) SavedWorkNotice.Revert else SavedWorkNotice.Cancellation
    if (section == SavedSection.Resources) return if (removing) SavedWorkNotice.Removal else SavedWorkNotice.Resources
    // Rejection reasons are copied to all members. Check the current group before linking to its arrival.
    if (batch?.held == true && flight?.id == flightId && flight.isFlight && !flight.isApprovalLocked &&
        (section == SavedSection.Service || section == SavedSection.Task || section == SavedSection.Departure)) {
        if (batch.arrivalStatus != null && batch.arrivalStatus != "pending") return SavedWorkNotice.ArrivalReview
        if ("arrival" !in batch.revisions && flight.arrivalSubmissions.isEmpty() && flight.arrivalEditable()) {
            return SavedWorkNotice.ArrivalMissing
        }
    }
    val service = if (section == SavedSection.Service) flight?.services?.find { it.id == recordId } else null
    val task = if (section == SavedSection.Task) flight?.tasks?.find { it.id == recordId } else null
    if (flight != null && (section == SavedSection.Service || section == SavedSection.Task)) {
        val noRecord = service == null && task == null
        if (published && noRecord) return SavedWorkNotice.Missing
        val deletable = service?.serviceDeletable() ?: task?.canDelete ?: false
        val finish = service?.canSetEnd ?: task?.canSetEnd ?: false
        val edit = service?.canEdit ?: task?.canEdit ?: false
        val canSave = if (section == SavedSection.Service) flight.canSaveServices else flight.canSaveTasks
        val canAdd = if (section == SavedSection.Service) flight.canAddServices else flight.canAddTasks
        if (flight.isApprovalLocked) return SavedWorkNotice.Locked
        if (!canSave || (noRecord && canAdd == false) || (!noRecord && !edit && !finish && !deletable))
            return SavedWorkNotice.Permission
        if (removing && !deletable) return SavedWorkNotice.NoDelete
        if (removing) return SavedWorkNotice.Deletion
        if (service?.canCloseOnly == true || task?.canCloseOnly == true) return SavedWorkNotice.Complete
        val end = service?.endUtc ?: task?.endUtc
        if (!finish && end != null && !sameTime(savedEnd, end) && !sameTime(savedEnd, previousEnd))
            return SavedWorkNotice.End
    }
    val members = batch?.revisions.orEmpty()
    if (members.size > 1) return if (members.keys.all { it.startsWith("task:") })
        SavedWorkNotice.Tasks else SavedWorkNotice.Combined
    if (flight == null) return SavedWorkNotice.Check
    if (section == SavedSection.Arrival && flight.hasCancellationSubmission && !flight.hasOwnCancellation())
        return SavedWorkNotice.Canceled
    val empty = when (section) {
        SavedSection.Arrival -> flight.arrivalSubmissions.isEmpty()
        SavedSection.Departure -> flight.departureSubmissions.isEmpty()
        SavedSection.Service -> service == null
        SavedSection.Task -> task == null
        SavedSection.Return -> flight.returnToRamps.none { it.id == recordId }
    }
    return when {
        empty -> SavedWorkNotice.NewRecord
        status == "conflict" -> SavedWorkNotice.Compare
        else -> SavedWorkNotice.Check
    }
}

private fun sameTime(left: String?, right: String?) = left == right ||
    (left != null && right != null && runCatching { parseFlightInstant(left) == parseFlightInstant(right) }.getOrDefault(false))
