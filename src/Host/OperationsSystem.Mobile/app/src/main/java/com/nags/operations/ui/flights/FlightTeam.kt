package com.nags.operations.ui.flights

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.PersonAdd
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nags.operations.R
import com.nags.operations.data.AssignedEmployee
import com.nags.operations.data.FlightDetail
import com.nags.operations.data.StaffCatalogItem
import com.nags.operations.ui.components.FlightTooltip
import com.nags.operations.ui.components.InitialsAvatarStack
import com.nags.operations.ui.components.customerDisplayName

@Composable
internal fun FlightTeam(flight: FlightDetail, staff: List<StaffCatalogItem>, invite: Boolean,
    inviteEnabled: Boolean, onInvite: () -> Unit) {
    val crew = flight.assignedEmployees
    val services = flight.plannedServices
    var expanded by rememberSaveable(flight.id) { mutableStateOf(false) }
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    val accent = MaterialTheme.colorScheme.primary
    val many = crew.size > 1
    val single = services.size <= 1
    val you = stringResource(R.string.flight_actuals_you)
    fun name(employee: AssignedEmployee) = if (employee.staffMemberId.equals(flight.currentStaffMemberId, true)) you
        else customerDisplayName(employee.fullName)
    fun role(employee: AssignedEmployee) = staff.firstOrNull {
        it.id.equals(employee.staffMemberId, true) && it.stationId.equals(flight.stationId, true)
    }?.manpowerTypeName?.takeIf { it.isNotBlank() }?.let(::customerDisplayName)

    FlowRow(Modifier.fillMaxWidth().padding(vertical = 13.dp),
        horizontalArrangement = Arrangement.spacedBy(7.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        SheetHeading(stringResource(R.string.detail_scheduled_services), Modifier.align(Alignment.CenterVertically))
        if (!single) CountLabel(services.size, Modifier.align(Alignment.CenterVertically))
        else {
            Spacer(Modifier.weight(1f))
            val service = services.firstOrNull()
            if (service == null) Text(stringResource(R.string.detail_none_scheduled), color = muted,
                style = MaterialTheme.typography.bodySmall, modifier = Modifier.align(Alignment.CenterVertically))
            else ServiceLabel(service.name)
        }
    }
    if (!single) {
        FlowRow(Modifier.fillMaxWidth().padding(bottom = 13.dp), horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp)) {
            services.forEach { ServiceLabel(it.name) }
        }
    }
    HorizontalDivider()
    Column(Modifier.fillMaxWidth().revealFlightSection(many && expanded)) {
        Row(Modifier.fillMaxWidth().heightIn(min = 50.dp)
            .then(if (many) Modifier.clickable(role = Role.Button) { expanded = !expanded } else Modifier),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                SheetHeading(stringResource(R.string.detail_crew), Modifier.weight(1f, fill = false))
                if (crew.isNotEmpty()) CountLabel(crew.size)
            }
            if (many) {
                Text(stringResource(when {
                    expanded -> R.string.detail_hide
                    crew.size > 3 -> R.string.detail_crew_all
                    else -> R.string.detail_employees_details
                }), fontSize = 13.sp, color = accent, fontWeight = FontWeight.SemiBold)
                DetailChevron(expanded)
            }
        }
        if (many && expanded) {
            if (invite) InvitePerson(true, inviteEnabled, onInvite)
            crew.forEachIndexed { index, employee ->
                TeamMember(employee, index, name(employee), role(employee))
            }
        } else Row(Modifier.fillMaxWidth().padding(bottom = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            if (many) {
                val shown = if (crew.size > 3) 2 else crew.size
                Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                    crew.take(shown).forEachIndexed { index, employee ->
                        val display = name(employee)
                        val words = display.split(' ').filter(String::isNotBlank)
                        val compact = if (words.size > 1) words.first() + " " + words.last().take(1) + "." else display
                        Column(Modifier.weight(1f, fill = false).widthIn(max = 78.dp)
                            .clickable(role = Role.Button) { expanded = true }.padding(horizontal = 4.dp),
                            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(5.dp)) {
                            FlightTooltip(listOfNotNull(display, role(employee)).joinToString(" · ")) {
                                InitialsAvatarStack(listOf(employee.fullName), flightPalette = true, avatarSize = 40.dp, colorOffset = index)
                            }
                            Text(compact, fontWeight = FontWeight.Medium, style = MaterialTheme.typography.bodySmall,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                    if (crew.size > shown) Column(Modifier.width(62.dp).clickable(role = Role.Button) { expanded = true },
                        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(5.dp)) {
                        Box(Modifier.size(40.dp).background(FlightFormGround, CircleShape), contentAlignment = Alignment.Center) {
                            Text("+" + (crew.size - shown), fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
                        }
                        Text(stringResource(R.string.detail_more_people), style = MaterialTheme.typography.bodySmall)
                    }
                }
            } else {
                val employee = crew.firstOrNull()
                if (employee == null) Text(stringResource(R.string.detail_no_crew), Modifier.weight(1f),
                    style = MaterialTheme.typography.bodySmall, color = muted)
                else TeamMember(employee, 0, name(employee), role(employee), Modifier.weight(1f))
            }
            if (invite) InvitePerson(false, inviteEnabled, onInvite)
        }
    }
    HorizontalDivider()
}

@Composable
private fun ServiceLabel(name: String) {
    Text(customerDisplayName(name), Modifier.background(FlightFormGround, RoundedCornerShape(10.dp))
        .padding(horizontal = 10.dp, vertical = 6.dp), style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Medium)
}

@Composable
private fun CountLabel(count: Int, modifier: Modifier = Modifier) {
    Text(count.toString(), modifier.background(FlightFormGround, CircleShape).padding(horizontal = 6.dp, vertical = 2.dp),
        color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.SemiBold)
}

@Composable
private fun TeamMember(employee: AssignedEmployee, index: Int, displayName: String, role: String?, modifier: Modifier = Modifier) {
    Row(modifier.fillMaxWidth().heightIn(min = 52.dp).padding(vertical = 5.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        InitialsAvatarStack(listOf(employee.fullName), flightPalette = true, avatarSize = 36.dp, colorOffset = index)
        Column(Modifier.weight(1f)) {
            Text(displayName, fontSize = 14.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold)
            if (!role.isNullOrBlank()) Text(role, color = MaterialTheme.colorScheme.onSurfaceVariant,
                style = MaterialTheme.typography.bodySmall)
        }
    }
}

@Composable
private fun InvitePerson(list: Boolean, enabled: Boolean, onInvite: () -> Unit) {
    val accent = MaterialTheme.colorScheme.primary
    val click = Modifier.alpha(if (enabled) 1f else .46f).clickable(role = Role.Button, enabled = enabled, onClick = onInvite)
    val content: @Composable () -> Unit = {
        Box(Modifier.size(if (list) 33.dp else 37.dp).background(accent.copy(alpha = .045f), CircleShape).drawBehind {
            drawCircle(accent.copy(alpha = .6f), style = Stroke(1.dp.toPx(),
                pathEffect = PathEffect.dashPathEffect(floatArrayOf(3.dp.toPx(), 2.dp.toPx()))))
        }, contentAlignment = Alignment.Center) {
            Icon(Icons.Outlined.PersonAdd, null, Modifier.size(19.dp), tint = accent)
        }
        Text(stringResource(R.string.detail_invite), color = accent, fontWeight = FontWeight.Medium,
            style = if (list) MaterialTheme.typography.bodyMedium else MaterialTheme.typography.bodySmall)
    }
    if (list) Row(click.fillMaxWidth().heightIn(min = 50.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(11.dp)) { content() }
    else Column(click.widthIn(min = 58.dp), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(7.dp)) { content() }
}
