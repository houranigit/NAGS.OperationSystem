package com.nags.operations.ui.account

import androidx.compose.ui.Alignment
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.background
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.RadioButtonUnchecked
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.Shield
import com.nags.operations.ui.theme.isDark
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nags.operations.R
import com.nags.operations.ui.components.ConnectionNotice
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind

@Composable
internal fun PasswordScreen(viewModel: PasswordViewModel, onBack: () -> Unit, onChanged: () -> Unit) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val currentFocus = remember { FocusRequester() }
    val replacementFocus = remember { FocusRequester() }
    val confirmationFocus = remember { FocusRequester() }
    var validationAttempt by remember { mutableIntStateOf(0) }
    val problems = if (state.attempted) passwordProblems(state) else emptySet()
    LaunchedEffect(state.changed) { if (state.changed) onChanged() }
    LaunchedEffect(validationAttempt, state.attempted) {
        if (validationAttempt > 0) when {
            PasswordProblem.CurrentRequired in problems -> currentFocus.requestFocus()
            PasswordProblem.Policy in problems -> replacementFocus.requestFocus()
            PasswordProblem.Confirmation in problems -> confirmationFocus.requestFocus()
        }
    }
    BackHandler(enabled = state.isSaving) { }
    val colors = MaterialTheme.colorScheme
    val submit: () -> Unit = {
        if (state.isOnline && !state.isSaving) {
            viewModel.save()
            validationAttempt++
        }
    }
    Scaffold(topBar = {
        ProfilePageHeader(stringResource(R.string.profile_password), onBack = { if (!state.isSaving) onBack() })
    }) { padding ->
        Box(Modifier.fillMaxSize().padding(padding), contentAlignment = Alignment.TopCenter) {
            Column(Modifier.widthIn(max = 540.dp).fillMaxWidth().imePadding().verticalScroll(rememberScrollState())
                .padding(16.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Icon(Icons.Outlined.Shield, null, Modifier.size(42.dp).background(colors.primaryContainer, CircleShape)
                        .padding(9.dp), tint = colors.primary)
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(stringResource(R.string.manage_sign_out), fontWeight = FontWeight.SemiBold,
                            fontSize = 15.sp, lineHeight = 20.sp)
                        Text(stringResource(R.string.manage_sign_in_again), color = colors.onSurfaceVariant,
                            fontSize = 13.sp, lineHeight = 18.sp)
                    }
                }
                if (!state.isOnline) ConnectionNotice(stringResource(R.string.password_offline))
                state.error?.let { InlineNotice(it, kind = InlineNoticeKind.Error) }
                CredentialField(stringResource(R.string.password_current), stringResource(R.string.manage_current_hint),
                    Icons.Outlined.Key, state.current, viewModel::current, !state.isSaving, Modifier.focusRequester(currentFocus),
                    error = if (PasswordProblem.CurrentRequired in problems) stringResource(R.string.password_current_required) else null)
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    CredentialField(stringResource(R.string.password_new), stringResource(R.string.manage_new_hint),
                        Icons.Outlined.Lock, state.replacement, viewModel::replacement, !state.isSaving,
                        Modifier.focusRequester(replacementFocus),
                        isError = PasswordProblem.Policy in problems)
                    PasswordHints(state.replacement, state.attempted)
                }
                CredentialField(stringResource(R.string.password_confirm), stringResource(R.string.manage_confirm_hint),
                    Icons.Outlined.Lock, state.confirmation, viewModel::confirmation, !state.isSaving,
                    Modifier.focusRequester(confirmationFocus), onDone = submit,
                    error = if (PasswordProblem.Confirmation in problems) stringResource(R.string.password_mismatch) else null)
                CredentialAction(stringResource(if (state.isSaving) R.string.manage_updating else R.string.password_update),
                    state.isOnline, state.isSaving, submit)
            }
        }
    }
}

@Composable
private fun PasswordHints(value: String, attempted: Boolean) {
    Column(Modifier.padding(horizontal = 4.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        PasswordHint(PasswordRule.Length, value, attempted)
        PasswordRule.entries.drop(1).chunked(2).forEach { pair ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                pair.forEach { rule -> PasswordHint(rule, value, attempted, Modifier.weight(1f)) }
            }
        }
    }
}

@Composable
private fun PasswordHint(rule: PasswordRule, value: String, attempted: Boolean, modifier: Modifier = Modifier) {
    val met = rule.matches(value)
    val colors = MaterialTheme.colorScheme
    val tint = when {
        met -> if (colors.isDark) Color(0xFF76DCB2) else Color(0xFF10724E)
        attempted -> colors.error
        else -> colors.onSurfaceVariant
    }
    val state = stringResource(if (met) R.string.manage_met else R.string.manage_missing)
    Row(modifier.semantics(mergeDescendants = true) { stateDescription = state },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(if (met) Icons.Outlined.CheckCircle else Icons.Outlined.RadioButtonUnchecked, null,
            Modifier.size(15.dp), tint = tint)
        Text(stringResource(when (rule) {
            PasswordRule.Length -> R.string.manage_length
            PasswordRule.Uppercase -> R.string.manage_upper
            PasswordRule.Lowercase -> R.string.manage_lower
            PasswordRule.Number -> R.string.manage_number
            PasswordRule.Symbol -> R.string.manage_symbol
        }), color = tint, fontSize = 12.5.sp, lineHeight = 17.sp)
    }
}
