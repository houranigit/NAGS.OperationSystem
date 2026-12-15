package com.nags.operations.ui.flights

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.LinkAnnotation
import com.nags.operations.data.DuplicateFlight
import org.junit.Assert.*
import org.junit.Test

class DuplicateFlightNoticeTest {
    @Test
    fun onlyTheInlineActionOpensTheAuthorizedFlightOnItsPage() {
        for (category in listOf("MyFlights", "PerLanding", "AdHoc", "Search")) {
            val error = DuplicateFlight("Already scheduled.", "existing", "RJ123", category)
            var opened: Pair<String, ExistingFlightPage?>? = null
            val text = duplicateFlightMessage(error, "Open flight RJ123", Color.Blue) { id, key ->
                opened = id to ExistingFlightPage.fromKey(key)
            }
            assertEquals("Already scheduled. Open flight RJ123", text.text)
            val range = text.getLinkAnnotations(0, text.length).single()
            assertEquals("Open flight RJ123", text.text.substring(range.start, range.end))
            assertNull(opened)
            val link = range.item as LinkAnnotation.Clickable
            link.linkInteractionListener!!.onClick(link)
            assertEquals("existing", opened?.first)
            assertEquals(category, opened?.second?.name)
        }
    }

    @Test
    fun noLinkIsShownWithoutAnAccessibleExistingFlight() {
        val error = DuplicateFlight("Already scheduled.")
        for (duplicate in listOf(error, error.copy(existingFlightCategory = "MyFlights"),
            error.copy(existingFlightId = "existing", existingFlightCategory = "unknown"))) {
            val text = duplicateFlightMessage(duplicate, "Open flight", Color.Blue) { _, _ -> fail() }
            assertEquals(error.message, text.text)
            assertTrue(text.getLinkAnnotations(0, text.length).isEmpty())
        }
    }
}
