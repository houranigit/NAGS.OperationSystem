package com.nags.operations.ui.flights

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CalendarMonth
import androidx.compose.material.icons.filled.FlightTakeoff
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.data.FlightDepartureSubmission
import com.nags.operations.ui.util.formatIsoDateForDisplay
import com.nags.operations.ui.util.formatIsoTimeForDisplay
import java.time.ZoneId

/** Saved departure details remain at the departure section in their own card. */
@Composable
internal fun FlightDepartureSummary(departure: FlightDepartureSubmission, zone: ZoneId, signaturePreview: ByteArray? = null) {
    val signature = rememberSignatureBitmap(signaturePreview.takeIf { departure.hasSignature })
    val signatureDescription = stringResource(R.string.operations_signature_title)
    val labelStyle = MaterialTheme.typography.labelSmall
    val valueStyle = MaterialTheme.typography.titleLarge.copy(fontSize = 18.sp, lineHeight = 22.sp,
        fontWeight = FontWeight.Bold, fontFeatureSettings = "tnum")
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            val customerSignature: @Composable (Modifier) -> Unit = { modifier ->
                Column(modifier, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(stringResource(R.string.departure_actual_details), style = labelStyle,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                    val signatureHeight = with(LocalDensity.current) { 44.sp.toDp() }
                    val signatureWidth = with(LocalDensity.current) { 160.sp.toDp() }
                    Box(Modifier.fillMaxWidth().height(signatureHeight),
                        contentAlignment = Alignment.CenterStart) {
                        if (signature != null) Image(signature, signatureDescription, Modifier.width(signatureWidth).height(signatureHeight),
                            contentScale = ContentScale.Fit, alignment = Alignment.CenterStart)
                        else if (departure.hasSignature) Text(stringResource(R.string.operations_signature_saved),
                            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        else Text("-", style = valueStyle, maxLines = 1)
                    }
                }
            }
            val time: @Composable (Modifier) -> Unit = { modifier ->
                Column(modifier, horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Filled.FlightTakeoff, null, Modifier.size(14.dp), tint =
                            if (MaterialTheme.colorScheme.surface.luminance() < 0.5f) Color(0xFF81C995) else Color(0xFF248A3D))
                        Text(stringResource(R.string.operations_atd_short), style = labelStyle,
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    Text(formatIsoTimeForDisplay(departure.atd, zone), style = valueStyle, maxLines = 1)
                    Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Outlined.CalendarMonth, null, Modifier.size(14.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                        Text(formatIsoDateForDisplay(departure.atd, zone), style = labelStyle, textAlign = TextAlign.End,
                            color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
            if (maxWidth < 260.dp * LocalDensity.current.fontScale) {
                Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    customerSignature(Modifier.fillMaxWidth())
                    time(Modifier.align(Alignment.End))
                }
            } else Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.Top) {
                customerSignature(Modifier.weight(1f))
                time(Modifier)
            }
        }
        departure.remarks?.takeIf { it.isNotBlank() }?.let { remarks ->
            val label = stringResource(R.string.flight_form_remarks)
            val quoted = stringResource(R.string.arrival_quoted_remarks, remarks)
            Text(buildAnnotatedString {
                append(label); append(": ")
                withStyle(SpanStyle(fontStyle = FontStyle.Italic)) { append(quoted) }
            }, Modifier.fillMaxWidth(), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
