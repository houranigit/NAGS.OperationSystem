package com.nags.operations.ui.flights

import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalLocale
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
internal fun FlightFormSectionTitle(title: String, modifier: Modifier = Modifier,
    first: Boolean = false, trailing: (@Composable () -> Unit)? = null) {
    Row(modifier.fillMaxWidth().padding(start = 14.dp, end = 14.dp, top = if (first) 6.dp else 12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Text(title.uppercase(LocalLocale.current.platformLocale), Modifier.weight(1f).semantics { heading() },
            fontSize = 11.5.sp, lineHeight = 16.sp, letterSpacing = 0.68.sp,
            fontWeight = FontWeight.Medium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        trailing?.invoke()
    }
}
