package com.nags.operations.ui.flights

import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import com.nags.operations.R
import com.nags.operations.data.DuplicateFlight
import com.nags.operations.data.FlightCategory
import com.nags.operations.ui.components.InlineNotice
import com.nags.operations.ui.components.InlineNoticeKind

/** A details link targets a register tab or Search, without opening the work editor. */
internal enum class ExistingFlightPage(val tab: FlightCategory?) {
    MyFlights(FlightCategory.MyFlights), PerLanding(FlightCategory.PerLanding), AdHoc(FlightCategory.AdHoc), Search(null);

    val navigationKey get() = "details:$name"

    companion object {
        fun fromKey(key: String?) = entries.firstOrNull { it.navigationKey == key }
    }
}

@Composable
internal fun DuplicateFlightNotice(duplicate: DuplicateFlight, onOpen: (String, String) -> Unit, modifier: Modifier = Modifier) {
    val label = duplicate.existingFlightNumber?.takeIf { it.isNotBlank() }?.let {
        stringResource(R.string.adhoc_open_existing_number, it)
    } ?: stringResource(R.string.adhoc_open_existing)
    InlineNotice(duplicateFlightMessage(duplicate, label, MaterialTheme.colorScheme.primary, onOpen),
        modifier = modifier, kind = InlineNoticeKind.Error)
}

internal fun duplicateFlightMessage(duplicate: DuplicateFlight, label: String, linkColor: Color,
    onOpen: (String, String) -> Unit): AnnotatedString = buildAnnotatedString {
    append(duplicate.message)
    val id = duplicate.existingFlightId?.takeIf { it.isNotBlank() } ?: return@buildAnnotatedString
    val page = ExistingFlightPage.entries.firstOrNull { it.name == duplicate.existingFlightCategory }
        ?: return@buildAnnotatedString
    append(" ")
    val styles = TextLinkStyles(style = SpanStyle(color = linkColor, fontWeight = FontWeight.SemiBold,
        textDecoration = TextDecoration.Underline))
    withLink(LinkAnnotation.Clickable("open-existing-flight", styles) { onOpen(id, page.navigationKey) }) {
        append(label)
    }
}
