package com.nags.operations.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.text.Normalizer

private val AvatarPalette = listOf(
    Color(0xFFFFE9E9) to Color(0xFF7E1414),
    Color(0xFFE7F1FF) to Color(0xFF285A91),
    Color(0xFFE0F3ED) to Color(0xFF245F50),
    Color(0xFFFFF0D6) to Color(0xFF88500B),
    Color(0xFFEEE8FF) to Color(0xFF64438F),
    Color(0xFFDFF1F6) to Color(0xFF285F70),
    Color(0xFFEBEFF5) to Color(0xFF46546A),
    Color(0xFFFFE9DD) to Color(0xFF8C4325),
)
private val LightFlightPalette = listOf(
    Color(0xFFDAE9FD) to Color(0xFF284D79),
    Color(0xFFEBE4FC) to Color(0xFF563D80),
    Color(0xFFDCF1E7) to Color(0xFF275C4B),
    Color(0xFFFCE4D2) to Color(0xFF784427),
    Color(0xFFFCE0E6) to Color(0xFF863651),
)
private val DarkFlightPalette = listOf(
    Color(0xFF314B6D) to Color(0xFFC9E4FF),
    Color(0xFF503F6A) to Color(0xFFE5D6FF),
    Color(0xFF275145) to Color(0xFFC3F4DD),
    Color(0xFF614030) to Color(0xFFFFDCC2),
    Color(0xFF5D3543) to Color(0xFFFFCEDC),
)
private val NameSeparators = Regex("[\\p{Z}\\s]+")

/**
 * Compact visual summary; colorOffset keeps expanded rows aligned with their stack position.
 * Callers can expose the full roster or service list on expansion.
 */
@Composable
fun InitialsAvatarStack(
    names: List<String>,
    modifier: Modifier = Modifier,
    maxVisible: Int = 4,
    avatarSize: Dp = 32.dp,
    colorOffset: Int = 0,
    flightPalette: Boolean = false,
) {
    if (names.isEmpty()) return
    val visibleNames = names.take(maxVisible.coerceAtLeast(1))
    val remaining = names.size - visibleNames.size
    val size = avatarSize.coerceAtLeast(20.dp)
    val outline = MaterialTheme.colorScheme.surface
    val dark = outline.luminance() < .5f
    val palette = when {
        !flightPalette -> AvatarPalette
        dark -> DarkFlightPalette
        else -> LightFlightPalette
    }
    Row(
        modifier = modifier.clearAndSetSemantics {
            contentDescription = names.joinToString(", ") { it.trim().ifEmpty { "?" } }
        },
        horizontalArrangement = Arrangement.spacedBy(-size * if (flightPalette) .2f else .28f),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        visibleNames.forEachIndexed { index, name ->
            val (background, foreground) = palette[Math.floorMod(colorOffset + index, palette.size)]
            InitialsAvatar(avatarInitials(name), size, background, foreground, outline)
        }
        if (remaining > 0) {
            val (background, foreground) = if (flightPalette) {
                (if (dark) Color(0xFF363D47) else Color(0xFFE9EDF4)) to MaterialTheme.colorScheme.onSurface
            } else AvatarPalette[Math.floorMod(colorOffset + visibleNames.size, AvatarPalette.size)]
            InitialsAvatar("+$remaining", size, background, foreground, outline)
        }
    }
}

@Composable
private fun InitialsAvatar(text: String, size: Dp, background: Color, foreground: Color, outline: Color) {
    Box(
        Modifier.size(size).background(background, CircleShape).border(2.dp, outline, CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        Text(text, color = foreground, fontWeight = FontWeight.SemiBold,
            fontSize = (size.value * if (text.codePointCount(0, text.length) > 3) 0.30f else 0.36f).sp,
            maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** Uses Unicode code points so a supplementary letter never becomes half a surrogate pair. */
internal fun avatarInitials(name: String): String {
    val words = Normalizer.normalize(name.trim(), Normalizer.Form.NFC)
        .split(NameSeparators)
        .map { word -> word.codePoints().filter { Character.isLetterOrDigit(it) }.toArray() }
        .filter { it.isNotEmpty() }
    if (words.isEmpty()) return "?"
    val initials = if (words.size == 1) words.first().take(2)
        else listOf(words.first().first(), words.last().first())
    return buildString {
        initials.forEach { appendCodePoint(Character.toUpperCase(it)) }
    }
}
