package com.nags.operations.ui.home

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.outlined.Logout
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.ui.components.HeaderStationClock
import com.nags.operations.ui.components.HeaderStatusIndicator
import com.nags.operations.ui.components.avatarInitials
import com.nags.operations.ui.components.customerDisplayName
import com.nags.operations.ui.theme.AppThemeMode
import com.nags.operations.ui.theme.BrandRed
import com.nags.operations.ui.theme.LocalAppAppearance

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun EmployeeProfile(
    state: MainHeaderState,
    unread: Int,
    onNotifications: () -> Unit,
    onPassword: () -> Unit,
    onSettings: () -> Unit,
    onHistory: () -> Unit,
    onSync: () -> Unit,
    onLogout: () -> Unit,
) {
    var appearanceOpen by rememberSaveable { mutableStateOf(false) }
    val appearance = LocalAppAppearance.current
    val colors = MaterialTheme.colorScheme
    val name = state.displayName?.takeIf { it.isNotBlank() } ?: stringResource(R.string.account_title)
    val border = BorderStroke(0.7.dp, colors.outlineVariant.copy(alpha = 0.8f))
    val sync = when {
        state.reviewCount > 0 -> stringResource(R.string.profile_review_count, state.reviewCount)
        state.pendingCount > 0 -> stringResource(R.string.profile_pending_count, state.pendingCount)
        else -> stringResource(when (state.syncStatus) {
            MainHeaderSyncStatus.Synced -> R.string.profile_synced
            MainHeaderSyncStatus.Syncing -> R.string.home_status_syncing
            MainHeaderSyncStatus.SyncError -> R.string.home_status_sync_error
            MainHeaderSyncStatus.Loading -> R.string.home_status_loading
            MainHeaderSyncStatus.Offline -> R.string.sync_center_offline
            else -> R.string.sync_center_online
        })
    }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp)
        .padding(top = 8.dp, bottom = 90.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween) {
            Surface(shape = CircleShape, border = border) {
                Row(Modifier.heightIn(min = 42.dp).padding(horizontal = 13.dp),
                    horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Outlined.LocationOn, null, Modifier.size(18.dp), tint = colors.primary)
                    Text(state.stationCode ?: stringResource(R.string.home_station_unavailable),
                        fontSize = 15.sp, fontWeight = FontWeight.Bold)
                    VerticalDivider(Modifier.height(16.dp).padding(horizontal = 3.dp))
                    HeaderStationClock(state.stationTimeZoneId,
                        MaterialTheme.typography.bodyMedium.copy(fontSize = 15.sp, fontWeight = FontWeight.Medium))
                }
            }
            val inbox = if (unread > 0) pluralStringResource(R.plurals.notifications_bell_with_count, unread, unread)
                else stringResource(R.string.notifications_bell)
            BadgedBox(badge = { Box(Modifier.offset(x = (-6).dp, y = 6.dp)) { NotificationCount(unread) } }) {
                Surface(onClick = onNotifications, shape = CircleShape, border = border) {
                    Icon(Icons.Outlined.NotificationsNone, inbox, modifier = Modifier.padding(11.dp).size(24.dp))
                }
            }
        }
        Spacer(Modifier.height(12.dp))
        Box(Modifier.size(100.dp).background(Brush.linearGradient(listOf(Color(0xFFAC3338), BrandRed)), CircleShape),
            contentAlignment = Alignment.Center) {
            Text(avatarInitials(name), color = Color.White, fontSize = 37.sp, lineHeight = 43.sp,
                fontWeight = FontWeight.SemiBold, maxLines = 1)
        }
        Text(name, modifier = Modifier.padding(top = 15.dp), fontWeight = FontWeight.Bold, fontSize = 24.sp,
            letterSpacing = (-0.6).sp, lineHeight = 29.sp, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        state.manpowerTypeName?.takeIf { it.isNotBlank() }?.let { type ->
            Text(customerDisplayName(type), Modifier.padding(top = 3.dp), style = MaterialTheme.typography.bodyMedium,
                color = colors.onSurfaceVariant)
        }
        Spacer(Modifier.height(24.dp))
        Surface(shape = RoundedCornerShape(20.dp), border = border) {
            Column {
                ProfileLink(Icons.Outlined.Key, stringResource(R.string.profile_password), onPassword)
                ProfileDivider()
                ProfileLink(Icons.Outlined.NotificationsNone, stringResource(R.string.profile_notifications), onSettings)
                ProfileDivider()
                ProfileLink(Icons.Outlined.Contrast, stringResource(R.string.profile_appearance), { appearanceOpen = true },
                    appearanceLabel(appearance.mode))
            }
        }
        Spacer(Modifier.height(14.dp))
        Surface(shape = RoundedCornerShape(20.dp), border = border) {
            Column {
                ProfileLink(Icons.Outlined.History, stringResource(R.string.profile_history_title), onHistory)
                ProfileDivider()
                ProfileLink(Icons.Outlined.Sync, stringResource(R.string.profile_sync_hub), onSync, sync, state)
            }
        }
        Spacer(Modifier.height(14.dp))
        Surface(shape = RoundedCornerShape(20.dp), border = border, onClick = onLogout) {
            Row(Modifier.fillMaxWidth().heightIn(min = 52.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)) {
                Icon(Icons.AutoMirrored.Outlined.Logout, null, Modifier.size(21.dp), tint = colors.error)
                Text(stringResource(R.string.profile_logout_title), color = colors.error,
                    fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            }
        }
    }
    if (appearanceOpen) {
        ModalBottomSheet(onDismissRequest = { appearanceOpen = false }, containerColor = colors.surface) {
            Column(Modifier.padding(horizontal = 20.dp).padding(bottom = 20.dp)) {
                Text(stringResource(R.string.profile_appearance), style = MaterialTheme.typography.titleLarge,
                    fontWeight = FontWeight.Bold, modifier = Modifier.padding(bottom = 12.dp))
                AppThemeMode.entries.forEach { mode ->
                    val active = appearance.mode == mode
                    val icon = when (mode) {
                        AppThemeMode.Light -> Icons.Outlined.LightMode
                        AppThemeMode.Dark -> Icons.Outlined.DarkMode
                        AppThemeMode.System -> Icons.Outlined.Contrast
                    }
                    Row(Modifier.fillMaxWidth().clickable(role = Role.RadioButton) {
                        appearance.onChange(mode)
                        appearanceOpen = false
                    }.heightIn(min = 52.dp), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Icon(icon, null, Modifier.size(21.dp))
                        Text(appearanceLabel(mode), Modifier.weight(1f),
                            fontWeight = if (active) FontWeight.Bold else FontWeight.Medium)
                        if (active) Icon(Icons.Outlined.Check, null, tint = colors.primary)
                    }
                }
            }
        }
    }
}

@Composable
private fun appearanceLabel(mode: AppThemeMode) = stringResource(when (mode) {
    AppThemeMode.System -> R.string.profile_theme_system
    AppThemeMode.Light -> R.string.profile_theme_light
    AppThemeMode.Dark -> R.string.profile_theme_dark
})

@Composable
private fun ProfileDivider() = HorizontalDivider(Modifier.padding(start = 52.dp, end = 16.dp), thickness = 0.7.dp)

@Composable
private fun ProfileLink(icon: ImageVector, label: String, onClick: () -> Unit, value: String? = null,
    sync: MainHeaderState? = null) {
    val colors = MaterialTheme.colorScheme
    Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onClick).heightIn(min = 52.dp)
        .padding(horizontal = 16.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, Modifier.size(22.dp))
        Text(label, Modifier.padding(start = 14.dp).weight(1f), fontWeight = FontWeight.Medium, fontSize = 15.5.sp,
            lineHeight = 20.sp, letterSpacing = (-0.18).sp)
        if (sync != null) HeaderStatusIndicator(sync.syncStatus, sync.isOnline, Modifier.padding(end = 4.dp))
        if (value != null) Text(value, Modifier.widthIn(max = 115.dp).padding(end = 6.dp),
            color = colors.onSurfaceVariant, fontSize = 13.sp, lineHeight = 16.sp)
        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(18.dp), tint = colors.onSurfaceVariant)
    }
}
