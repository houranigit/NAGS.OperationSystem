package com.nags.operations.ui.flights

import com.nags.operations.data.arrivalInputTime
import java.time.Instant
import java.time.ZoneId
import org.junit.Assert.*
import org.junit.Test

class FlightWorkTimeSeedsTest {
    private val zone = ZoneId.of("Asia/Riyadh")
    private val now = Instant.parse("2026-11-11T23:20:42Z")

    @Test fun newStartRoundsFutureActualArrivalUpToTheFirstSelectableStationMinute() {
        val bounds = flightWorkTimeBounds("2026-11-12T06:00:31.187126Z", null)
        val service = seedBlankWorkStart(FlightWorkPeriod(), zone, bounds, now)
        assertEquals("2026-11-12T09:01", service.start)
        assertEquals("2026-11-12T06:01:00Z", service.originalStartUtc)
        // Default staff inherit this same initial service period, including its UTC proof.
        val employee = FlightEmployeeDraft(period = service)
        assertEquals(service, employee.period)
        assertEquals(service.originalStartUtc, arrivalInputTime(service.start, service.originalStartUtc, zone))
    }

    @Test fun newStartAfterDepartureUsesTheLastSelectableMinuteWithoutRoundingDepartureUp() {
        val bounds = flightWorkTimeBounds("2026-11-11T20:00:31Z", "2026-11-11T22:10:59Z")
        val service = seedBlankWorkStart(FlightWorkPeriod(), zone, bounds, now)
        assertEquals("2026-11-12T01:10", service.start)
        assertEquals("2026-11-11T22:10:00Z", service.originalStartUtc)
    }

    @Test fun newlyAddedStaffUseTheIntersectionOfParentAndActualTimes() {
        val actuals = flightWorkTimeBounds("2026-11-12T06:00:31Z", "2026-11-12T08:00:59Z")
        val parent = FlightWorkPeriod("2026-11-12T09:15:20", "2026-11-12T09:30:52")
        val employeeBounds = actuals.within(parent, zone)
        val early = seedBlankWorkStart(FlightWorkPeriod(), zone, employeeBounds, now)
        assertEquals("2026-11-12T09:16", early.start)
        val late = seedBlankWorkStart(FlightWorkPeriod(), zone, employeeBounds, Instant.parse("2026-11-12T10:00:00Z"))
        assertEquals("2026-11-12T09:30", late.start)
    }

    @Test fun blankEndIncludesItsOwnStartAndRemainsInsideTheParentWindow() {
        val bounds = flightWorkTimeBounds("2026-11-12T06:00:31Z", "2026-11-12T06:30:52Z")
        val period = FlightWorkPeriod("2026-11-12T09:15:20", originalStartUtc = "2026-11-12T06:15:20Z")
        assertEquals("2026-11-12T09:16", seedBlankWorkEnd(period, zone, bounds, preferNow = true, now = now).end)
        assertEquals("2026-11-12T09:16", seedBlankWorkEnd(period, zone, bounds, preferNow = false, now = now).end)
        val late = seedBlankWorkEnd(period, zone, bounds, preferNow = true, now = Instant.parse("2026-11-12T10:00:00Z"))
        assertEquals("2026-11-12T09:30", late.end)
        assertEquals(period.start, late.start)
        assertEquals(period.originalStartUtc, late.originalStartUtc)
    }

    @Test fun explicitOrPendingTimesAreNeverReplacedEvenWhenOutsideTheCurrentWindow() {
        val bounds = flightWorkTimeBounds("2026-11-12T06:00:31Z", "2026-11-12T08:00:00Z")
        val explicit = FlightWorkPeriod("2026-11-12T02:20", "invalid entered end", "2026-11-11T23:20:00Z", "old end")
        assertSame(explicit, seedBlankWorkStart(explicit, zone, bounds, now))
        assertSame(explicit, seedBlankWorkEnd(explicit, zone, bounds, preferNow = true, now = now))
    }

    @Test fun aWindowWithoutAnySelectableMinuteKeepsTheOrdinaryDefaultForStrictValidation() {
        val bounds = flightWorkTimeBounds("2026-11-12T06:00:31Z", "2026-11-12T06:00:59Z")
        val value = seedBlankWorkStart(FlightWorkPeriod(), zone, bounds, now)
        assertEquals("2026-11-12T02:20", value.start)
        assertTrue(Instant.parse(checkNotNull(value.originalStartUtc)) < checkNotNull(bounds.lowerUtc))
        assertEquals(Instant.parse("2026-11-12T06:00:31Z"), bounds.lowerUtc)
        assertEquals(Instant.parse("2026-11-12T06:00:59Z"), bounds.upperUtc)
    }

    @Test fun aKnownNewSeedRetainsItsOffsetDuringTheRepeatedDaylightSavingHour() {
        val chicago = ZoneId.of("America/Chicago")
        val value = seedBlankWorkStart(FlightWorkPeriod(), chicago, FlightWorkTimeBounds(), Instant.parse("2026-11-01T07:30:42Z"))
        assertEquals("2026-11-01T01:30", value.start)
        assertEquals("2026-11-01T07:30:00Z", arrivalInputTime(value.start, value.originalStartUtc, chicago))
    }

    @Test fun workDefaultsToArrivalEvenWhenAddedAfterDepartureAndPreservesExplicitEdits() {
        val bounds = flightWorkTimeBounds("2026-11-11T20:00:00Z", "2026-11-11T22:10:59Z")
        val seeded = seedWorkStart(FlightWorkPeriod(), zone, bounds, now)
        assertEquals("2026-11-11T23:00", seeded.start)
        assertEquals("2026-11-11T20:00:00Z", seeded.originalStartUtc)
        val explicit = seeded.copy(start = "2026-11-11T23:30")
        assertSame(explicit, seedWorkStart(explicit, zone, bounds, now))
        assertEquals("2026-11-12T02:20", seedWorkStart(FlightWorkPeriod(), zone, FlightWorkTimeBounds(), now).start)
    }

    private val work = FlightWorkPeriod("2026-11-12T13:00", "2026-11-12T14:00",
        "2026-11-12T10:00:00Z", "2026-11-12T11:00:00Z")

    private fun staff(start: String, end: String = "") = FlightEmployeeDraft(period = FlightWorkPeriod(
        "2026-11-12T$start", if (end.isBlank()) "" else "2026-11-12T$end"))

    @Test fun revisingArrivalKeepsDepartureAndUntouchedShiftsUntilEachPickerIsCleared() {
        val early = staff("13:00", "13:10")
        val middle = staff("13:25", "13:40")
        val late = staff("13:30", "14:00")
        val recorded = FlightServiceDraft(period = work, employees = listOf(early, middle, late))
        val planned = FlightServiceDraft(plannedServiceId = "planned")
        val original = FlightWorkDrafts(services = listOf(recorded, planned))
        val arrival = original.fitActual(true, "2026-11-12T10:20:00Z", zone)
        val departure = arrival.work.fitActual(false, "2026-11-12T10:50:00Z", zone)
        assertTrue(arrival.edits.single().employees.getValue(early.id).becameZero)
        assertEquals(setOf(late.id), departure.edits.single().employees.keys)
        val revised = departure.work.undoActualEdits(arrival.edits).fitActual(true, "2026-11-12T10:05:00Z", zone)
        val row = revised.work.services.first()
        assertEquals("2026-11-12T13:05", row.period.start)
        assertEquals("2026-11-12T13:50", row.period.end)
        assertEquals(early.period.end, row.employees.first().period.end)
        assertEquals(middle, row.employees[1])
        assertEquals(planned, revised.work.services.last())
        assertEquals(original, revised.work.undoActualEdits(departure.edits).undoActualEdits(revised.edits))
    }

    @Test fun departureKeepsImpossibleShiftsIntactAndClosesTheRestWithoutMovingStarts() {
        val late = staff("13:50", "14:00").copy(employeeName = "Sam")
        val early = staff("13:00", "13:10")
        val active = staff("13:15")
        val same = staff("13:40")
        val future = staff("13:50")
        val row = FlightServiceDraft(serviceName = "Transit", period = work.copy(end = "", originalEndUtc = null),
            employees = listOf(late, early, active, same, future))
        val original = FlightWorkDrafts(services = listOf(row))
        val atd = "2026-11-12T10:40:00Z"
        val result = original.fitActual(false, atd, zone)
        val service = result.work.services.single()
        assertEquals(row.period.start, service.period.start)
        assertEquals("2026-11-12T13:40", service.period.end)
        assertEquals(late, service.employees.first())
        assertEquals(future, service.employees.last())
        assertEquals(early, service.employees[1])
        assertEquals(service.period.end, service.employees[2].period.end)
        assertTrue(result.edits.single().employees.getValue(same.id).becameZero)
        assertEquals("Sam", result.work.departureConflict(atd, zone)?.employee)
        val revised = result.work.undoActualEdits(result.edits).fitActual(false, "2026-11-12T10:55:00Z", zone)
        val fixed = revised.work.services.single().employees.first()
        assertEquals(late.period.start, fixed.period.start)
        assertEquals("2026-11-12T13:55", fixed.period.end)
        assertNull(revised.work.departureConflict("2026-11-12T10:55:00Z", zone))
        assertEquals(original, revised.work.undoActualEdits(revised.edits))
    }

    @Test fun repeatedDepartureFitsOriginalEndsAndKeepsManualChangesAndBlankDrafts() {
        val parent = FlightServiceDraft(period = work, employees = listOf(staff("13:15"), staff("13:30", "13:45")))
        val blank = FlightTaskDraft(employees = listOf(staff("15:00")))
        val original = FlightWorkDrafts(services = listOf(parent), tasks = listOf(blank))
        val atd = "2026-11-12T10:40:00Z"
        val adjusted = original.fitActual(false, atd, zone)
        assertNull(adjusted.work.departureConflict(atd, zone))
        val service = adjusted.work.services.single()
        val custom = service.employees.first().copy(period = staff("13:15", "13:26").period)
        val edited = adjusted.work.copy(services = listOf(service.copy(employees = listOf(custom, service.employees.last()))))
        val revised = edited.undoActualEdits(adjusted.edits).fitActual(false, "2026-11-12T11:05:00Z", zone)
        assertEquals(parent.copy(employees = listOf(custom, parent.employees.last())), revised.work.services.single())
        assertEquals(blank, revised.work.tasks.single())
    }

    @Test fun revisingTheActualDoesNotUndoAManualStartOrCloseAnOpenShift() {
        val open = work.copy(end = "", originalEndUtc = null)
        val row = FlightTaskDraft(period = open, employees = listOf(FlightEmployeeDraft(period = open)))
        val result = FlightWorkDrafts(tasks = listOf(row)).fitActual(true, "2026-11-12T10:15:00Z", zone)
        val adjusted = result.work.tasks.single()
        assertEquals("", adjusted.period.end)
        assertEquals(adjusted.period, adjusted.employees.single().period)
        val manual = staff("13:30").period
        val edited = adjusted.copy(period = manual, employees = listOf(adjusted.employees.single().copy(period = manual)))
        assertEquals(edited, FlightWorkDrafts(tasks = listOf(edited)).undoActualEdits(result.edits).tasks.single())
    }

    @Test fun firstConfirmedStartSeedsBlankPlannedEmployeesAndLeavesLaterStartsAlone() {
        val later = staff("13:30")
        val open = work.copy(end = "", originalEndUtc = null)
        val result = listOf(FlightEmployeeDraft(), later).adjustedToWorkPeriod(open, zone, editable = true)
        assertEquals(open, result.first().period)
        assertSame(later, result.last())
    }

    @Test fun closingWorkClipsEarlyStartsAndLateEndsAndClosesOnlyOpenShifts() {
        val finished = staff("13:00", "13:30")
        val open = staff("13:15")
        val tooLong = staff("12:59", "14:01")
        val adjusted = listOf(finished, open, tooLong).adjustedToWorkPeriod(work, zone, editable = true)
        assertSame(finished, adjusted[0])
        assertEquals(open.period.copy(end = work.end, originalEndUtc = work.originalEndUtc), adjusted[1].period)
        assertEquals(work, adjusted[2].period)
        assertTrue(adjusted.all { it.periodBeforeReset == null })
        val extended = work.copy(start = "2026-11-12T12:45", end = "2026-11-12T15:00")
        assertEquals(adjusted, adjusted.adjustedToWorkPeriod(extended, zone, editable = true))
        assertEquals(adjusted, adjusted.adjustedToWorkPeriod(work.copy(end = ""), zone, editable = true))
    }

    @Test fun disjointShiftsResetToWorkWithTheirOriginalHoursForReviewOnly() {
        val staff = listOf(staff("11:30", "12:45"), staff("14:15", "14:30"), staff("14:15"))
        val adjusted = staff.adjustedToWorkPeriod(work, zone, editable = true)
        assertEquals(staff.map { it.period }, adjusted.map { it.periodBeforeReset })
        assertTrue(adjusted.all { it.period == work })
        val changed = adjusted.adjustedToWorkPeriod(work.copy(start = "2026-11-12T13:05"), zone, editable = true)
        assertEquals(staff.map { it.period }, changed.map { it.periodBeforeReset })
        val draft = FlightTaskDraft(period = work, employees = adjusted)
        val clean = draft.copy(employees = adjusted.map { it.copy(periodBeforeReset = null) })
        assertEquals(clean.taskInput(zone), draft.taskInput(zone))
        assertEquals(taskEditorFingerprint(listOf(clean)), taskEditorFingerprint(listOf(draft)))
    }

    @Test fun incompleteOrInvalidReplacementNeverErasesCompletedHours() {
        val before = listOf(staff("11:30", "12:45"))
        assertEquals(before, before.adjustedToWorkPeriod(work.copy(end = ""), zone, editable = true))
        assertEquals(before, before.adjustedToWorkPeriod(work.copy(end = "2026-11-12T12:55"), zone, editable = true))
        val malformed = listOf(staff("13:10", "13:05"))
        assertEquals(malformed, malformed.adjustedToWorkPeriod(work, zone, editable = true))
    }

    @Test fun manuallyStartingEarlierExtendsActiveAndClosedWorkOnlyAsFarAsArrival() {
        val bounds = flightWorkTimeBounds("2026-11-12T09:40:00Z", "2026-11-12T11:15:00Z")
        for (parent in listOf(work, work.copy(end = "", originalEndUtc = null))) {
            val earlier = parent.copy(start = "2026-11-12T12:40", originalStartUtc = "2026-11-12T09:40:00Z")
            assertEquals(earlier, parent.extendedForEmployeeEdit(parent, earlier, zone, bounds, canEditStart = true))
            assertSame(earlier, earlier.extendedForEmployeeEdit(earlier, parent, zone, bounds, canEditStart = true))
            assertSame(parent, parent.extendedForEmployeeEdit(parent, earlier.copy(start = "2026-11-12T12:39"),
                zone, bounds, canEditStart = true))
            assertSame(parent, parent.extendedForEmployeeEdit(parent, earlier, zone, bounds, canEditStart = false))
        }
    }

    @Test fun aManualEditOnlyExtendsItsOwnBoundaryAndLeavesUnstartedWorkUntouched() {
        val before = staff("12:50", "14:20").period
        val bounds = FlightWorkTimeBounds()
        val newStart = staff("12:45", "14:20").period
        val newEnd = staff("12:50", "14:30").period
        assertEquals(work.copy(start = newStart.start, originalStartUtc = null),
            work.extendedForEmployeeEdit(before, newStart, zone, bounds, canEditStart = true, canEditEnd = true))
        assertEquals(work.copy(end = newEnd.end, originalEndUtc = null),
            work.extendedForEmployeeEdit(before, newEnd, zone, bounds, canEditStart = true, canEditEnd = true))
        val blank = FlightWorkPeriod()
        assertSame(blank, blank.extendedForEmployeeEdit(blank, newStart, zone, bounds, canEditStart = true, canEditEnd = true))
    }

    @Test fun manuallyFinishingLaterExtendsClosedWorkUpToTheActualDeparture() {
        val before = staff("13:15", "13:55").period
        val after = staff("13:15", "14:20").period.copy(originalEndUtc = "2026-11-12T11:20:00Z")
        val bounds = flightWorkTimeBounds("2026-11-12T09:00:00Z", after.originalEndUtc)
        val extended = work.extendedForEmployeeEdit(before, after, zone, bounds, canEditEnd = true)
        assertEquals(work.copy(end = after.end, originalEndUtc = after.originalEndUtc), extended)
        assertSame(extended, extended.extendedForEmployeeEdit(after, before, zone, bounds, canEditEnd = true))
        assertSame(work, work.extendedForEmployeeEdit(before, staff("13:15", "14:21").period, zone, bounds, canEditEnd = true))
        assertSame(work, work.extendedForEmployeeEdit(before, after, zone, bounds, canEditEnd = false))
    }

    @Test fun employeeEditsDoNotCloseActiveWorkOrPropagateInvalidOrUnchangedEnds() {
        val open = work.copy(end = "", originalEndUtc = null)
        val bounds = FlightWorkTimeBounds()
        val later = staff("13:10", "14:20").period
        assertSame(open, open.extendedForEmployeeEdit(open, later, zone, bounds, canEditEnd = true))
        assertSame(work, work.extendedForEmployeeEdit(work, staff("14:30", "14:20").period, zone, bounds, canEditEnd = true))
        assertSame(work, work.extendedForEmployeeEdit(later, staff("13:15", "14:20").period, zone, bounds, canEditEnd = true))
        assertSame(work, work.extendedForEmployeeEdit(work, open, zone, bounds, canEditEnd = true))
    }

    @Test fun completionOnlyLeavesStartsAndProtectedShiftsForValidation() {
        val allowed = staff("12:59")
        val locked = staff("13:15")
        val past = staff("14:15", "14:30")
        val result = listOf(allowed, locked, past).adjustedToWorkPeriod(work, zone, editable = false) { it == allowed.id }
        assertEquals(allowed.period.start, result.first().period.start)
        assertEquals(work.end, result.first().period.end)
        assertSame(locked, result[1])
        assertSame(past, result[2])
    }

    @Test fun serviceAndTaskSaveAcceptExactBoundariesButRejectOneMinuteOutside() {
        val person = FlightEmployeeDraft(employeeId = "44444444-4444-4444-4444-444444444444", period = work)
        fun errors(employee: FlightEmployeeDraft, arrival: String? = work.originalStartUtc, departure: String? = work.originalEndUtc): List<Set<String>> {
            val service = FlightServiceDraft(serviceId = "33333333-3333-3333-3333-333333333333", period = work, employees = listOf(employee))
            val task = FlightTaskDraft(taskType = "Major", period = work, employees = listOf(employee))
            return listOf(service.serviceInput(zone).validationErrors("AAAAAAAAAAE=", arrival, departure),
                task.taskInput(zone).validationErrors("AAAAAAAAAAE=", arrival, departure))
        }
        errors(person).forEach { assertTrue(it.toString(), it.isEmpty()) }
        errors(person.copy(period = staff("12:59", "14:01").period), null, null).forEach {
            assertTrue("performers.${person.id}.startUtc" in it)
            assertTrue("performers.${person.id}.endUtc" in it)
        }
        errors(person, "2026-11-12T10:01:00Z", "2026-11-12T10:59:00Z").forEach {
            assertTrue("startUtc" in it)
            assertTrue("endUtc" in it)
        }
    }

    @Test fun overnightWorkUsesTheStationDateAndMatchingOffsetAtEachBoundary() {
        val overnight = FlightWorkPeriod("2026-11-11T23:50", "2026-11-12T00:10",
            "2026-11-11T20:50:00Z", "2026-11-11T21:10:00Z")
        val adjusted = listOf(staff("00:01", "00:11")).adjustedToWorkPeriod(overnight, zone, editable = true).single()
        assertEquals("2026-11-12T00:01", adjusted.period.start)
        assertEquals(overnight.originalEndUtc, adjusted.period.originalEndUtc)
        assertNull(adjusted.periodBeforeReset)
    }
}
