package com.nags.operations.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nags.operations.R
import com.nags.operations.ui.theme.BrandRed
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.flow
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

@Composable
internal fun HeaderStationClock(zoneId: String?, style: TextStyle) {
    val unavailable = stringResource(R.string.home_time_unavailable)
    val clock = remember(zoneId, unavailable) {
        flow {
            val zone = zoneId?.let { runCatching { ZoneId.of(it) }.getOrNull() }
            if (zone == null) emit(unavailable) else {
                val formatter = DateTimeFormatter.ofPattern("HH:mm", Locale.ROOT).withZone(zone)
                while (true) {
                    val now = Instant.now()
                    emit(formatter.format(now))
                    delay(60_000L - now.toEpochMilli() % 60_000L)
                }
            }
        }
    }
    val time by clock.collectAsStateWithLifecycle(initialValue = unavailable)
    val description = stringResource(R.string.home_station_local_time, time)
    Text(time, modifier = Modifier.semantics { contentDescription = description }, style = style,
        color = MaterialTheme.colorScheme.onSurface, maxLines = 1)
}

@Composable
fun AppProfileAvatar(displayName: String?, modifier: Modifier = Modifier, size: Dp = 36.dp) {
    Box(modifier.size(size).background(BrandRed, CircleShape),
        contentAlignment = Alignment.Center) {
        Text(avatarInitials(displayName.orEmpty()), modifier = Modifier.clearAndSetSemantics {}, style = MaterialTheme.typography.titleSmall.copy(
            fontSize = if (size >= 48.dp) 20.sp else 13.sp, fontWeight = FontWeight.SemiBold),
            color = Color.White, maxLines = 1, softWrap = false)
    }
}
