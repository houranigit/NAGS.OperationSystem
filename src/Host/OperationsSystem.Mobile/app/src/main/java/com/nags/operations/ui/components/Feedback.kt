package com.nags.operations.ui.components

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ErrorOutline
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.WarningAmber
import androidx.compose.material.icons.filled.Inbox
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.outlined.CloudOff
import androidx.compose.material.icons.outlined.History
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import com.nags.operations.R

@Composable
fun ErrorState(
    message: String,
    modifier: Modifier = Modifier,
    title: String = "Couldn't load",
    icon: ImageVector = Icons.Default.ErrorOutline,
    onRetry: (() -> Unit)? = null,
    retryLabel: String = "Try again",
) {
    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 24.dp, vertical = 32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(
            modifier = Modifier
                .size(72.dp)
                .background(
                    MaterialTheme.colorScheme.errorContainer.copy(alpha = 0.18f),
                    shape = RoundedCornerShape(36.dp),
                ),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                icon,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.error,
                modifier = Modifier.size(36.dp),
            )
        }
        Text(
            title,
            style = MaterialTheme.typography.titleMedium,
            color = MaterialTheme.colorScheme.onSurface,
            textAlign = TextAlign.Center,
        )
        Text(
            message,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
        )
        if (onRetry != null) {
            Spacer(Modifier.height(4.dp))
            TextButton(onClick = onRetry) {
                Icon(Icons.Default.Refresh, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(6.dp))
                Text(retryLabel)
            }
        }
    }
}

@Composable
fun EmptyState(
    title: String,
    message: String = "",
    modifier: Modifier = Modifier,
    icon: ImageVector = Icons.Default.Inbox,
    actionLabel: String? = null,
    onAction: (() -> Unit)? = null,
) {
    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(start = 12.dp, top = 56.dp, end = 12.dp, bottom = 18.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Icon(
            icon,
            contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.size(26.dp),
        )
        Text(
            title,
            style = MaterialTheme.typography.titleMedium,
            textAlign = TextAlign.Center,
            color = MaterialTheme.colorScheme.onSurface,
        )
        if (message.isNotEmpty()) Text(
            message,
            modifier = Modifier.widthIn(max = 260.dp),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
        )
        if (actionLabel != null && onAction != null) {
            TextButton(onClick = onAction) { Text(actionLabel) }
        }
    }
}

@Composable
fun InlineErrorBanner(
    message: String,
    modifier: Modifier = Modifier,
    icon: ImageVector = Icons.Default.ErrorOutline,
    onRetry: (() -> Unit)? = null,
    onDismiss: (() -> Unit)? = null,
) {
    InlineNotice(message, modifier, InlineNoticeKind.Error, onRetry, onDismiss, icon)
}

enum class InlineNoticeKind { Info, Warning, Error, Connection }

@Composable
internal fun ConnectionNotice(
    message: String,
    modifier: Modifier = Modifier,
    offline: Boolean = true,
    dismissible: Boolean = true,
) {
    val title = stringResource(if (offline) R.string.sync_center_offline else R.string.connection_saved_copy)
    val accent = MaterialTheme.colorScheme.tertiary
    InlineNotice(
        message = buildAnnotatedString {
            withStyle(SpanStyle(color = accent, fontWeight = FontWeight.SemiBold)) { append(title) }
            append('\n')
            append(message)
        },
        modifier = modifier,
        kind = InlineNoticeKind.Connection,
        icon = if (offline) Icons.Outlined.CloudOff else Icons.Outlined.History,
        dismissible = dismissible,
    )
}

/** Dismissal belongs to this message instance; it never clears the underlying failure or saved work. */
@Composable
fun InlineNotice(
    message: String,
    modifier: Modifier = Modifier,
    kind: InlineNoticeKind = InlineNoticeKind.Info,
    onRetry: (() -> Unit)? = null,
    onDismiss: (() -> Unit)? = null,
    icon: ImageVector? = null,
) = InlineNotice(AnnotatedString(message), modifier, kind, onRetry, onDismiss, icon)

@Composable
internal fun InlineNotice(
    message: AnnotatedString,
    modifier: Modifier = Modifier,
    kind: InlineNoticeKind = InlineNoticeKind.Info,
    onRetry: (() -> Unit)? = null,
    onDismiss: (() -> Unit)? = null,
    icon: ImageVector? = null,
    dismissible: Boolean = true,
) {
    var dismissed by rememberSaveable(message.text, kind) { mutableStateOf(false) }
    val accent = when (kind) {
        InlineNoticeKind.Error -> MaterialTheme.colorScheme.error
        InlineNoticeKind.Connection -> MaterialTheme.colorScheme.tertiary
        InlineNoticeKind.Warning -> MaterialTheme.colorScheme.onSurfaceVariant
        InlineNoticeKind.Info -> MaterialTheme.colorScheme.onSurfaceVariant
    }
    val background = when (kind) {
        InlineNoticeKind.Error -> MaterialTheme.colorScheme.errorContainer.copy(alpha = 0.35f)
        InlineNoticeKind.Connection -> accent.copy(alpha = 0.09f)
        else -> MaterialTheme.colorScheme.surfaceContainerHigh
    }
    AnimatedVisibility(
        visible = message.isNotBlank() && !dismissed,
        enter = fadeIn(tween(160)),
        exit = if (kind == InlineNoticeKind.Connection) fadeOut(tween(120)) + shrinkVertically(tween(180))
            else fadeOut(tween(120)),
    ) {
        Row(
            modifier = modifier
                .fillMaxWidth()
                .background(background, RoundedCornerShape(12.dp))
                .semantics { liveRegion = LiveRegionMode.Polite }
                .padding(start = 12.dp, end = if (dismissible) 0.dp else 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Icon(
                icon ?: when (kind) {
                    InlineNoticeKind.Connection -> Icons.Outlined.CloudOff
                    InlineNoticeKind.Info -> Icons.Default.Info
                    InlineNoticeKind.Warning -> Icons.Default.WarningAmber
                    InlineNoticeKind.Error -> Icons.Default.ErrorOutline
                },
                contentDescription = null,
                tint = accent,
                modifier = Modifier.size(if (kind == InlineNoticeKind.Connection) 18.dp else 16.dp),
            )
            Text(
                message,
                modifier = Modifier.weight(1f).padding(vertical = 8.dp),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurface,
            )
            if (onRetry != null) {
                TextButton(onClick = onRetry, contentPadding = PaddingValues(horizontal = 8.dp)) {
                    Text(stringResource(R.string.notice_retry), style = MaterialTheme.typography.bodySmall)
                }
            }
            if (dismissible) IconButton(onClick = { dismissed = true; onDismiss?.invoke() }, modifier = Modifier.size(48.dp)) {
                Icon(Icons.Default.Close, stringResource(R.string.notice_dismiss), Modifier.size(16.dp), tint = accent)
            }
        }
    }
}
