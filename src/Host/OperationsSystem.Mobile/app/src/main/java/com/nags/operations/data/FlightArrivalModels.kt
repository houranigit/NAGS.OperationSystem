package com.nags.operations.data

import java.time.Duration
import java.time.OffsetDateTime
import java.time.LocalDateTime
import java.time.ZoneId
import java.util.Base64
import java.util.UUID
import java.util.Locale
import kotlinx.serialization.Serializable

@Serializable
data class FlightArrivalSubmission(
    val id: String,
    val submittedByEmployee: AssignedEmployee,
    val ata: String,
    val aircraftTypeId: String,
    val aircraftTypeModel: String,
    val aircraftTailNumber: String,
    val customerWorkReferenceNumber: String? = null,
    val receivedByEmployee: AssignedEmployee,
    val remarks: String? = null,
    val isAccepted: Boolean,
    val createdAtUtc: String,
    val updatedAtUtc: String? = null,
    val createdByDisplayName: String? = null,
    val updatedByDisplayName: String? = null,
    val createdByUserId: String? = null,
    val updatedByUserId: String? = null,
) {
    fun input() = SaveFlightArrivalRequest(ata, aircraftTypeId, aircraftTailNumber, customerWorkReferenceNumber, remarks)
}

@Serializable
data class SaveFlightArrivalRequest(
    val ata: String,
    val aircraftTypeId: String,
    val aircraftTailNumber: String,
    val customerWorkReferenceNumber: String? = null,
    val remarks: String? = null,
    val acknowledgeConflictingSubmission: Boolean = false,
    val targetSubmissionId: String? = null,
) {
    fun withoutAcknowledgement() = copy(acknowledgeConflictingSubmission = false)
    fun normalized() = copy(aircraftTailNumber = aircraftTailNumber.trim().uppercase(Locale.ROOT),
        customerWorkReferenceNumber = customerWorkReferenceNumber?.trim()?.takeIf(String::isNotEmpty)?.uppercase(Locale.ROOT),
        remarks = remarks?.trim()?.takeIf(String::isNotEmpty))
}

@Serializable
data class FlightArrivalSaved(val submission: FlightArrivalSubmission, val rowVersion: String)

internal fun FlightDetail.withAcknowledgedArrival(saved: FlightArrivalSaved): FlightDetail {
    val existing = arrivalSubmissions.indexOfFirst { it.id == saved.submission.id }
    val submissions = if (existing >= 0) {
        arrivalSubmissions.toMutableList().apply { set(existing, saved.submission) }
    } else {
        // A second submission clears the first submission's acceptance.
        arrivalSubmissions.map { if (it.isAccepted) it.copy(isAccepted = false) else it } + saved.submission
    }
    return copy(arrivalSubmissions = submissions, rowVersion = saved.rowVersion)
}

enum class ArrivalInputError { AtaRequired, AtaOutsideSchedule, AircraftRequired, TailRequired, VersionRequired }

internal val arrivalScheduleTolerance: Duration = Duration.ofHours(23)

fun SaveFlightArrivalRequest.validationErrors(rowVersion: String, scheduledArrivalUtc: String? = null): Set<ArrivalInputError> = buildSet {
    val time = runCatching { OffsetDateTime.parse(ata) }.getOrNull()
    if (time == null || time.year !in 1..9999 || time.toInstant() == OffsetDateTime.parse("0001-01-01T00:00:00Z").toInstant()) {
        add(ArrivalInputError.AtaRequired)
    } else if (scheduledArrivalUtc != null) {
        val sta = runCatching { parseFlightInstant(scheduledArrivalUtc) }.getOrNull()
        if (sta != null && Duration.between(sta, time.toInstant()).abs() > arrivalScheduleTolerance)
            add(ArrivalInputError.AtaOutsideSchedule)
    }
    if (!validArrivalId(aircraftTypeId)) add(ArrivalInputError.AircraftRequired)
    if (aircraftTailNumber.isBlank()) add(ArrivalInputError.TailRequired)
    if (runCatching { Base64.getDecoder().decode(rowVersion).size }.getOrDefault(0) != 8)
        add(ArrivalInputError.VersionRequired)
}

internal fun validArrivalId(id: String?): Boolean = id != null &&
    Regex("[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}").matches(id) &&
    runCatching { UUID.fromString(id) != UUID(0, 0) }.getOrDefault(false)

/** Keep an unchanged instant during the repeated hour at the end of daylight saving. */
fun arrivalInputTime(local: String, original: String?, zone: ZoneId): String = runCatching {
    val value = LocalDateTime.parse(local)
    val previous = original?.let { OffsetDateTime.parse(it) }
    if (previous != null && previous.atZoneSameInstant(zone).toLocalDateTime() == value) previous.toInstant().toString()
    else {
        val offset = zone.rules.getValidOffsets(value).singleOrNull() ?: return@runCatching ""
        value.toInstant(offset).toString()
    }
}.getOrDefault("")

fun FlightDetail.visibleArrival(): FlightArrivalSubmission? = arrivalSubmissions.firstOrNull {
    it.submittedByEmployee.staffMemberId.equals(currentStaffMemberId, ignoreCase = true)
} ?: arrivalSubmissions.firstOrNull { it.isAccepted } ?: arrivalSubmissions.firstOrNull()

/** These seeded IDs are business identities; translated operation/customer names are never authorization. */
fun FlightDetail.requiresArrivalRemarks(): Boolean =
    operationTypeId.equals("30000000-0000-0000-0000-000000000001", true) &&
        customerId.equals("50000000-0000-0000-0000-000000000001", true)

fun FlightDetail.arrivalEditable(): Boolean = !isApprovalLocked && canSaveArrival && validArrivalId(currentStaffMemberId) &&
    !hasOwnCancellation() && (arrivalSubmissions.isEmpty() || arrivalSubmissions.any {
        it.submittedByEmployee.staffMemberId.equals(currentStaffMemberId, ignoreCase = true)
    })

/** A targeted correction preserves the original submitter. */
fun FlightDetail.canUpdateArrivalSubmission(submissionId: String): Boolean =
    !isApprovalLocked && canSaveArrival && validArrivalId(currentStaffMemberId) && !hasOwnCancellation() &&
        arrivalSubmissions.any { it.id.equals(submissionId, true) }
