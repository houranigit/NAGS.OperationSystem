package com.nags.operations.ui.home

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.layout.layout
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import kotlin.math.roundToInt
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.ui.components.avatarInitials
import com.nags.operations.ui.theme.BrandRed
import com.nags.operations.ui.theme.isDark

@Composable
internal fun NotificationCount(count: Int) {
    if (count > 0) {
        Badge(containerColor = Color(0xFFD52335), contentColor = Color.White) {
            Text(if (count > 99) "99+" else count.toString(), fontSize = 10.sp,
                lineHeight = 12.sp, fontWeight = FontWeight.Bold)
        }
    }
}

@Composable
internal fun MainBottomNavigation(
    selectedPage: Int,
    onSelectPage: (Int) -> Unit,
    displayName: String?,
    modifier: Modifier = Modifier,
    unreadNotifications: Int = 0,
    collapseFraction: Float = 0f,
) {
    val colors = MaterialTheme.colorScheme
    val icons = listOf(Icons.Outlined.PersonOutline, Icons.Outlined.FlightTakeoff,
        Icons.Outlined.Handyman, Icons.Outlined.Share, Icons.Outlined.PersonOutline)
    val labels = listOf(R.string.feed_my_flights, R.string.home_nav_flights, R.string.dock_non_flights,
        R.string.dock_requests, R.string.dock_profile)
    val expansion by animateFloatAsState(1f - collapseFraction, spring(dampingRatio = 1f, stiffness = 680f), visibilityThreshold = .001f,
        label = "Dock size")
    val surface = if (colors.isDark) Color(0xFF252525) else colors.surface
    val inactive = if (colors.isDark) Color(0xFFBCBCBC) else Color(0xFF5C4B4D)
    BoxWithConstraints(modifier.padding(horizontal = 8.dp)) {
        val expandedWidth = minOf(maxWidth, 316.dp)
        val activeGap = 4.dp + (if (expandedWidth < 306.dp) 0.dp else 4.dp) * expansion
        val dockWidth = 228.dp + (expandedWidth - 228.dp) * expansion + activeGap * 2
        val highlightHeight = 36.dp + 4.dp * expansion
        val showLabel = expandedWidth >= 262.dp && LocalDensity.current.fontScale < 1.6f
        Row(Modifier.width(dockWidth).height(48.dp + 6.dp * expansion)
            .shadow(6.dp, CircleShape).background(surface.copy(alpha = 0.56f + 0.44f * expansion), CircleShape)
            .padding(horizontal = 4.dp).selectableGroup(), verticalAlignment = Alignment.CenterVertically) {
            labels.forEachIndexed { index, resource ->
                val label = stringResource(resource)
                val selected = selectedPage == index
                val count = if (index == ProfilePage && !selected) unreadNotifications else 0
                val description = if (count > 0) label + ", " +
                    pluralStringResource(R.plurals.notifications_bell_with_count, count, count) else label
                val active by animateFloatAsState(if (selected) 1f else 0f,
                    animationSpec = spring(dampingRatio = 1f, stiffness = 640f), label = "Active destination width")
                val extra = if (showLabel) active * expansion else 0f
                val highlight by animateColorAsState(if (selected) colors.primary else Color.Transparent, label = "Selection")
                val tint = if (selected) colors.onPrimary else inactive
                if (index > 0) Spacer(Modifier.width(activeGap * active))
                Box(Modifier.weight(1f + extra * 1.34f).fillMaxHeight()
                    .clip(CircleShape)
                    .selectable(selected, role = Role.Tab, onClick = { onSelectPage(index) })
                    .clearAndSetSemantics { contentDescription = description },
                    contentAlignment = Alignment.Center) {
                    Row(Modifier.height(highlightHeight).widthIn(min = highlightHeight).background(highlight, CircleShape),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
                        // Keep the full tab tappable and let the side gaps shrink before the label.
                        val sideGap = Modifier.weight(1f, fill = false).width(8.dp * extra)
                        Spacer(sideGap)
                        if (index == ProfilePage) {
                            BadgedBox(badge = { NotificationCount(count) }) {
                                Box(Modifier.size(29.dp).background(if (selected) Color.White else BrandRed, CircleShape),
                                    contentAlignment = Alignment.Center) {
                                    Text(avatarInitials(displayName.orEmpty()), color = if (selected) BrandRed else Color.White,
                                        fontSize = 10.sp, lineHeight = 12.sp, fontWeight = FontWeight.Bold, maxLines = 1)
                                }
                            }
                        } else {
                            Icon(icons[index], null, Modifier.size(21.dp + 2.dp * expansion), tint = tint)
                        }
                        if (extra > 0f) {
                            Text(label, modifier = Modifier.clipToBounds()
                                .layout { measurable, constraints ->
                                    // Reveal the label at its full text size, keeping the icon centered throughout.
                                    val text = measurable.measure(constraints.copy(minWidth = 0, maxWidth = Constraints.Infinity))
                                    val width = (text.width * extra).roundToInt().coerceAtMost(constraints.maxWidth)
                                    layout(width, text.height) { text.placeRelative(0, 0) }
                                }
                                .graphicsLayer { alpha = extra }.padding(start = 6.dp, end = 2.dp),
                                maxLines = 1, overflow = TextOverflow.Clip,
                                letterSpacing = (-0.15).sp, fontSize = if (expandedWidth < 306.dp) 11.5.sp else 12.sp, fontWeight = FontWeight.SemiBold,
                                color = tint, lineHeight = 17.sp)
                        }
                        Spacer(sideGap)
                    }
                }
                if (index < labels.lastIndex) Spacer(Modifier.width(activeGap * active))
            }
        }
    }
}
