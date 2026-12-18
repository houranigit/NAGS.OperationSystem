package com.nags.operations.ui.flights

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.nags.operations.R
import com.nags.operations.data.FlightDepartureSubmission
import java.time.ZoneId

@Composable
internal fun FlightDepartureSummary(departure: FlightDepartureSubmission, zone: ZoneId, signaturePreview: ByteArray? = null) {
    Column {
        ActualValueRow(stringResource(R.string.operations_actual_departure), actualFormTime(departure.atd, zone))
        ActualEmployeeRow(stringResource(R.string.detail_departed_by), departure.handledByEmployee.fullName, departure.id.isBlank())
        ActualRemarksRow(departure.remarks)
        if (departure.hasSignature) {
            FlightFormDivider()
            val signature = rememberSignatureBitmap(signaturePreview)
            ActualValueRow(stringResource(R.string.actual_signature), stringResource(R.string.actual_signed)) {
                if (signature != null) Image(signature, stringResource(R.string.operations_signature_title),
                    Modifier.size(width = 88.dp, height = 34.dp), contentScale = ContentScale.Fit)
            }
        }
    }
}
