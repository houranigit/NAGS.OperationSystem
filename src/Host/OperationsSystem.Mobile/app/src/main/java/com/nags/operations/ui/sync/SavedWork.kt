package com.nags.operations.ui.sync

import com.nags.operations.R
import com.nags.operations.data.*
import com.nags.operations.data.api.HttpClientFactory
import com.nags.operations.data.db.entities.*
import com.nags.operations.ui.flights.navigationKey

/** A row identifies a saved section, even if its flight is outside the current browse window. */
internal enum class SavedSection(val route: String) {
    AdHoc("adhoc"), Resources("resources"), Arrival("arrival"), Service("service"),
    Task("task"), Departure("departure"), Return("returns-to-ramp"), Cancellation("cancellation"),
}

internal data class SavedWork(
    val section: SavedSection,
    val flightId: String,
    val number: String?,
    val status: String,
    val revision: String,
    val error: String?,
    val recordId: String? = null,
    val canDiscard: Boolean = true,
    val duplicate: DuplicateFlight? = null,
    val isEdit: Boolean = false,
    val isFlight: Boolean = true,
    val revert: Boolean = false,
    val sequence: Int? = null,
    val taskType: Int? = null,
    val catalogId: String? = null,
    val startedAt: String? = null,
) {
    val navigationKey = FlightOperationReviewTarget(section.route, recordId, revision).navigationKey()
    val key = "$flightId:$navigationKey"
    val needsReview = status != "pending" && status != "waiting-creation"
    val showReview = needsReview || section == SavedSection.AdHoc || section == SavedSection.Resources
    val canReview = showReview && (section != SavedSection.Return || canDiscard)
    fun canRetry(online: Boolean) = online && when (section) {
        SavedSection.Return -> status == "pending"
        SavedSection.Resources -> status != "waiting-creation"
        else -> true
    }

    val fallbackMessage: Int get() = when {
        status == "waiting-creation" -> R.string.hub_resource_wait
        !canDiscard -> R.string.hub_locked
        section == SavedSection.AdHoc -> if (needsReview) R.string.hub_check else R.string.adhoc_pending_details
        section == SavedSection.Arrival -> if (needsReview) R.string.arrival_sync_review else R.string.arrival_pending
        section == SavedSection.Departure -> if (needsReview) R.string.departure_sync_review else R.string.departure_pending
        section == SavedSection.Service -> if (needsReview) R.string.service_sync_review else R.string.service_pending
        section == SavedSection.Task -> if (needsReview) R.string.task_sync_review else R.string.task_pending
        section == SavedSection.Return -> if (needsReview) R.string.rtr_sync_review else R.string.rtr_sync_pending
        section == SavedSection.Cancellation -> when {
            needsReview -> R.string.cancellation_sync_review
            revert -> R.string.cancellation_revert_pending_message
            else -> R.string.cancellation_pending_message
        }
        needsReview -> R.string.hub_check
        else -> R.string.hub_wait
    }

    val discardMessage: Int get() = when (section) {
        SavedSection.AdHoc -> if (isEdit) R.string.sync_hub_discard_planning_message else R.string.hub_discard_new
        SavedSection.Cancellation -> R.string.cancellation_sync_discard_message
        SavedSection.Return -> R.string.rtr_sync_discard_message
        else -> R.string.hub_discard_combined
    }
}

private inline fun <reified T> decodeSaved(raw: String?): T? = raw?.let {
    runCatching { HttpClientFactory.json.decodeFromString<T>(it) }.getOrNull()
}

internal fun AdHocFlightPendingEntity.savedWork(): SavedWork {
    val input = decodeSaved<AdHocFlightInput>(inputJson)
    val warning = duplicateFlight
    val matchingWarning = warning?.takeIf { it.arrivalWarningConfirmation == null ||
        (attemptRejected && attemptInputJson == inputJson && it.arrivalWarningConfirmation.isNotBlank()) }
    return SavedWork(SavedSection.AdHoc, flightId, input?.flightNumber, status, savedAtUtc,
        warning?.message ?: error, canDiscard = attemptInputJson == null || attemptRejected,
        duplicate = matchingWarning, isEdit = materializedDetailJson != null, isFlight = input?.isFlight != false)
}

internal fun PendingFlightResources.savedWork() = SavedWork(SavedSection.Resources, flightId, change.flightNumber,
    status, changeId, error, canDiscard = canDiscard)

internal fun FlightArrivalPendingEntity.savedWork() =
    SavedWork(SavedSection.Arrival, flightId, flightNumber, status, changeId, error)

internal fun FlightServicePendingEntity.savedWork(): SavedWork {
    val input = decodeSaved<SaveFlightServiceRequest>(inputJson)
    return SavedWork(SavedSection.Service, flightId, flightNumber, status, changeId, error, serviceRecordId,
        canDiscard = attemptOperation == null || status != "pending", catalogId = input?.serviceId,
        startedAt = input?.startUtc)
}

internal fun FlightTaskPendingEntity.savedWork(): SavedWork {
    val input = decodeSaved<SaveFlightTaskRequest>(inputJson)
    return SavedWork(SavedSection.Task, flightId, flightNumber, status, changeId, error, taskRecordId,
        canDiscard = attemptOperation == null || status != "pending", taskType = input?.taskType,
        catalogId = input?.ataChapterId, startedAt = input?.startUtc)
}

internal fun FlightDeparturePendingEntity.savedWork() =
    SavedWork(SavedSection.Departure, flightId, flightNumber, status, changeId, error)

internal fun FlightReturnToRampPendingEntity.savedWork() = SavedWork(SavedSection.Return, flightId, flightNumber,
    status, changeId, error, occurrenceId, canDiscard = attemptInputJson == null,
    sequence = runCatching { preview(HttpClientFactory.json).sequence }.getOrNull())

internal fun FlightCancellationPendingEntity.savedWork() = SavedWork(SavedSection.Cancellation, flightId, flightNumber,
    status, changeId, error, canDiscard = attemptOperation == null || status != "pending", revert = operation == "revert")
