package com.nags.operations.ui.flights

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.data.CancellationType
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.FlightListItem
import com.nags.operations.data.SaveFlightCancellationRequest
import com.nags.operations.data.arrivalInputTime
import com.nags.operations.data.cancellationEditable
import com.nags.operations.data.db.entities.FlightCancellationPendingEntity
import com.nags.operations.data.ownCancellation
import com.nags.operations.data.userMessage
import com.nags.operations.ui.components.ConnectionNotice
import com.nags.operations.ui.components.FlightCard
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind
import com.nags.operations.ui.util.stationTimeZone
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.OffsetDateTime
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json

/** Cancellation input is retained locally before the form closes, just like arrival/departure. */
@Composable
internal fun FlightCancellationForm(
    flight: FlightDetail,
    loadCustomerLogo: (String) -> Flow<ByteArray?>,
    onClose: () -> Unit,
    progressStatus: FlightProgressStatus? = null,
    pending: FlightCancellationPendingEntity? = null,
    onSave: suspend (FlightDetail, SaveFlightCancellationRequest) -> Unit,
    onReview: suspend () -> FlightDetail,
    reportStatus: FlightCardReportStatus,
    listItem: FlightListItem? = null,
    online: Boolean = true,
    onRevert: suspend (FlightDetail) -> Unit = { error("Cancellation revert is unavailable.") },
) {
    val entryTimeZoneId = rememberSaveable { flight.stationTimeZoneId }
    val entryZone = remember(entryTimeZoneId) { stationTimeZone(entryTimeZoneId) }
    val pendingInput = remember(pending?.inputJson) {
        pending?.inputJson?.let { runCatching { Json.decodeFromString<SaveFlightCancellationRequest>(it) }.getOrNull() }
    }
    val savedReport = flight.ownCancellation()
    val originalCanceledAtUtc = rememberSaveable { (pendingInput?.canceledAtUtc ?: savedReport?.canceledAtUtc).orEmpty() }.takeIf(String::isNotEmpty)
    val initialCanceledAt = rememberSaveable {
        originalCanceledAtUtc?.let { OffsetDateTime.parse(it).atZoneSameInstant(entryZone).toLocalDateTime().toString() }
            ?: LocalDateTime.now(entryZone).withSecond(0).withNano(0).toString()
    }
    val initialRemarks = rememberSaveable { (if (pendingInput != null) pendingInput.remarks else savedReport?.remarks).orEmpty() }
    val initialType = rememberSaveable { pendingInput?.cancellationType ?: savedReport?.cancellationType ?: CancellationType.Unplanned }
    val referenceYear = rememberSaveable { LocalDate.now(entryZone).year }
    var canceledAt by rememberSaveable { mutableStateOf(initialCanceledAt) }
    var remarks by rememberSaveable { mutableStateOf(initialRemarks) }
    var cancellationType by rememberSaveable { mutableStateOf(initialType) }
    var version by rememberSaveable { mutableStateOf(pending?.rowVersion ?: flight.rowVersion) }
    var reviewedChangeId by rememberSaveable { mutableStateOf<String?>(null) }
    var reviewedRevert by remember(pending?.changeId) { mutableStateOf<FlightDetail?>(null) }
    var confirmRevert by remember(pending?.changeId) { mutableStateOf(false) }
    var pickerOpen by rememberSaveable { mutableStateOf(false) }
    var typePickerOpen by rememberSaveable { mutableStateOf(false) }
    var confirmDiscard by rememberSaveable { mutableStateOf(false) }
    var confirmWorkReport by rememberSaveable { mutableStateOf(false) }
    var saveError by rememberSaveable { mutableStateOf<String?>(null) }
    var validationAttempted by rememberSaveable { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val reviewing = pending != null && pending.status != "pending"
    // A background sync can finish while the revert page is open. Never switch it to a new report.
    val openedAsRevert = remember { pending?.operation == "revert" }
    val revert = openedAsRevert || pending?.operation == "revert"
    if (openedAsRevert && pending?.operation != "revert" && !saving) {
        LaunchedEffect(Unit) { onClose() }
        return
    }
    val needsReview = reviewing && (reviewedChangeId != pending.changeId || (revert && reviewedRevert == null))
    val reviewed = reviewedRevert ?: flight
    val canAct = if (revert) !flight.isApprovalLocked && flight.canSaveCancellation &&
        !reviewed.isApprovalLocked && reviewed.canSaveCancellation else flight.cancellationEditable()
    val readOnly = reviewing && !needsReview && !canAct
    val enabled = !revert && canAct && !saving && !needsReview
    val otherArrival = flight.arrivalSubmissions.any { !it.submittedByEmployee.staffMemberId.equals(flight.currentStaffMemberId, true) }
    val otherDeparture = flight.departureSubmissions.any { !it.submittedByEmployee.staffMemberId.equals(flight.currentStaffMemberId, true) }
    val utcTime = arrivalInputTime(canceledAt, originalCanceledAtUtc, entryZone)
    val remarksRequired = cancellationType == CancellationType.Planned
    val remarksMissing = remarksRequired && remarks.isBlank()
    val hasChanges = !revert && (canceledAt != initialCanceledAt || remarks != initialRemarks || cancellationType != initialType)
    val requestClose = {
        if (saving) Unit else when {
            pickerOpen -> pickerOpen = false
            typePickerOpen -> typePickerOpen = false
            hasChanges -> confirmDiscard = true
            else -> onClose()
        }
    }
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    fun reload() {
        if (saving || !online) return
        saving = true
        saveError = null
        scope.launch {
            try {
                val latest = onReview()
                version = latest.rowVersion
                if (revert) reviewedRevert = latest
                else if (pendingInput?.cancellationType == null)
                    cancellationType = latest.ownCancellation()?.cancellationType ?: initialType
                reviewedChangeId = pending?.changeId
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (error: Exception) { saveError = error.userMessage() }
            finally { saving = false }
        }
    }
    fun submitRevert() {
        confirmRevert = false
        val latest = reviewedRevert ?: return
        if (saving || !reviewing || !revert || needsReview || !canAct) return
        saving = true
        saveError = null
        scope.launch {
            try {
                onRevert(latest)
                onClose()
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (error: Exception) { saveError = error.userMessage() }
            finally { saving = false }
        }
    }
    val save: (Boolean) -> Unit = { acknowledgeConflict ->
        validationAttempted = true
        if (enabled && utcTime.isNotBlank() && !remarksMissing) {
            if ((otherArrival || otherDeparture) && !acknowledgeConflict) confirmWorkReport = true
            else {
                saving = true; saveError = null
                scope.launch {
                    try {
                        val input = SaveFlightCancellationRequest(utcTime, remarks, acknowledgeConflict, cancellationType).normalized()
                        onSave(flight.copy(rowVersion = version), input)
                        onClose()
                    } catch (cancelled: CancellationException) { throw cancelled }
                    catch (error: Exception) { saveError = error.userMessage() }
                    finally { saving = false }
                }
            }
        }
    }
    val cardFlight = flight.formCardSummary(listItem, emptyList()).copy(
        stationTimeZoneId = entryTimeZoneId,
        activeWorkCount = listItem?.activeWorkCount,
        completedWorkCount = listItem?.completedWorkCount,
    )
    val cardNeedsReview = progressStatus in listOf(FlightProgressStatus.ArrivalNeedsReview,
        FlightProgressStatus.DepartureNeedsReview, FlightProgressStatus.CancellationNeedsReview) || reviewing
    val pendingLabel = when {
        cardNeedsReview -> stringResource(R.string.flight_card_needs_review)
        progressStatus == FlightProgressStatus.CancellationRevertPending -> stringResource(R.string.flight_card_revert_pending)
        pending != null || progressStatus in listOf(FlightProgressStatus.ArrivalPendingSync,
            FlightProgressStatus.DeparturePendingSync, FlightProgressStatus.CancellationPendingSync) ->
            stringResource(R.string.flight_card_pending_sync)
        else -> null
    }
    val identity: @Composable (((Float, Int) -> Unit)?) -> Unit = { positioned ->
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            FlightCard(cardFlight, onClick = null, loadCustomerLogo = loadCustomerLogo,
                reportStatus = reportStatus,
                pendingSyncLabel = pendingLabel, hasSyncError = cardNeedsReview,
                cancellationAtUtc = pendingInput?.canceledAtUtc ?: cardFlight.latestCancellationAtUtc,
                onFlightNumberPositioned = positioned, compact = reviewing)
            FlightApprovalNote(flight, entryZone)
        }
    }
    val report = reviewed.ownCancellation()
    val clearOnly = revert && !needsReview && report == null
    val review = if (reviewing) FlightReviewBar(
        title = stringResource(R.string.cancellation_review),
        action = stringResource(when {
            needsReview -> R.string.cancel_review_reload
            readOnly -> R.string.review_back_flight
            clearOnly -> R.string.cancel_review_clear
            revert -> R.string.cancellation_revert
            else -> R.string.cancellation_save
        }),
        icon = when {
            needsReview -> Icons.Outlined.Sync
            readOnly -> Icons.AutoMirrored.Filled.ArrowBack
            revert -> Icons.AutoMirrored.Outlined.Undo
            else -> Icons.Filled.Check
        },
        tone = if (readOnly) ReviewTone.Neutral else ReviewTone.Success,
    ) else null
    FlightRecordingFormScaffold(flight, review?.title ?: stringResource(R.string.cancellation_title), stringResource(R.string.cancellation_save),
        loadCustomerLogo, requestClose, saveEnabled = !saving && when {
            needsReview -> online
            readOnly -> true
            revert -> reviewing && canAct
            else -> enabled
        }, saveLoading = saving, onSave = {
            when {
                needsReview -> reload()
                readOnly -> requestClose()
                revert -> confirmRevert = true
                else -> save(false)
            }
        },
        progressStatus = progressStatus, compact = true, review = review, identityContent = { identity(it) }) {
        if (reviewing) {
            if (!online && (needsReview || enabled)) ConnectionNotice(stringResource(
                if (needsReview) R.string.cancel_review_connect else R.string.review_offline_save_hint))
            CancellationReviewIntro(needsReview, revert, clearOnly, readOnly, flight.isApprovalLocked,
                otherArrival, otherDeparture)
            if (needsReview && pending.status == "failed") pending.error?.takeIf(String::isNotBlank)?.let {
                Text(it, Modifier.padding(horizontal = 6.dp), color = MaterialTheme.colorScheme.onSurfaceVariant,
                    style = MaterialTheme.typography.bodySmall)
            }
            identity(null)
        }
        saveError?.let { InlineNotice(it, kind = InlineNoticeKind.Error) }
        if (revert && !reviewing) {
            InlineNotice(stringResource(R.string.cancellation_revert_pending_message))
            return@FlightRecordingFormScaffold
        }
        if (needsReview || revert || readOnly) {
            val reportTime = if (revert) report?.canceledAtUtc else utcTime
            if (reportTime == null) {
                if (needsReview) InlineNotice(stringResource(R.string.cancel_review_no_local))
            } else {
                Text(stringResource(if (revert) R.string.cancel_review_report else R.string.cancel_review_saved_report),
                    Modifier.padding(start = 5.dp, top = 10.dp), fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                FlightFormFieldGroup {
                    ActualValueRow(stringResource(R.string.cancel_review_date), actualFormTime(reportTime, entryZone))
                    FlightFormDivider()
                    ActualValueRow(stringResource(R.string.work_task_type),
                        stringResource((if (revert) report?.cancellationType ?: cancellationType else cancellationType).labelResource))
                    ActualRemarksRow(if (revert) report?.remarks else remarks)
                }
            }
            return@FlightRecordingFormScaffold
        }
        if (reviewing) FlightReviewLocalHeading(pending.savedAtUtc, entryZone, hasChanges)
        else FlightFormSectionTitle(stringResource(R.string.cancellation_title))
        FlightFormFieldGroup {
            val dateField: @Composable () -> Unit = {
                FlightFormDateTimeField(canceledAt, stringResource(if (reviewing) R.string.cancel_review_date else R.string.cancellation_time),
                    stringResource(R.string.cancellation_choose_time),
                    enabled = enabled, errorMessage = if (validationAttempted && utcTime.isBlank()) stringResource(R.string.cancellation_time_required) else null,
                    onClick = { focus.clearFocus(); keyboard?.hide(); pickerOpen = true })
            }
            val typeField: @Composable () -> Unit = {
                if (reviewing) FlightFormChoiceRow(stringResource(R.string.cancellation_type), stringResource(cancellationType.labelResource),
                    stringResource(R.string.cancellation_type), enabled = enabled) { typePickerOpen = true }
                else FlightCancellationTypeField(cancellationType, enabled, onChange = {
                    cancellationType = it
                    saveError = null
                })
            }
            val fontScale = LocalDensity.current.fontScale.coerceAtLeast(1f)
            BoxWithConstraints(Modifier.fillMaxWidth()) {
                if (maxWidth >= 580.dp * fontScale) Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f)) { dateField() }
                    Box(Modifier.weight(1f)) { typeField() }
                } else Column {
                    dateField()
                    FlightFormDivider()
                    typeField()
                }
            }
            FlightFormDivider()
            val remarksError = if (validationAttempted && remarksMissing) stringResource(R.string.cancellation_remarks_required) else null
            FlightFormValidation(remarksError, registerError = enabled) {
                FlightFormRemarks(remarks, { remarks = it }, stringResource(R.string.cancellation_remarks), enabled = enabled,
                    heading = stringResource(when {
                        remarksRequired -> R.string.cancellation_remarks_required_label
                        reviewing -> R.string.cancellation_remarks
                        else -> R.string.flight_form_remarks
                    }),
                    inGroup = true, required = remarksRequired, placeholder = if (remarksRequired) stringResource(R.string.cancellation_remarks_placeholder) else "")
            }
        }
    }
    if (pickerOpen) FlightFormDateTimeSheet(LocalDateTime.parse(canceledAt), referenceYear, entryZone,
        onValueChange = { canceledAt = it.toString() }, onDismiss = { pickerOpen = false },
        station = flight.stationIata, title = stringResource(R.string.cancellation_time))
    if (typePickerOpen && enabled) FlightFormModalSheet(stringResource(R.string.cancellation_type), { typePickerOpen = false }) { close ->
        Column(Modifier.fillMaxWidth().padding(horizontal = 15.dp, vertical = 16.dp),
            horizontalAlignment = Alignment.CenterHorizontally) {
            Text(stringResource(R.string.cancellation_type), fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
            CancellationType.entries.forEach { type ->
                FormSheetAction(stringResource(type.labelResource)) {
                    cancellationType = type
                    saveError = null
                    close()
                }
            }
            FormSheetAction(stringResource(R.string.flights_cancel), onClick = close)
        }
    }
    if (confirmRevert && reviewing && revert && !needsReview && canAct) ReviewConfirmation(
        stringResource(if (clearOnly) R.string.cancel_review_clear else R.string.cancellation_revert),
        stringResource(if (clearOnly) R.string.cancel_review_clear_confirm else R.string.cancellation_revert_message),
        stringResource(if (clearOnly) R.string.cancel_review_clear else R.string.cancellation_revert_short),
        onConfirm = { submitRevert() }, onDismiss = { confirmRevert = false })
    if (confirmWorkReport && enabled) {
        val title = stringResource(R.string.cancellation_work_warning_title)
        val warning = stringResource(if (flight.departureSubmissions.isNotEmpty()) R.string.cancellation_departed_warning else R.string.cancellation_arrived_warning)
        val action = stringResource(R.string.submission_save_anyway)
        val confirm = { confirmWorkReport = false; save(true) }
        if (reviewing) ReviewConfirmation(title, warning, action, onConfirm = confirm, onDismiss = { confirmWorkReport = false })
        else FlightSubmissionConfirmation(title, warning, action, onConfirm = confirm, onDismiss = { confirmWorkReport = false })
    }
    if (confirmDiscard) FlightFormDiscardDialog(stringResource(R.string.cancellation_discard_title),
        onDismiss = { confirmDiscard = false }, onDiscard = onClose)
}

@Composable
private fun CancellationReviewIntro(needsReview: Boolean, revert: Boolean, clearOnly: Boolean, readOnly: Boolean,
    locked: Boolean, otherArrival: Boolean, otherDeparture: Boolean) {
    when {
        needsReview -> FlightReviewIntro(
            stringResource(if (revert) R.string.hub_still_canceled else R.string.hub_report_changed),
            stringResource(if (revert) R.string.hub_revert_hint else R.string.hub_cancel_hint), Icons.Outlined.Sync)
        readOnly -> FlightReviewIntro(
            stringResource(if (locked) R.string.review_approval else R.string.review_no_edit),
            stringResource(if (locked) R.string.review_approval_hint else R.string.cancel_review_read_only), Icons.Outlined.WarningAmber)
        clearOnly -> FlightReviewIntro(stringResource(R.string.cancel_review_no_report),
            stringResource(R.string.cancel_review_no_report_hint), Icons.AutoMirrored.Outlined.Undo, ReviewTone.Info)
        revert -> FlightReviewIntro(stringResource(R.string.cancel_review_on_file),
            stringResource(R.string.cancel_review_on_file_hint), Icons.AutoMirrored.Outlined.Undo)
        otherDeparture -> FlightReviewIntro(stringResource(R.string.cancel_review_departed),
            stringResource(R.string.cancel_review_departed_hint), Icons.Outlined.WarningAmber)
        otherArrival -> FlightReviewIntro(stringResource(R.string.cancel_review_arrived),
            stringResource(R.string.cancel_review_arrived_hint), Icons.Outlined.WarningAmber)
        else -> FlightReviewIntro(stringResource(R.string.cancel_review_loaded),
            stringResource(R.string.cancel_review_loaded_hint), Icons.Outlined.Sync, ReviewTone.Info)
    }
}

internal val CancellationType.labelResource: Int
    get() = when (this) {
        CancellationType.Unplanned -> R.string.cancellation_unplanned
        CancellationType.Planned -> R.string.cancellation_planned
    }

@Composable
private fun FlightCancellationTypeField(value: CancellationType, enabled: Boolean, onChange: (CancellationType) -> Unit) {
    val label = stringResource(R.string.cancellation_type)
    val options = CancellationType.entries.map { it to stringResource(it.labelResource) }
    val style = MaterialTheme.typography.bodyMedium
    val measurer = rememberTextMeasurer()
    val density = LocalDensity.current
    val selectorWidth = with(density) {
        options.maxOf { measurer.measure(it.second, style.copy(fontWeight = FontWeight.SemiBold)).size.width }.toDp() * 2 + 28.dp
    }.coerceAtLeast(140.dp)
    val labelWidth = with(density) { measurer.measure(label, style.copy(fontWeight = FontWeight.Bold)).size.width.toDp() }
    val labelColor = if (LocalFlightFormCompact.current) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface
    val title: @Composable () -> Unit = { Text(label, style = style, fontWeight = FontWeight.Bold, color = labelColor) }
    BoxWithConstraints(Modifier.fillMaxWidth().alpha(if (enabled) 1f else 0.45f).padding(horizontal = 14.dp)) {
        val availableSelectorWidth = minOf(selectorWidth, maxWidth)
        if (labelWidth + availableSelectorWidth + 8.dp > maxWidth) {
            Column(Modifier.fillMaxWidth().padding(top = 8.dp)) {
                title()
                Box(Modifier.align(Alignment.End)) { FlightFormSegmentedSelector(value, options, availableSelectorWidth, enabled, onChange) }
            }
        } else Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically) {
            title()
            FlightFormSegmentedSelector(value, options, availableSelectorWidth, enabled, onChange)
        }
    }
}
