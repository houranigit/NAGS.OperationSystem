package com.nags.operations.ui.components

import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.FlightTakeoff
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.withContext

@Composable
internal fun CustomerLogo(
    customerId: String?,
    load: (String) -> Flow<ByteArray?>,
    modifier: Modifier = Modifier,
    customerName: String? = null,
) {
    val targetPixels = with(LocalDensity.current) { 36.dp.roundToPx() }.coerceAtLeast(1)
    var bitmap by remember(customerId, load, targetPixels) { mutableStateOf<ImageBitmap?>(null) }
    LaunchedEffect(customerId, load, targetPixels) {
        if (customerId.isNullOrBlank()) return@LaunchedEffect
        try {
            load(customerId).collectLatest { bytes ->
                bitmap = if (bytes == null) null else withContext(Dispatchers.Default) { decodeLogo(bytes, targetPixels) }
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            bitmap = null
        }
    }
    val image = bitmap
    Box(
        modifier = modifier.clip(RoundedCornerShape(10.dp))
            .background(if (image == null) MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.5f)
                else if (customerName == null) MaterialTheme.colorScheme.surface else Color.White)
            .then(if (customerName == null) Modifier else Modifier.border(1.dp,
                MaterialTheme.colorScheme.onSurface.copy(alpha = .06f), RoundedCornerShape(10.dp))),
        contentAlignment = Alignment.Center,
    ) {
        if (image != null) {
            Image(bitmap = image, contentDescription = null, contentScale = ContentScale.Fit,
                modifier = Modifier.fillMaxSize().padding(if (customerName == null) 0.dp else 3.dp))
        } else if (customerName == null) {
            Icon(Icons.Default.FlightTakeoff, null, tint = MaterialTheme.colorScheme.primary,
                modifier = Modifier.size(23.dp))
        } else {
            Text(avatarInitials(customerName), color = MaterialTheme.colorScheme.primary,
                fontSize = 14.sp, fontWeight = FontWeight.Bold, maxLines = 1)
        }
    }
}

private fun decodeLogo(bytes: ByteArray, targetPixels: Int): ImageBitmap? {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    val longestSide = maxOf(bounds.outWidth, bounds.outHeight)
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
    var sampleSize = 1
    while (longestSide.toLong() / sampleSize > targetPixels * 2L) sampleSize *= 2
    return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply {
        inSampleSize = sampleSize
    })?.asImageBitmap()
}

private val nameWords = Regex("""\p{L}+""")
private val customerBrandCase = mapOf("GETJET" to "GetJet", "INDIGO" to "IndiGo",
    "INTERGLOBE" to "InterGlobe", "UAB" to "UAB", "UPS" to "UPS", "DHL" to "DHL", "KLM" to "KLM")

/** Only format all-caps catalog strings. Never change the stored name or a mixed-case brand. */
internal fun customerDisplayName(name: String): String {
    val trimmed = name.trim()
    if (trimmed != trimmed.uppercase()) return trimmed
    return nameWords.replace(trimmed) { word ->
        customerBrandCase[word.value] ?: word.value.lowercase().replaceFirstChar { it.titlecase() }
    }
}
