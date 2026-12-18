package com.nags.operations.ui.flights

import com.nags.operations.R
import java.util.Locale
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FlightRtrReviewTest {
    private val online = FlightRtrDraft(sequence = 2,
        arrival = FlightWorkPeriod("2026-12-16T23:59"), departure = FlightWorkPeriod("2026-12-17T00:30"))

    private fun differences(draft: FlightRtrDraft, before: FlightRtrDraft = online, signed: Boolean = false,
        published: ByteArray? = null, saved: ByteArray? = null) =
        rtrReviewDifferences(before, draft, null, signed, published, saved, Locale.US) { id ->
            if (id == R.string.work_task_number) "Task %d" else id.toString()
        }

    @Test fun anOvernightChangeShowsBothStationDatesAndDoesNotRepeatUnchangedFields() {
        val diff = differences(online.copy(arrival = FlightWorkPeriod("2026-12-17T00:04"))).single()
        assertEquals(R.string.operations_arrival.toString(), diff.label)
        assertEquals("16 Dec · 23:59", diff.online)
        assertEquals("17 Dec · 00:04", diff.yours)
    }

    @Test fun previewLoadingDoesNotInventAReplacementAndNewInkTakesPrecedenceOverQueuedMedia() {
        val preview = byteArrayOf(1)
        val replacement = byteArrayOf(2)
        assertTrue(differences(online, signed = true, published = preview).isEmpty())
        assertTrue(differences(online, signed = true, published = preview, saved = preview.copyOf()).isEmpty())
        val saved = differences(online, signed = true, published = preview, saved = replacement).single()
        assertArrayEquals(preview, saved.onlineSignature)
        assertArrayEquals(replacement, saved.yourSignature)
        val redrawn = differences(online.copy(signature = "ink"), signed = true, published = preview, saved = replacement).single()
        assertEquals("ink", redrawn.yourInk)
        assertNull(redrawn.yourSignature)
        val cleared = differences(online.copy(removeSignature = true), signed = true, published = preview, saved = replacement).single()
        assertNull(cleared.yours)
        assertNull(cleared.yourSignature)
    }

    @Test fun changesWithinTheSameTaskAreVisibleEvenWhenTheCountAndPeriodMatch() {
        val tool = FlightResourceDraft(resourceName = "Lamp", quantity = "1")
        val task = FlightTaskDraft(taskType = "Major", tools = listOf(tool))
        val before = online.copy(work = FlightWorkDrafts(tasks = listOf(task)))
        val after = before.copy(work = FlightWorkDrafts(tasks = listOf(task.copy(tools = listOf(tool.copy(quantity = "2"))))))
        val change = differences(after, before).single()
        assertEquals("Task 1 · " + R.string.catalog_tools, change.label)
        assertEquals("Lamp · 1", change.online)
        assertEquals("Lamp · 2", change.yours)
    }
}
