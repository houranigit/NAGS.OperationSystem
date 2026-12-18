package com.nags.operations.ui.invite

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nags.operations.R
import com.nags.operations.data.StaffCatalogItem
import com.nags.operations.ui.components.ConnectionNotice
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind
import com.nags.operations.ui.flights.EmployeePickerSheet
import com.nags.operations.ui.flights.FlightsUiState
import com.nags.operations.ui.flights.FlightsViewModel

@Composable
fun InviteEmployeesDialog(state: FlightsUiState, viewModel: FlightsViewModel) {
    val flight = state.detail ?: return
    val busy = state.isInviting || state.isLoadingInvitations
    val staff by viewModel.actualsStaff.collectAsStateWithLifecycle(initialValue = emptyList())
    val employees = remember(state.invitationOptions, state.availableInvitationIds, flight.stationId, flight.assignedEmployees, staff) {
        val catalog = staff.filter { it.stationId.equals(flight.stationId, true) }.associateBy { it.id.lowercase() }
        val assigned = flight.assignedEmployees.mapTo(hashSetOf()) { it.staffMemberId.lowercase() }
        // The server owns invitation eligibility. The station catalog only supplies the role.
        state.invitationOptions.mapNotNull { person ->
            val key = person.staffMemberId.lowercase()
            if (key in assigned && person.staffMemberId in state.availableInvitationIds) null
            else StaffCatalogItem(person.staffMemberId, person.fullName, person.employeeId,
                flight.stationId, flight.stationIata, catalog[key]?.manpowerTypeName.orEmpty())
        }
    }
    val canSend = state.isOnline && !flight.fromCache && !busy && state.invitationOptionsLoaded &&
        state.canInviteEmployees && !flight.isPerLanding && state.selectedInvitationIds.isNotEmpty() &&
        state.availableInvitationIds.containsAll(state.selectedInvitationIds) &&
        state.selectedInvitationIds.all { id -> employees.any { it.id == id } }
    EmployeePickerSheet(flight, employees, state.selectedInvitationIds, onToggle = { id ->
        viewModel.selectInvitation(id, id !in state.selectedInvitationIds)
    }, onDismiss = viewModel::closeInvitations, enabled = state.isOnline && !busy, busy = state.isInviting,
        action = stringResource(R.string.flights_invite_send), canSubmit = canSend,
        onSubmit = viewModel::inviteSelectedEmployees, onRefresh = viewModel::refreshInvitations,
        available = state.availableInvitationIds) {
        if (!state.isOnline || flight.fromCache) {
            ConnectionNotice(stringResource(if (state.isOnline) R.string.connection_invite_cached
                else R.string.flights_invite_online_required), offline = !state.isOnline)
        }
        if (state.invitationStale)
            InlineNotice(stringResource(R.string.flights_invite_stale), kind = InlineNoticeKind.Warning)
        state.invitationError?.takeIf { !state.invitationStale || !state.invitationOptionsLoaded }?.let {
            InlineNotice(it, kind = InlineNoticeKind.Error)
        }
        if (state.isLoadingInvitations) androidx.compose.material3.LinearProgressIndicator()
    }
}
