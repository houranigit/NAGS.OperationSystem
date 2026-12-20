package com.nags.operations.ui.sync

import com.nags.operations.R
import com.nags.operations.data.*
import com.nags.operations.data.api.HttpClientFactory
import com.nags.operations.data.db.entities.*
import com.nags.operations.ui.flights.navigationKey
import com.nags.operations.ui.flights.reviewedRecord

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
    val reviewNumbers: Boolean = false,
    val reviewAircraft: Boolean = false,
    val creationConflict: Boolean = false,
    val isFlight: Boolean = true,
    val revert: Boolean = false,
    val sequence: Int? = null,
    val taskType: Int? = null,
    val catalogId: String? = null,
    val startedAt: String? = null,
    val removing: Boolean = false,
    val published: Boolean = false,
    val savedEnd: String? = null,
    val previousEnd: String? = null,
    val outsideWindow: Boolean = false,
    val batch: SavedBatch? = null,
) {
    val navigationKey = FlightOperationReviewTarget(section.route, recordId, revision).navigationKey()
    val key = "$flightId:$navigationKey"
    val needsReview = status != "pending" && status != "waiting-creation"
    val showReview = needsReview || section == SavedSection.AdHoc || section == SavedSection.Resources
    val canReview = showReview && (section != SavedSection.Return || canDiscard)
    private val reviewPlanning = reviewNumbers || reviewAircraft
    val uploadUnconfirmed = !reviewPlanning && !canDiscard && status != "waiting-creation"
    val showRetry = !creationConflict && !reviewPlanning && !(section == SavedSection.Return && needsReview) && batch?.held != true
    fun canRetry(online: Boolean) = online && showRetry && when (section) {
        SavedSection.Return -> status == "pending"
        SavedSection.Resources -> status != "waiting-creation"
        else -> true
    }

    fun withBatch(value: SavedBatch?): SavedWork =
        if (value == null || value.revisions[navigationKey] != revision) this
        else copy(batch = value, canDiscard = canDiscard && !value.unconfirmed)

    val discardMessage: Int get() = when (section) {
        SavedSection.AdHoc -> if (isEdit) R.string.sync_hub_discard_planning_message else R.string.hub_discard_new
        SavedSection.Cancellation -> R.string.cancellation_sync_discard_message
        SavedSection.Return -> R.string.rtr_sync_discard_message
        else -> R.string.hub_discard_single
    }
}

// The Hub discards an entire combined save. Flight ID alone cannot establish membership
// because legacy attempts, planning, returns and cancellations have independent lifetimes.
internal data class SavedBatch(
    val revisions: Map<String, String>,
    val held: Boolean,
    val unconfirmed: Boolean,
    val arrivalStatus: String? = null,
)

internal fun FlightOperationsBatchEntity.savedBatch(): SavedBatch? {
    val input = decodeSaved<FlightOperationsBatchInput>(inputJson) ?: return null
    val members = buildMap {
        input.arrival?.let { put("arrival", it.changeId) }
        input.departure?.let { put("departure", it.changeId) }
        input.services.forEach { put("service:${it.serviceRecordId}", it.changeId) }
        input.tasks.forEach { put("task:${it.taskRecordId}", it.changeId) }
        if (input.resources != null) put("resources", changeId)
    }
    // Only a frozen, unconfirmed attempt can be retried while a section still needs review.
    val frozen = attemptInputJson != null && !attemptRejected
    val unresolved = listOfNotNull(input.arrival?.status, input.departure?.status).any { it != "pending" } ||
        input.services.any { it.status != "pending" } || input.tasks.any { it.status != "pending" }
    return SavedBatch(members, held = unresolved && !frozen, unconfirmed = frozen, arrivalStatus = input.arrival?.status)
}

private inline fun <reified T> decodeSaved(raw: String?): T? = raw?.let {
    runCatching { HttpClientFactory.json.decodeFromString<T>(it) }.getOrNull()
}

internal fun AdHocFlightPendingEntity.savedWork(): SavedWork {
    val input = decodeSaved<AdHocFlightInput>(inputJson)
    val reviewNumbers = requiresNumberReview
    val reviewAircraft = requiresAircraftReview
    val reviewPlanning = reviewNumbers || reviewAircraft
    val warning = duplicateFlight.takeUnless { reviewPlanning }
    val matchingWarning = warning?.takeIf { it.arrivalWarningConfirmation == null ||
        (attemptRejected && attemptInputJson == inputJson && it.arrivalWarningConfirmation.isNotBlank()) }
    return SavedWork(SavedSection.AdHoc, flightId, input?.flightNumber, if (reviewPlanning) "failed" else status, savedAtUtc,
        warning?.message ?: error.takeUnless { reviewPlanning || hasCreationConflict },
        canDiscard = attemptInputJson == null || attemptRejected,
        reviewNumbers = reviewNumbers, reviewAircraft = reviewAircraft, creationConflict = hasCreationConflict,
        duplicate = matchingWarning, isEdit = materializedDetailJson != null, isFlight = input?.isFlight != false,
        outsideWindow = !viewRevoked && status != "pending" &&
            decodeSaved<FlightDetail>(localDetailJson)?.isInFlightWindow(java.time.Instant.now()) == false)
}

internal fun PendingFlightResources.savedWork(): SavedWork {
    fun removed(old: List<SaveFlightTaskResourceRequest>?, current: List<SaveFlightTaskResourceRequest>?) =
        current != null && old.orEmpty().any { before -> current.none { it.id == before.id } }
    val old = change.reviewed
    val current = change.desired
    return SavedWork(SavedSection.Resources, flightId, change.flightNumber, status, changeId, error,
        canDiscard = canDiscard, removing = removed(old.tools, current.tools) ||
            removed(old.materials, current.materials) || removed(old.generalSupports, current.generalSupports))
}

internal fun FlightArrivalPendingEntity.savedWork() =
    SavedWork(SavedSection.Arrival, flightId, flightNumber, status, changeId, error)

internal fun FlightServicePendingEntity.savedWork(): SavedWork {
    val input = decodeSaved<SaveFlightServiceRequest>(inputJson)
    val original = reviewedRecord()
    return SavedWork(SavedSection.Service, flightId, flightNumber, status, changeId, error, serviceRecordId,
        canDiscard = attemptOperation == null || status != "pending", catalogId = input?.serviceId ?: original?.serviceId,
        startedAt = input?.startUtc ?: original?.startUtc, removing = operation == "delete", published = original != null,
        savedEnd = input?.endUtc, previousEnd = original?.endUtc)
}

internal fun FlightTaskPendingEntity.savedWork(): SavedWork {
    val input = decodeSaved<SaveFlightTaskRequest>(inputJson)
    val original = reviewedRecord()
    return SavedWork(SavedSection.Task, flightId, flightNumber, status, changeId, error, taskRecordId,
        canDiscard = attemptOperation == null || status != "pending", taskType = input?.taskType ?: original?.taskType,
        catalogId = input?.ataChapterId ?: original?.ataChapterId, startedAt = input?.startUtc ?: original?.startUtc,
        removing = operation == "delete", published = original != null,
        savedEnd = input?.endUtc, previousEnd = original?.endUtc)
}

internal fun FlightDeparturePendingEntity.savedWork() =
    SavedWork(SavedSection.Departure, flightId, flightNumber, status, changeId, error)

internal fun FlightReturnToRampPendingEntity.savedWork() = SavedWork(SavedSection.Return, flightId, flightNumber,
    status, changeId, error, occurrenceId, canDiscard = attemptInputJson == null,
    sequence = runCatching { preview(HttpClientFactory.json).sequence }.getOrNull())

internal fun FlightCancellationPendingEntity.savedWork() = SavedWork(SavedSection.Cancellation, flightId, flightNumber,
    status, changeId, error, canDiscard = attemptOperation == null || status != "pending", revert = operation == "revert")
