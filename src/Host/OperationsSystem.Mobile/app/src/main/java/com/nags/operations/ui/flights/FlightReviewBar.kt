package com.nags.operations.ui.flights

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.ui.theme.isDark

/** Keeps the form's existing validation and submit handler as the only primary action. */
internal data class FlightReviewBar(
    val title: String,
    val action: String,
    val icon: ImageVector = Icons.Filled.Check,
    val hint: String? = null,
    val tone: ReviewTone = ReviewTone.Success,
    val onDiscard: (() -> Unit)? = null,
    val hideAction: Boolean = false,
    val discardMessage: String? = null,
)

@Composable
internal fun ReviewFooter(review: FlightReviewBar, enabled: Boolean, loading: Boolean, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val neutral = review.tone == ReviewTone.Neutral
    val face = when {
        !enabled && !loading -> FlightFormPillColor
        neutral -> FlightFormGroupColor
        else -> review.tone.tint()
    }
    val ink = when {
        !enabled && !loading -> colors.onSurfaceVariant
        neutral -> colors.primary
        !colors.isDark -> Color.White
        review.tone == ReviewTone.Danger -> Color(0xFF400D10)
        else -> Color(0xFF07311E)
    }
    Column(Modifier.fillMaxWidth().background(colors.surface), horizontalAlignment = Alignment.CenterHorizontally) {
        HorizontalDivider(thickness = 0.7.dp, color = colors.outlineVariant)
        Column(Modifier.widthIn(max = 600.dp).fillMaxWidth().padding(horizontal = 15.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(9.dp)) {
            review.hint?.let {
                Text(it, Modifier.fillMaxWidth(), textAlign = TextAlign.Center, color = colors.onSurfaceVariant,
                    fontSize = 12.sp, lineHeight = 16.sp)
            }
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clip(RoundedCornerShape(15.dp)).background(face)
                .clickable(enabled = enabled && !loading, role = Role.Button, onClick = onClick)
                .padding(horizontal = 12.dp, vertical = 10.dp),
                horizontalArrangement = Arrangement.spacedBy(7.dp, Alignment.CenterHorizontally),
                verticalAlignment = Alignment.CenterVertically) {
                Icon(if (loading) Icons.Outlined.Sync else review.icon, null, Modifier.size(18.dp).flightFormRotating(loading), tint = ink)
                Text(review.action, fontSize = 15.sp, lineHeight = 20.sp, color = ink,
                    textAlign = TextAlign.Center, fontWeight = FontWeight.SemiBold)
            }
        }
    }
}

@Composable
internal fun ReviewConfirmation(title: String, message: String, confirmLabel: String, onConfirm: () -> Unit,
    onDismiss: () -> Unit, destructive: Boolean = false, subject: String? = null) {
    FlightFormModalSheet(title, onDismiss) { close ->
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 15.dp, vertical = 16.dp),
            horizontalAlignment = Alignment.CenterHorizontally) {
            Text(title, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
            if (subject != null) Text(subject, Modifier.padding(top = 12.dp), fontSize = 14.sp, fontWeight = FontWeight.Medium)
            Text(message, Modifier.padding(vertical = 9.dp), fontSize = 13.sp, lineHeight = 19.sp,
                textAlign = TextAlign.Center, color = MaterialTheme.colorScheme.onSurfaceVariant)
            FormSheetAction(confirmLabel, destructive, onConfirm)
            FormSheetAction(stringResource(R.string.flights_cancel), onClick = close)
        }
    }
}
