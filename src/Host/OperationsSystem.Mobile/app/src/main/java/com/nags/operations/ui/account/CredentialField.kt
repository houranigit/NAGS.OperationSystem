package com.nags.operations.ui.account

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R

@Composable
internal fun CredentialField(
    label: String,
    hint: String,
    icon: ImageVector,
    value: String,
    onChange: (String) -> Unit,
    enabled: Boolean,
    modifier: Modifier = Modifier,
    keyboard: KeyboardType = KeyboardType.Password,
    error: String? = null,
    isError: Boolean = error != null,
    onDone: (() -> Unit)? = null,
) {
    val colors = MaterialTheme.colorScheme
    var visible by remember { mutableStateOf(false) }
    val password = keyboard == KeyboardType.Password
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(7.dp)) {
        Text(label, Modifier.padding(start = 3.dp), style = MaterialTheme.typography.bodyMedium,
            fontWeight = FontWeight.SemiBold)
        OutlinedTextField(
            value, onChange, modifier.fillMaxWidth().semantics { contentDescription = label },
            enabled = enabled, singleLine = true, isError = isError,
            shape = RoundedCornerShape(15.dp),
            placeholder = { Text(hint, fontSize = 14.sp, color = colors.onSurfaceVariant) },
            leadingIcon = { Icon(icon, null, Modifier.size(20.dp)) },
            trailingIcon = if (!password) null else ({
                IconButton(onClick = { visible = !visible }, enabled = enabled) {
                    Icon(if (visible) Icons.Outlined.VisibilityOff else Icons.Outlined.Visibility,
                        stringResource(if (visible) R.string.password_hide else R.string.password_show),
                        Modifier.size(21.dp), tint = if (visible) colors.primary else colors.onSurfaceVariant)
                }
            }),
            visualTransformation = if (password && !visible) PasswordVisualTransformation() else VisualTransformation.None,
            keyboardOptions = KeyboardOptions(keyboardType = keyboard,
                imeAction = if (onDone == null) ImeAction.Next else ImeAction.Done, autoCorrectEnabled = false),
            keyboardActions = KeyboardActions(onDone = { onDone?.invoke() }),
            colors = OutlinedTextFieldDefaults.colors(
                unfocusedContainerColor = colors.surface, focusedContainerColor = colors.surface,
                disabledContainerColor = colors.surface, errorContainerColor = colors.surface,
                unfocusedBorderColor = colors.outlineVariant.copy(alpha = .65f),
                focusedLeadingIconColor = colors.primary,
            ),
        )
        if (error != null) Text(error, color = colors.error, style = MaterialTheme.typography.bodySmall)
    }
}

@Composable
internal fun CredentialAction(label: String, enabled: Boolean, busy: Boolean, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Button(onClick, enabled = enabled && !busy, shape = RoundedCornerShape(14.dp),
        modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp),
        colors = ButtonDefaults.buttonColors(disabledContainerColor = colors.primary.copy(alpha = if (busy) .85f else .55f),
            disabledContentColor = colors.onPrimary)) {
        if (busy) {
            CircularProgressIndicator(Modifier.size(18.dp), color = colors.onPrimary, strokeWidth = 2.dp)
            Spacer(Modifier.width(10.dp))
        }
        Text(label, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
    }
}
