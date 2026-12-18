package com.nags.operations.ui.flights

import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.error
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R

/** The field owns scrolling after five lines. The containing form still owns validation and drafts. */
@Composable
internal fun FlightNoteBox(
    value: String,
    onValueChange: (String) -> Unit,
    description: String,
    enabled: Boolean,
    required: Boolean,
    modifier: Modifier = Modifier,
    readOnly: Boolean = false,
    placeholder: String = description,
    nested: Boolean = false,
    limited: Boolean = false,
) {
    val colors = MaterialTheme.colorScheme
    var focused by remember { mutableStateOf(false) }
    val expanded = focused || value.isNotEmpty()
    val height by animateDpAsState(if (expanded) 84.dp else 44.dp, tween(220), label = "Note minimum height")
    val radius by animateDpAsState(if (expanded) 17.dp else 22.dp, tween(200), label = "Note corners")
    val shape = RoundedCornerShape(radius)
    val limitError = if (limited && value.length > 2000) stringResource(R.string.composer_remarks_too_long, value.length) else null
    val outline = when {
        limitError != null -> Modifier.border(1.5.dp, colors.error, shape)
        focused -> Modifier.border(1.5.dp, colors.primary.copy(alpha = 0.62f), shape)
        else -> Modifier
    }
    val hint = when {
        expanded && '\n' in placeholder -> placeholder
        required -> stringResource(R.string.flight_note_required, description)
        placeholder.isBlank() || (!expanded && '\n' in placeholder) -> description
        else -> placeholder
    }
    Column(modifier.fillMaxWidth().alpha(if (enabled) 1f else 0.45f)) {
        BasicTextField(value, onValueChange, modifier = Modifier.fillMaxWidth()
            .flightFormValidationFocus(enabled).flightFormEditableFocus().onFocusChanged { focused = it.isFocused }
            .semantics { contentDescription = description; if (limitError != null) error(limitError) },
            readOnly = readOnly, enabled = enabled, maxLines = 5,
            textStyle = MaterialTheme.typography.bodyMedium.copy(color = colors.onSurface, fontSize = 16.sp, textAlign = TextAlign.Left),
            cursorBrush = SolidColor(colors.primary),
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
            decorationBox = { inner ->
                Row(Modifier.fillMaxWidth().heightIn(min = height)
                    .background(if (nested) FlightFormGround else colors.surface, shape).then(outline)
                    .padding(horizontal = 14.dp, vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Outlined.Edit, null, Modifier.padding(top = 1.dp).size(18.dp),
                        tint = if (focused || required && value.isEmpty()) colors.primary else colors.onSurfaceVariant)
                    Box(Modifier.weight(1f)) {
                        if (value.isEmpty()) Text(hint, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant,
                            maxLines = if (expanded) 3 else 1, overflow = TextOverflow.Ellipsis)
                        inner()
                    }
                }
            })
        if (limited && value.length >= 1800) {
            Text(stringResource(R.string.flight_note_count, value.length), Modifier.align(Alignment.End).padding(top = 3.dp, end = 4.dp),
                style = MaterialTheme.typography.bodySmall, color = if (limitError != null) colors.error else colors.onSurfaceVariant)
        }
    }
}
