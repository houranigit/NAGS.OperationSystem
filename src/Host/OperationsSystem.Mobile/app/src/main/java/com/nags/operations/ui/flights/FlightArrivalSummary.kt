package com.nags.operations.ui.flights

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLocale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.data.FlightArrivalSubmission
import com.nags.operations.ui.util.parseInUserZone
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

@Composable
internal fun FlightArrivalSummary(arrival: FlightArrivalSubmission, zone: ZoneId, showRemarks: Boolean = true) {
    Column {
        ActualValueRow(stringResource(R.string.operations_actual_arrival), actualFormTime(arrival.ata, zone))
        FlightFormDivider()
        val aircraft = listOf(arrival.aircraftTypeModel, arrival.aircraftTailNumber.uppercase(Locale.ROOT))
            .filter(String::isNotBlank).joinToString(" · ")
        ActualValueRow(stringResource(R.string.arrival_aircraft), aircraft.ifBlank { "—" })
        arrival.customerWorkReferenceNumber?.takeIf(String::isNotBlank)?.let { reference ->
            FlightFormDivider()
            ActualValueRow(stringResource(R.string.arrival_reference), reference.uppercase(Locale.ROOT))
        }
        ActualEmployeeRow(stringResource(R.string.detail_received_by), arrival.receivedByEmployee.fullName, arrival.id.isBlank())
        if (showRemarks) ActualRemarksRow(arrival.remarks)
    }
}

@Composable
internal fun actualFormTime(iso: String, zone: ZoneId): String {
    val locale = LocalLocale.current.platformLocale
    return runCatching {
        parseInUserZone(iso, zone).format(DateTimeFormatter.ofPattern("d MMM yyyy · HH:mm", locale))
    }.getOrDefault(iso)
}

@Composable
internal fun ActualValueRow(label: String, value: String, preview: (@Composable () -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().heightIn(min = 46.dp).padding(horizontal = 14.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(0.42f), color = MaterialTheme.colorScheme.onSurfaceVariant,
            fontSize = 14.sp, lineHeight = 19.sp)
        preview?.invoke()
        Text(value, Modifier.weight(0.58f), textAlign = TextAlign.End,
            color = MaterialTheme.colorScheme.onSurface, fontWeight = FontWeight.Medium,
            fontSize = 14.sp, lineHeight = 19.sp)
    }
}

@Composable
internal fun ActualEmployeeRow(label: String, name: String, local: Boolean) {
    if (name.isBlank() && !local) return
    FlightFormDivider()
    ActualValueRow(label, if (name.isNotBlank()) name else stringResource(R.string.flight_actuals_you))
}

@Composable
internal fun ActualRemarksRow(remarks: String?) {
    if (remarks.isNullOrBlank()) return
    FlightFormDivider()
    val fiveLines = with(LocalDensity.current) { 100.sp.toDp() }
    Text(remarks, Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 10.dp)
        .heightIn(max = fiveLines).verticalScroll(rememberScrollState()),
        fontSize = 14.sp, lineHeight = 20.sp, color = MaterialTheme.colorScheme.onSurface)
}
