package com.nags.operations.ui.flights

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalLocale
import androidx.compose.ui.res.stringResource
import com.nags.operations.R
import com.nags.operations.ui.components.customerDisplayName
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter
import kotlinx.serialization.json.Json

/** Keep the prior times across rotation, including after dismissing the notice. */
@Composable
internal fun rememberWorkEdits(id: String) = rememberSaveable(id,
    stateSaver = Saver<List<ActualWorkEdit>, String>(
        save = { Json.encodeToString(it) }, restore = { Json.decodeFromString<List<ActualWorkEdit>>(it) },
    )
) { mutableStateOf(emptyList<ActualWorkEdit>()) }

@Composable
internal fun ActualWorkNotice(edits: List<ActualWorkEdit>) {
    if (edits.isEmpty()) return
    var dismissed by rememberSaveable(edits) { mutableStateOf(false) }
    if (dismissed) return
    val locale = LocalLocale.current.platformLocale
    val active = stringResource(R.string.work_submitted_active)
    val lines = mutableListOf<String>()
    for (edit in edits) {
        val title = edit.serviceName?.let { customerDisplayName(it).ifBlank { stringResource(R.string.work_services) } }
            ?: stringResource(R.string.work_task_number, edit.number)
        val (before, after) = edit.period
        val multiDay = listOf(before.start, before.end, after.start, after.end).filter { it.isNotBlank() }
            .map { it.substringBefore('T') }.distinct().size > 1
        val format = DateTimeFormatter.ofPattern(if (multiDay) "d MMM HH:mm" else "HH:mm", locale)
        fun time(value: String) = if (value.isBlank()) active else LocalDateTime.parse(value).format(format)
        fun range(period: FlightWorkPeriod) = time(period.start) + " – " + time(period.end)
        lines += title + " · " + range(before) + " → " + range(after)
    }
    val shifts = edits.sumOf { it.employees.size }
    if (shifts > 0) lines += stringResource(R.string.work_time_shifts, shifts)
    if (edits.any { it.period.becameZero || it.employees.values.any { shift -> shift.becameZero } })
        lines += stringResource(R.string.work_time_zero)
    FlightReviewStrip(stringResource(R.string.work_time_adjusted), lines.joinToString("\n"),
        icon = Icons.Outlined.WarningAmber, onDismiss = { dismissed = true })
}
