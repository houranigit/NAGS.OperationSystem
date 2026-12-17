package com.nags.operations.ui.flights

import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.stringResource
import com.nags.operations.R
import com.nags.operations.data.ApiException
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.StaffCatalogItem
import com.nags.operations.data.userMessage
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

internal fun FlightDetail.canShowShareAction(hasPendingCancellation: Boolean = false): Boolean =
    canShare && !hasCancellationSubmission && !hasPendingCancellation

/** One publishing attempt retains its identity and normalized body until its result is known. */
@Serializable
internal data class FlightShareAttempt(val id: String, val message: String?, val staffMemberIds: List<String>) {
    companion object {
        fun create(id: String, message: String, recipients: Collection<String>) = FlightShareAttempt(id,
            message.trim().takeIf { it.isNotEmpty() }, recipients.distinct().sorted())
    }
}

@Composable
internal fun FlightShareBottomSheet(flight: FlightDetail, stationStaff: List<StaffCatalogItem>, online: Boolean,
    onDismiss: () -> Unit,
    onPublish: suspend (FlightDetail, String, String?, List<String>) -> Unit,
) {
    var message by rememberSaveable(flight.id) { mutableStateOf("") }
    var selectedJson by rememberSaveable(flight.id) { mutableStateOf("[]") }
    val selected = Json.decodeFromString<List<String>>(selectedJson).toSet()
    var attemptJson by rememberSaveable(flight.id) { mutableStateOf<String?>(null) }
    var attemptedFlight by rememberSaveable(flight.id) { mutableStateOf<String?>(null) }
    var error by rememberSaveable(flight.id) { mutableStateOf<String?>(null) }
    var confirmStation by rememberSaveable(flight.id) { mutableStateOf(false) }
    var busy by remember(flight.id) { mutableStateOf(false) }
    var closing by remember { mutableStateOf(false) }
    val frozen = attemptJson != null
    val canPublish = online && !busy && !closing && (frozen || flight.canShowShareAction()) && message.length <= 2000
    val scope = rememberCoroutineScope()
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    fun publish() {
        if (!canPublish) return
        val attempt = attemptJson?.let { Json.decodeFromString<FlightShareAttempt>(it) }
            ?: FlightShareAttempt.create(UUID.randomUUID().toString(), message, selected).also {
                attemptJson = Json.encodeToString(it)
                attemptedFlight = Json.encodeToString(flight)
            }
        val requestFlight = attemptedFlight?.let { Json.decodeFromString<FlightDetail>(it) } ?: flight
        busy = true
        error = null
        focus.clearFocus()
        keyboard?.hide()
        scope.launch {
            try {
                onPublish(requestFlight, attempt.id, attempt.message, attempt.staffMemberIds)
                busy = false
                closing = true
                onDismiss()
            } catch (cancelled: CancellationException) {
                busy = false
                throw cancelled
            } catch (failure: Exception) {
                // A definite 4xx rejection did not publish this body. Transport/5xx outcomes remain frozen.
                if (failure is ApiException && failure.statusCode in 400..499 && failure.statusCode !in setOf(408, 429)) {
                    attemptJson = null
                    attemptedFlight = null
                }
                error = failure.userMessage()
                busy = false
            }
        }
    }
    EmployeePickerSheet(flight, stationStaff, selected, onToggle = { id ->
        selectedJson = Json.encodeToString((if (id in selected) selected - id else selected + id).toList())
    }, onDismiss = onDismiss, enabled = !busy && !closing && !frozen, busy = busy,
        action = stringResource(if (frozen) R.string.flight_share_retry else R.string.flight_share_publish),
        canSubmit = canPublish, onSubmit = {
            if (selected.isEmpty() && !frozen) confirmStation = true else publish()
        }, message = message, onMessage = { if (it.length <= 2000) message = it }) {
        if (!online) InlineNotice(stringResource(R.string.flight_share_online_required), kind = InlineNoticeKind.Warning)
        error?.let { InlineNotice(it, kind = InlineNoticeKind.Error) }
        if (frozen && !busy) InlineNotice(stringResource(R.string.flight_share_retry_hint), kind = InlineNoticeKind.Warning)
    }
    if (confirmStation) AlertDialog(onDismissRequest = { confirmStation = false },
        title = { Text(stringResource(R.string.flight_share_title)) },
        text = { Text(stringResource(R.string.flight_share_whole_station_note)) },
        confirmButton = { TextButton(onClick = { confirmStation = false; publish() }, enabled = canPublish) {
            Text(stringResource(R.string.flight_share_publish))
        } },
        dismissButton = { TextButton(onClick = { confirmStation = false }) { Text(stringResource(R.string.flights_cancel)) } })
}
