package com.nags.operations.ui.flights

import com.nags.operations.R
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class FlightWorkReviewTest {
    private val period = FlightWorkPeriod("2026-12-17T22:30", "2026-12-17T23:50")
    private val staff = FlightEmployeeDraft("period-1", "employee-1", "Alex", period = period)
    private val task = FlightTaskDraft("task", "Major", period = period, employees = listOf(staff))
    private val file = FlightAttachmentDraft("file", "content://preview", "Transit.pdf")
    private fun taskDraft(value: FlightTaskDraft) = FlightWorkDrafts(tasks = listOf(value))
    private fun compare(online: FlightWorkDrafts, yours: FlightWorkDrafts) =
        workReviewDifferences(online, yours, null, Locale.US) { it.toString() }

    @Test fun matchingParentAndStaffChangesAppearOnceAndIncludeTheDayAcrossMidnight() {
        val old = FlightServiceDraft("service", period = period, employees = listOf(staff))
        val updated = period.copy(end = "2026-12-18T00:10")
        val change = old.copy(period = updated, employees = listOf(staff.copy(period = updated)))
        val difference = compare(FlightWorkDrafts(listOf(old)), FlightWorkDrafts(listOf(change))).single()

        assertEquals(R.string.work_end.toString(), difference.label)
        assertEquals("17 Dec · 23:50", difference.online)
        assertEquals("18 Dec · 00:10", difference.yours)
    }

    @Test fun repeatedStaffChangesCompareTheExactPeriodAndPreserveTheOtherShift() {
        val first = staff.copy(period = period.copy(end = "2026-12-17T22:50"))
        val second = staff.copy(id = "period-2", period = period.copy(start = "2026-12-17T23:00"))
        val before = task.copy(employees = listOf(first, second))
        val after = task.copy(employees = listOf(first, second.copy(period = second.period.copy(start = "2026-12-17T23:05"))))
        val difference = compare(taskDraft(before), taskDraft(after)).single()

        assertTrue(difference.label.contains("Alex #2"))
        assertEquals("23:00", difference.online)
        assertEquals("23:05", difference.yours)
    }

    @Test fun quantityNotesAndFileChangesIgnorePreviewHydration() {
        val resource = FlightResourceDraft("usage", "material", "Cable ties", quantity = "4")
        val before = task.copy(materials = listOf(resource), attachments = listOf(file))
        val hydrated = before.copy(attachments = listOf(file.copy(uri = "content://local-copy")))
        assertTrue(compare(taskDraft(before), taskDraft(hydrated)).isEmpty())

        val after = hydrated.copy(materials = listOf(resource.copy(quantity = "3", remarks = "One returned")),
            attachments = emptyList())
        val differences = compare(taskDraft(before), taskDraft(after))
        assertEquals(listOf("Cable ties · 4", "Transit.pdf"), differences.map { it.online })
        assertEquals(listOf("Cable ties · 3 · One returned", null), differences.map { it.yours })
    }

    @Test fun explicitRecordedEndOnlyChangesTheSelectedRecordAndMatchingClosedPeriods() {
        val extra = staff.copy(id = "other-employee", employeeId = "other")
        val saved = period.copy(end = "2026-12-17T23:20", originalEndUtc = "2026-12-17T20:20:00Z")
        val recorded = task.copy(period = saved, employees = listOf(staff.copy(period = saved)))
        val local = task.copy(employees = listOf(staff.copy(remarks = "Keep my note"), extra),
            attachments = listOf(file), remarks = "Local correction")

        val result = taskDraft(local).withRecordedEnd(taskDraft(recorded)).tasks.single()
        assertEquals(local.copy(period = saved, employees = listOf(local.employees.first().copy(period = saved), extra)), result)
        assertEquals(period, local.period)
    }
}
