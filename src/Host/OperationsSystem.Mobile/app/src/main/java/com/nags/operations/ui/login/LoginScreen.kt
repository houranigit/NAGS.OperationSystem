package com.nags.operations.ui.login

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Mail
import androidx.compose.material.icons.outlined.VerifiedUser
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nags.operations.R
import com.nags.operations.ui.account.CredentialAction
import com.nags.operations.ui.account.CredentialField
import com.nags.operations.ui.components.InlineErrorBanner
import com.nags.operations.ui.components.NagsLogo
import com.nags.operations.ui.theme.isDark

@Composable
fun LoginScreen(
    viewModel: LoginViewModel,
    accessTokenAvailable: Boolean,
    onLoggedIn: () -> Unit,
    noticeMessage: String? = null,
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val currentOnLoggedIn by rememberUpdatedState(onLoggedIn)
    val challenge = state.mfaToken != null
    // An explicit attempt owns navigation until profile/session setup has completed.
    val canResumeSession = accessTokenAvailable && !state.isLoading && !challenge
    LaunchedEffect(canResumeSession) {
        if (canResumeSession) currentOnLoggedIn()
    }
    val enabled = !state.isLoading && state.email.isNotBlank() && state.password.isNotBlank() &&
        (!challenge || state.mfaCode.isNotBlank())
    val submit: () -> Unit = {
        if (enabled) {
            if (challenge) viewModel.confirmMfa(onLoggedIn) else viewModel.login(onLoggedIn)
        }
    }
    val colors = MaterialTheme.colorScheme
    val step = challenge || noticeMessage != null
    val compact = challenge && noticeMessage != null
    val passwordFocus = remember { FocusRequester() }
    val codeFocus = remember { FocusRequester() }
    Column(Modifier.fillMaxSize().background(colors.background).safeDrawingPadding()
        .imePadding().verticalScroll(rememberScrollState())
        .padding(top = if (step) 4.dp else 19.dp, bottom = 28.dp),
        horizontalAlignment = Alignment.CenterHorizontally) {
        if (!compact) {
            Box(Modifier.widthIn(max = if (step) 272.dp else 428.dp).fillMaxWidth().aspectRatio(386f / 128f),
                contentAlignment = Alignment.Center) {
                Image(painterResource(R.drawable.sign_in_airfield), null, Modifier.fillMaxSize(),
                    colorFilter = ColorFilter.tint(colors.onSurfaceVariant.copy(alpha = .38f)))
                Image(painterResource(R.drawable.sign_in_trim), null, Modifier.fillMaxSize(),
                    colorFilter = ColorFilter.tint(colors.primary.copy(alpha = .60f)))
                NagsLogo(Modifier.fillMaxWidth(.23f).fillMaxHeight(.76f), tint = colors.primary)
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            if (compact) NagsLogo(Modifier.size(42.dp), tint = colors.primary)
            Text(stringResource(R.string.sign_in_brand), color = colors.onBackground, fontWeight = FontWeight.Bold,
                fontSize = if (compact) 23.sp else 27.sp, letterSpacing = (-.8).sp, lineHeight = 34.sp)
        }
        if (!compact) Text(stringResource(R.string.sign_in_employee), Modifier.padding(top = 6.dp),
            style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
        Column(Modifier.widthIn(max = 510.dp).fillMaxWidth()
            .padding(horizontal = 22.dp).padding(top = if (step) 15.dp else 32.dp, bottom = 26.dp),
            verticalArrangement = Arrangement.spacedBy(if (step) 15.dp else 20.dp)) {
            if (noticeMessage != null) {
                val tint = if (colors.isDark) Color(0xFF76DCB2) else Color(0xFF10724E)
                Row(Modifier.fillMaxWidth().background(tint.copy(alpha = .09f), RoundedCornerShape(13.dp))
                    .padding(12.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                    Icon(Icons.Outlined.CheckCircle, null, Modifier.size(21.dp), tint = tint)
                    Text(noticeMessage, color = tint, fontSize = 13.sp, lineHeight = 18.sp)
                }
            }
            CredentialField(stringResource(R.string.sign_in_email), stringResource(R.string.sign_in_email_hint),
                Icons.Outlined.Mail, state.email, viewModel::setEmail, !state.isLoading, keyboard = KeyboardType.Email)
            CredentialField(stringResource(R.string.sign_in_password), stringResource(R.string.sign_in_password_hint),
                Icons.Outlined.Lock, state.password, viewModel::setPassword, !state.isLoading,
                Modifier.focusRequester(passwordFocus), onDone = if (challenge) null else submit)
            if (challenge) {
                CredentialField(stringResource(R.string.sign_in_code), stringResource(R.string.sign_in_code_hint),
                    Icons.Outlined.VerifiedUser, state.mfaCode, viewModel::setMfaCode, !state.isLoading,
                    Modifier.focusRequester(codeFocus), keyboard = KeyboardType.Ascii, onDone = submit)
                LaunchedEffect(Unit) { codeFocus.requestFocus() }
            }
            if (!state.error.isNullOrBlank()) InlineErrorBanner(state.error.orEmpty(), onDismiss = {
                viewModel.clearError()
                if (challenge) codeFocus.requestFocus() else passwordFocus.requestFocus()
            })
            CredentialAction(stringResource(if (state.isLoading) R.string.sign_in_busy else R.string.sign_in_action),
                enabled, state.isLoading, submit)
        }
        Spacer(Modifier.weight(1f))
        Text(stringResource(R.string.sign_in_help_title), fontWeight = FontWeight.SemiBold,
            color = colors.onBackground, style = MaterialTheme.typography.bodyMedium)
        Text(stringResource(R.string.sign_in_help), Modifier.widthIn(max = 340.dp).padding(horizontal = 16.dp, vertical = 5.dp),
            fontSize = 12.5.sp, lineHeight = 18.sp, textAlign = TextAlign.Center, color = colors.onSurfaceVariant)
    }
}
