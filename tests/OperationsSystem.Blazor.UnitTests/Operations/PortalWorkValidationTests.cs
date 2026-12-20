using OperationsSystem.Blazor.Client.Api;
using OperationsSystem.Blazor.Client.Features.Operations.Components;
using OperationsSystem.Blazor.Client.Shared;
using OperationsSystem.Blazor.Client.State;
using Shouldly;

namespace OperationsSystem.Blazor.UnitTests.Operations;

public sealed class PortalWorkValidationTests
{
    private static readonly StationTimeZone Zone = StationTimeZone.FromId("UTC");
    private static readonly DateTimeOffset Hour = new(2026, 11, 22, 10, 0, 0, TimeSpan.Zero);
    private static readonly Guid ServiceId = Guid.NewGuid();

    [Fact]
    public void Pasting_a_performer_time_copies_the_station_date_and_minute_to_another_period()
    {
        var zone = StationTimeZone.FromId("Asia/Riyadh");
        var source = new PortalOperationTime(zone, Hour.AddHours(12));
        var target = new PortalOperationTime(zone);

        source.DisplayText.ShouldBe("2026-11-23 01:00");
        target.TryPaste(source.DisplayText).ShouldBeTrue();
        target.Read("Start", new List<string>()).ShouldBe(Hour.AddHours(12));
        target.TryPaste("2026-11-23 01:30").ShouldBeTrue();
        target.Read("Start", new List<string>()).ShouldBe(Hour.AddHours(12).AddMinutes(30));
    }

    [Fact]
    public void Invalid_or_unchanged_pastes_leave_the_saved_instant_intact()
    {
        var saved = Hour.AddSeconds(25);
        var time = new PortalOperationTime(Zone, saved);

        time.TryPaste("2026-02-30 10:00").ShouldBeFalse();
        time.TryPaste("10:00").ShouldBeFalse();
        time.TryPaste(time.DisplayText).ShouldBeTrue();
        time.HasChanged.ShouldBeFalse();
        time.Read("End", new List<string>()).ShouldBe(saved);
    }

    [Fact]
    public void Opening_an_empty_period_uses_the_current_station_minute_each_time_until_confirmed()
    {
        var time = new PortalOperationTime(StationTimeZone.FromId("Asia/Riyadh"));
        var click = Hour.AddHours(12).AddSeconds(45);

        time.PickerDefault(null, click).ShouldBe(Hour.AddHours(12));
        var later = time.PickerDefault(null, click.AddMinutes(5)).ShouldNotBeNull();
        time.ToLocal(later).ShouldBe(new DateTime(2026, 11, 23, 1, 5, 0));
        time.HasChanged.ShouldBeFalse();
        time.Local.ShouldBeNull();

        time.Confirm(time.ToLocal(later).AddMinutes(1), later);
        time.PickerDefault(Hour, click).ShouldBeNull();
        time.Read("Start", new List<string>()).ShouldBe(later.AddMinutes(1));
    }

    [Fact]
    public void Accepting_a_scheduled_flight_time_preserves_its_exact_instant_in_a_repeated_station_hour()
    {
        var time = new PortalOperationTime(StationTimeZone.FromId("America/Chicago"));
        var scheduled = new DateTimeOffset(2026, 11, 1, 7, 30, 0, TimeSpan.Zero);
        var suggested = time.PickerDefault(scheduled, Hour).ShouldNotBeNull();

        time.ToLocal(suggested).ShouldBe(new DateTime(2026, 11, 1, 1, 30, 0));
        time.HasChanged.ShouldBeFalse();
        time.Confirm(time.ToLocal(suggested), suggested);
        time.Read("Arrival", new List<string>()).ShouldBe(scheduled);
    }

    [Fact]
    public void Same_service_periods_allow_adjacency_and_distinct_zero_duration_but_reject_duplicates_and_overlap()
    {
        var first = Service(Hour, Hour.AddHours(1));
        var adjacent = Service(Hour.AddHours(1), Hour.AddHours(2));
        var moment = Service(Hour.AddMinutes(30), Hour.AddMinutes(30));
        var otherService = Service(Hour, Hour.AddHours(1), Guid.NewGuid());
        var errors = new DialogValidation();

        PortalWorkDraft.ValidateServicePeriods([first, adjacent, moment, otherService], errors);
        errors.Count.ShouldBe(0);

        var duplicateMoment = Service(Hour.AddMinutes(30), Hour.AddMinutes(30));
        var overlapping = Service(Hour.AddMinutes(45), null);
        PortalWorkDraft.ValidateServicePeriods([first, adjacent, moment, duplicateMoment, overlapping, otherService], errors);

        errors.HasError(DialogValidation.Field(duplicateMoment.Id, "start")).ShouldBeTrue();
        errors.HasError(DialogValidation.Field(overlapping.Id, "start")).ShouldBeTrue();
        errors.HasErrorFor(otherService.Id).ShouldBeFalse();
    }

    [Fact]
    public void Same_service_period_validation_includes_retained_work_when_a_record_changes()
    {
        var first = PortalWorkDraft.From(RecordedService(Hour, Hour.AddHours(1)), Zone);
        var second = PortalWorkDraft.From(RecordedService(Hour.AddMinutes(30), Hour.AddHours(2)), Zone);
        var errors = new DialogValidation();

        PortalWorkDraft.ValidateServicePeriods([first, second], errors);
        errors.Count.ShouldBe(0);

        second.Notes = "Updated.";
        PortalWorkDraft.ValidateServicePeriods([first, second], errors);

        errors.HasErrorFor(first.Id).ShouldBeFalse();
        errors.HasError(DialogValidation.Field(second.Id, "start")).ShouldBeTrue();
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void Performer_fields_report_overlap_invalid_bounds_and_open_periods(bool isTask)
    {
        var work = new PortalWorkDraft(Guid.NewGuid(), isTask, Zone, Hour, Hour.AddHours(1)) { ServiceId = ServiceId };
        var staffId = Guid.NewGuid();
        var first = Performer(staffId, Hour.AddMinutes(5), Hour.AddMinutes(30));
        var overlapping = Performer(staffId, Hour.AddMinutes(20), Hour.AddMinutes(45));
        var early = Performer(Guid.NewGuid(), Hour.AddMinutes(-15), Hour);
        var late = Performer(Guid.NewGuid(), Hour.AddMinutes(30), Hour.AddHours(2));
        var active = Performer(Guid.NewGuid(), Hour.AddMinutes(10), null);
        work.Performers.AddRange([first, overlapping, early, late, active]);
        var errors = new DialogValidation();

        if (isTask)
            work.ToTaskChange(1, errors);
        else
            work.ToServiceChange(1, errors);

        errors.HasError(DialogValidation.Field(overlapping.Id, "start")).ShouldBeTrue();
        errors.HasError(DialogValidation.Field(early.Id, "start")).ShouldBeTrue();
        errors.HasError(DialogValidation.Field(late.Id, "end")).ShouldBeTrue();
        errors.HasError(DialogValidation.Field(active.Id, "end")).ShouldBeTrue();
        errors.HasError(DialogValidation.Field(work.Id, "end")).ShouldBeTrue();
        errors.HasErrorFor(first.Id).ShouldBeFalse();
    }

    [Fact]
    public void Confirming_work_times_clips_starts_without_reopening_shifts_or_changing_resources()
    {
        var work = new PortalWorkDraft(Guid.NewGuid(), true, Zone, Hour);
        var early = Performer(Guid.NewGuid(), Hour.AddMinutes(-5), Hour.AddMinutes(15));
        var finishedBefore = Performer(Guid.NewGuid(), Hour.AddHours(-1), Hour.AddMinutes(-10));
        var blank = new PortalPerformerDraft(Guid.NewGuid(), Zone);
        var openTool = Resource(ResourceCalculationType.Duration, Hour, null);
        work.Performers.AddRange([early, finishedBefore, blank]);
        work.Tools.Add(openTool);

        work.AdjustPerformerPeriods(editable: true);
        early.Start.UtcOrNull.ShouldBe(Hour);
        early.End.UtcOrNull.ShouldBe(Hour.AddMinutes(15));
        blank.Start.UtcOrNull.ShouldBe(Hour);
        blank.End.Local.ShouldBeNull();
        finishedBefore.End.UtcOrNull.ShouldBe(Hour.AddMinutes(-10));
        finishedBefore.PeriodBeforeReset.ShouldBeNull();

        var end = Hour.AddMinutes(30).AddSeconds(25);
        work.End.SetUtc(end);
        work.AdjustPerformerPeriods(editable: true);
        finishedBefore.Start.UtcOrNull.ShouldBe(Hour);
        finishedBefore.End.UtcOrNull.ShouldBe(end);
        finishedBefore.PeriodBeforeReset.ShouldNotBeNull().End.ShouldBe(Zone.ToLocalDateTime(Hour.AddMinutes(-10)));
        blank.End.UtcOrNull.ShouldBe(end);
        openTool.End.Local.ShouldBeNull();

        work.End.SetUtc(Hour.AddHours(1));
        work.AdjustPerformerPeriods(editable: true);
        work.End.Confirm(null, null);
        work.AdjustPerformerPeriods(editable: true);
        blank.End.UtcOrNull.ShouldBe(end);
        early.End.UtcOrNull.ShouldBe(Hour.AddMinutes(15));
    }

    [Fact]
    public void Closing_locked_work_can_only_change_originally_open_ends_that_fit()
    {
        var work = PortalWorkDraft.From(RecordedService(Hour, null) with
        {
            Performers =
            [
                new(Guid.NewGuid(), Guid.NewGuid(), "Open", "E1", Hour, null),
                new(Guid.NewGuid(), Guid.NewGuid(), "Done", "E2", Hour, Hour.AddMinutes(45)),
                new(Guid.NewGuid(), Guid.NewGuid(), "Later", "E3", Hour.AddHours(1), null)
            ]
        }, Zone);
        work.End.SetUtc(Hour.AddMinutes(30));
        work.AdjustPerformerPeriods(editable: false);
        work.End.SetUtc(Hour.AddMinutes(25));
        work.AdjustPerformerPeriods(editable: false);

        work.Performers[0].End.UtcOrNull.ShouldBe(Hour.AddMinutes(25));
        work.Performers[1].End.UtcOrNull.ShouldBe(Hour.AddMinutes(45));
        work.Performers[2].Start.UtcOrNull.ShouldBe(Hour.AddHours(1));
        work.Performers[2].End.Local.ShouldBeNull();
        work.Performers.All(person => person.PeriodBeforeReset is null).ShouldBeTrue();
        var errors = new DialogValidation();
        work.ToServiceChange(1, errors);
        errors.HasErrorFor(work.Performers[1].Id).ShouldBeTrue();
        errors.HasErrorFor(work.Performers[2].Id).ShouldBeTrue();
    }

    [Fact]
    public void Invalid_or_incomplete_work_and_reversed_shifts_remain_available_for_correction()
    {
        var work = Service(null, Hour.AddMinutes(30));
        var open = Performer(Guid.NewGuid(), Hour, null);
        var reversed = Performer(Guid.NewGuid(), Hour.AddMinutes(45), Hour.AddMinutes(35));
        work.Performers.AddRange([open, reversed]);

        work.AdjustPerformerPeriods(editable: true);
        open.End.Local.ShouldBeNull();
        work.Start.SetUtc(Hour.AddHours(1));
        work.AdjustPerformerPeriods(editable: true);
        open.Start.UtcOrNull.ShouldBe(Hour);
        open.End.Local.ShouldBeNull();
        work.Start.SetUtc(Hour);
        work.AdjustPerformerPeriods(editable: true);
        reversed.Start.UtcOrNull.ShouldBe(Hour.AddMinutes(45));
        reversed.End.UtcOrNull.ShouldBe(Hour.AddMinutes(35));
        reversed.PeriodBeforeReset.ShouldBeNull();
    }

    [Fact]
    public void Shift_adjustment_keeps_the_exact_instant_across_a_repeated_station_hour()
    {
        var zone = StationTimeZone.FromId("America/Chicago");
        var end = new DateTimeOffset(2026, 11, 1, 6, 30, 0, TimeSpan.Zero);
        var work = new PortalWorkDraft(Guid.NewGuid(), false, zone, end.AddHours(-1), end);
        var later = new PortalPerformerDraft(Guid.NewGuid(), zone, end.AddMinutes(-15), end.AddHours(1));
        work.Performers.Add(later);
        later.End.Local.ShouldBe(work.End.Local);
        work.AdjustPerformerPeriods(editable: true);
        later.End.UtcOrNull.ShouldBe(end);
        later.End.HasChanged.ShouldBeTrue();
    }

    [Fact]
    public void Performer_edits_never_fill_missing_boundaries_or_move_a_protected_time()
    {
        var shift = Performer(Guid.NewGuid(), Hour.AddMinutes(-10), Hour.AddMinutes(80));
        var blank = Service(null, null);
        var locked = PortalWorkDraft.From(RecordedService(Hour, Hour.AddHours(1)) with { CanEdit = false }, Zone);
        var endLocked = PortalWorkDraft.From(RecordedService(Hour, Hour.AddHours(1)) with { CanSetEnd = false }, Zone);
        foreach (var work in new[] { blank, locked, endLocked })
        {
            work.ExtendForPerformerEdit(shift, true, null, null);
            work.ExtendForPerformerEdit(shift, false, null, null);
        }
        blank.Start.Local.ShouldBeNull();
        blank.End.Local.ShouldBeNull();
        locked.HasChanges().ShouldBeFalse();
        endLocked.Start.UtcOrNull.ShouldBe(shift.Start.UtcOrNull);
        endLocked.End.UtcOrNull.ShouldBe(Hour.AddHours(1));
    }

    [Fact]
    public void Only_the_edited_boundary_of_a_valid_shift_can_extend_work()
    {
        var work = Service(Hour, Hour.AddHours(1));
        var shift = Performer(Guid.NewGuid(), Hour.AddMinutes(-15), Hour.AddMinutes(90));
        work.ExtendForPerformerEdit(shift, false, null, null);
        work.Start.UtcOrNull.ShouldBe(Hour);
        work.End.UtcOrNull.ShouldBe(Hour.AddMinutes(90));

        shift.End.SetUtc(Hour.AddMinutes(-20));
        work.ExtendForPerformerEdit(shift, true, null, null);
        work.Start.UtcOrNull.ShouldBe(Hour);
        shift.End.Confirm(null, null);
        work.ExtendForPerformerEdit(shift, true, null, null);
        work.Start.UtcOrNull.ShouldBe(Hour.AddMinutes(-15));
        work.End.UtcOrNull.ShouldBe(Hour.AddMinutes(90));
    }

    [Fact]
    public void Task_duration_resources_must_fit_and_close_while_quantity_resources_need_no_period()
    {
        var task = new PortalWorkDraft(Guid.NewGuid(), true, Zone, Hour, Hour.AddHours(1));
        task.Performers.Add(Performer(Guid.NewGuid(), Hour, Hour.AddHours(1)));
        var earlyTool = Resource(ResourceCalculationType.Duration, Hour.AddMinutes(-5), Hour);
        var openMaterial = Resource(ResourceCalculationType.Duration, Hour, null);
        var lateSupport = Resource(ResourceCalculationType.Duration, Hour, Hour.AddHours(2));
        var quantity = Resource(ResourceCalculationType.Quantity, null, null);
        task.Tools.Add(earlyTool);
        task.Materials.Add(openMaterial);
        task.GeneralSupports.AddRange([lateSupport, quantity]);
        var errors = new DialogValidation();

        task.ToTaskChange(1, errors);

        errors.HasError(DialogValidation.Field(earlyTool.Id, "start")).ShouldBeTrue();
        errors.HasError(DialogValidation.Field(openMaterial.Id, "end")).ShouldBeTrue();
        errors.HasError(DialogValidation.Field(lateSupport.Id, "end")).ShouldBeTrue();
        errors.HasError(DialogValidation.Field(task.Id, "end")).ShouldBeTrue();
        errors.HasErrorFor(quantity.Id).ShouldBeFalse();
    }

    [Fact]
    public void Departure_highlights_each_incomplete_recorded_period_on_its_own_field()
    {
        var service = PortalWorkDraft.From(RecordedService(Hour, Hour.AddHours(1)), Zone);
        var performer = new PortalFlightPerformer(Guid.NewGuid(), Guid.NewGuid(), "Staff", "E1", Hour, null);
        var tool = new PortalFlightResource(Guid.NewGuid(), Guid.NewGuid(), "Tool", ResourceCalculationType.Duration, null, Hour, null, null);
        var recorded = new PortalFlightTask(Guid.NewGuid(), 0, null, null, null, Hour, null, null, null,
            [performer], [tool], [], [], [], true, true, true, true, null, null, Guid.NewGuid(), false);
        var task = PortalWorkDraft.From(recorded, Zone);
        var errors = new DialogValidation();

        PortalWorkDraft.ValidateOpenWork([service, task], errors);

        errors.HasError(DialogValidation.Field(service.Id, "performers")).ShouldBeTrue();
        errors.HasError(DialogValidation.Field(service.Id, "end")).ShouldBeFalse();
        errors.HasError(DialogValidation.Field(task.Id, "end")).ShouldBeTrue();
        errors.HasError(DialogValidation.Field(performer.Id, "end")).ShouldBeTrue();
        errors.HasError(DialogValidation.Field(tool.Id, "end")).ShouldBeTrue();
    }

    [Fact]
    public void Missing_employee_is_reported_on_the_performed_by_selector()
    {
        var service = Service(Hour, null);
        service.Performers.Add(Performer(Guid.Empty, Hour, null));
        var errors = new DialogValidation();

        service.ToServiceChange(1, errors);

        errors.HasError(DialogValidation.Field(service.Id, "performers")).ShouldBeTrue();
    }

    [Fact]
    public void Departure_validation_ignores_unstarted_and_removed_work_and_detects_open_duration_resources()
    {
        var unstarted = Service(null, null);
        var removed = Service(Hour, null);
        removed.Deleted = true;
        var task = new PortalWorkDraft(Guid.NewGuid(), true, Zone, Hour, Hour.AddHours(1));
        task.Performers.Add(Performer(Guid.NewGuid(), Hour, Hour.AddHours(1)));
        var errors = new DialogValidation();
        const string field = "departure-time";

        PortalWorkDraft.ValidateDeparturePeriods([unstarted, removed], [task], errors, field);
        errors.Count.ShouldBe(0);

        task.Tools.Add(Resource(ResourceCalculationType.Duration, Hour, null));
        PortalWorkDraft.ValidateDeparturePeriods([unstarted, removed], [task], errors, field);

        errors.HasError(field).ShouldBeTrue();
        errors.Messages.Single().ShouldContain("Task 1");
    }

    [Fact]
    public void Departure_requires_a_started_planned_service_and_its_performers_to_finish()
    {
        var planned = new PlannedServiceModel(ServiceId, "Planned service", false);
        var service = PortalWorkDraft.FromPlan(planned, Guid.NewGuid(), null, Zone, Hour);
        var errors = new DialogValidation();
        const string field = "departure-time";

        PortalWorkDraft.ValidateDeparturePeriods([service], [], errors, field);
        errors.HasError(field).ShouldBeTrue();

        service.End.Local = Zone.ToLocalDateTime(Hour.AddHours(1));
        errors = new();
        PortalWorkDraft.ValidateDeparturePeriods([service], [], errors, field);
        errors.HasError(field).ShouldBeTrue();

        service.Performers.Single().End.Local = service.End.Local;
        errors = new();
        PortalWorkDraft.ValidateDeparturePeriods([service], [], errors, field);
        errors.Count.ShouldBe(0);
    }

    [Fact]
    public void Arrival_adjusts_only_the_affected_periods_and_leaves_resources_for_manual_correction()
    {
        var ata = new PortalOperationTime(Zone, Hour);
        ata.SetUtc(Hour.AddMinutes(20));
        var work = new PortalWorkDraft(Guid.NewGuid(), true, Zone, Hour);
        var finished = Performer(Guid.NewGuid(), Hour, Hour.AddMinutes(10));
        var active = Performer(Guid.NewGuid(), Hour.AddMinutes(5), null);
        var later = Performer(Guid.NewGuid(), Hour.AddMinutes(25), Hour.AddMinutes(40));
        var resource = Resource(ResourceCalculationType.Duration, Hour, Hour.AddMinutes(30));
        work.Performers.AddRange([finished, active, later]);
        work.Tools.Add(resource);
        var deleted = Service(Hour, Hour.AddHours(1));
        deleted.Deleted = true;
        var reversed = Service(Hour.AddMinutes(10), Hour);
        var adjustment = new PortalActualWorkAdjustment(arrival: true);

        adjustment.Update(ata, [deleted, reversed], [work], null, true, true);

        work.Start.UtcOrNull.ShouldBe(ata.UtcOrNull);
        work.End.Local.ShouldBeNull();
        finished.Start.UtcOrNull.ShouldBe(ata.UtcOrNull);
        finished.End.UtcOrNull.ShouldBe(ata.UtcOrNull);
        active.Start.UtcOrNull.ShouldBe(ata.UtcOrNull);
        active.End.Local.ShouldBeNull();
        later.Start.HasChanged.ShouldBeFalse();
        later.End.HasChanged.ShouldBeFalse();
        resource.Start.UtcOrNull.ShouldBe(Hour);
        var errors = new DialogValidation();
        work.ToTaskChange(1, errors);
        errors.HasError(DialogValidation.Field(resource.Id, "start")).ShouldBeTrue();
        deleted.Start.HasChanged.ShouldBeFalse();
        reversed.Start.HasChanged.ShouldBeFalse();
    }

    [Fact]
    public void Departure_honors_earlier_parent_ends_and_restores_only_automatic_changes_on_clear()
    {
        var taskEnd = Hour.AddMinutes(30);
        var task = new PortalWorkDraft(Guid.NewGuid(), true, Zone, Hour, taskEnd);
        var completed = Performer(Guid.NewGuid(), Hour, Hour.AddMinutes(10));
        var open = Performer(Guid.NewGuid(), Hour.AddMinutes(15), null);
        task.Performers.AddRange([completed, open]);
        var material = Resource(ResourceCalculationType.Duration, Hour, null);
        task.Materials.Add(material);
        var support = Resource(ResourceCalculationType.Duration, Hour, Hour.AddHours(1));
        var quantity = Resource(ResourceCalculationType.Quantity, null, null);
        var atd = new PortalOperationTime(Zone);
        var adjustment = new PortalActualWorkAdjustment(arrival: false);

        atd.SetUtc(Hour.AddMinutes(40));
        adjustment.Update(atd, [], [task], null, true, true, [support, quantity], true);
        task.End.UtcOrNull.ShouldBe(taskEnd);
        completed.End.HasChanged.ShouldBeFalse();
        open.End.UtcOrNull.ShouldBe(taskEnd);
        material.End.UtcOrNull.ShouldBe(taskEnd);
        support.End.UtcOrNull.ShouldBe(atd.UtcOrNull);
        quantity.End.Local.ShouldBeNull();

        material.End.SetUtc(Hour.AddMinutes(25));
        atd.Confirm(null, null);
        adjustment.Update(atd, [], [task], null, true, true, [support, quantity], true);
        open.End.UtcOrNull.ShouldBeNull();
        material.End.UtcOrNull.ShouldBe(Hour.AddMinutes(25));
        support.End.UtcOrNull.ShouldBe(Hour.AddHours(1));
    }

    [Fact]
    public void Departure_preserves_conflicts_closes_valid_periods_and_allows_equal_starts()
    {
        var atd = new PortalOperationTime(Zone);
        var late = Hour.AddMinutes(50);
        var service = Service(late, null);
        var task = new PortalWorkDraft(Guid.NewGuid(), true, Zone, Hour);
        var open = Performer(Guid.NewGuid(), Hour, null);
        var later = Performer(Guid.NewGuid(), late, Hour.AddHours(1));
        task.Performers.AddRange([open, later]);
        var tool = Resource(ResourceCalculationType.Duration, late, null);
        task.Tools.Add(tool);
        var support = Resource(ResourceCalculationType.Duration, late, Hour.AddHours(1));
        var adjustment = new PortalActualWorkAdjustment(arrival: false);

        atd.SetUtc(Hour.AddMinutes(40));
        adjustment.Update(atd, [service], [task], null, true, true, [support], true);
        task.End.UtcOrNull.ShouldBe(atd.UtcOrNull);
        open.End.UtcOrNull.ShouldBe(atd.UtcOrNull);
        later.Start.UtcOrNull.ShouldBe(late);
        later.End.UtcOrNull.ShouldBe(Hour.AddHours(1));
        service.Start.UtcOrNull.ShouldBe(late);
        service.End.UtcOrNull.ShouldBeNull();
        tool.End.UtcOrNull.ShouldBeNull();
        support.End.UtcOrNull.ShouldBe(Hour.AddHours(1));
        var errors = new DialogValidation();
        PortalWorkDraft.ValidateDeparturePeriods([service], [task], errors, "atd", atd.UtcOrNull, [support]);
        errors.For("atd").Count().ShouldBe(4);

        atd.SetUtc(late);
        adjustment.Update(atd, [service], [task], null, true, true, [support], true);
        service.End.UtcOrNull.ShouldBe(late);
        later.End.UtcOrNull.ShouldBe(late);
        tool.End.UtcOrNull.ShouldBe(late);
        support.End.UtcOrNull.ShouldBe(late);
        errors = new();
        PortalWorkDraft.ValidateDepartureStarts([service], [task], errors, "atd", atd.UtcOrNull, [support]);
        errors.Count.ShouldBe(0);
    }

    [Fact]
    public void Departure_closes_authorized_open_colleague_work_but_never_edits_read_only_records()
    {
        var saved = RecordedService(Hour, null) with { CanEdit = false };
        var service = PortalWorkDraft.From(saved, Zone);
        var open = Performer(Guid.NewGuid(), Hour, null);
        service.Performers.Add(open);
        var resource = Resource(ResourceCalculationType.Duration, Hour, null);
        var atd = new PortalOperationTime(Zone);
        atd.SetUtc(Hour.AddMinutes(30));
        var adjustment = new PortalActualWorkAdjustment(arrival: false);

        adjustment.Update(atd, [service], [], null, false, true);
        adjustment.Blocked.ShouldBeTrue();
        service.End.UtcOrNull.ShouldBeNull();
        adjustment.Update(atd, [service], [], null, true, true, [resource], false);
        adjustment.Blocked.ShouldBeTrue();
        resource.End.UtcOrNull.ShouldBeNull();
        service.End.UtcOrNull.ShouldBeNull();
        adjustment.Update(atd, [service], [], null, true, true, [resource], true);
        adjustment.Blocked.ShouldBeFalse();
        service.End.UtcOrNull.ShouldBe(atd.UtcOrNull);
        open.End.UtcOrNull.ShouldBe(atd.UtcOrNull);
        resource.End.UtcOrNull.ShouldBe(atd.UtcOrNull);
    }

    [Fact]
    public void Revising_and_clearing_actuals_preserves_the_other_boundary_and_manual_shift_edits()
    {
        var service = Service(Hour, Hour.AddHours(1));
        var person = Performer(Guid.NewGuid(), Hour.AddMinutes(5), Hour.AddMinutes(55));
        service.Performers.Add(person);
        var ata = new PortalOperationTime(Zone, Hour);
        var atd = new PortalOperationTime(Zone);
        var arrival = new PortalActualWorkAdjustment(arrival: true);
        var departure = new PortalActualWorkAdjustment(arrival: false);
        ata.SetUtc(Hour.AddMinutes(20));
        arrival.Update(ata, [service], [], null, true, true);
        atd.SetUtc(Hour.AddMinutes(40));
        departure.Update(atd, [service], [], null, true, true);
        person.Start.SetUtc(Hour.AddMinutes(25));

        ata.SetUtc(Hour);
        arrival.Update(ata, [service], [], null, true, true);
        service.Start.UtcOrNull.ShouldBe(Hour);
        person.Start.UtcOrNull.ShouldBe(Hour.AddMinutes(25));
        service.End.UtcOrNull.ShouldBe(atd.UtcOrNull);
        person.End.UtcOrNull.ShouldBe(atd.UtcOrNull);

        atd.Confirm(null, null);
        departure.Update(atd, [service], [], null, true, true);
        service.End.UtcOrNull.ShouldBe(Hour.AddHours(1));
        person.End.UtcOrNull.ShouldBe(Hour.AddMinutes(55));
        person.Start.UtcOrNull.ShouldBe(Hour.AddMinutes(25));
    }

    [Theory]
    [InlineData(false, true, true, true)]
    [InlineData(true, false, true, true)]
    [InlineData(true, true, false, true)]
    [InlineData(true, true, true, false)]
    public void A_restricted_record_prevents_partial_corrections(bool canSave, bool canEdit, bool canSetEnd, bool unlocked)
    {
        var first = Service(Hour, Hour.AddHours(1));
        var second = PortalWorkDraft.From(RecordedService(Hour, Hour.AddHours(1)) with
        {
            CanEdit = canEdit, CanSetEnd = canSetEnd
        }, Zone);
        second.CorrectionsUnlocked = unlocked;
        var atd = new PortalOperationTime(Zone);
        atd.SetUtc(Hour.AddMinutes(30));
        var adjustment = new PortalActualWorkAdjustment(arrival: false);

        adjustment.Update(atd, [first, second], [], Guid.NewGuid(), canSave, true);

        adjustment.Blocked.ShouldBeTrue();
        first.End.HasChanged.ShouldBeFalse();
        second.HasChanges().ShouldBeFalse();
    }

    [Fact]
    public void An_actual_in_the_repeated_station_hour_can_change_a_saved_instant_without_changing_the_clock_display()
    {
        var zone = StationTimeZone.FromId("America/Chicago");
        var start = new DateTimeOffset(2026, 11, 1, 6, 30, 0, TimeSpan.Zero);
        var saved = RecordedService(start, start.AddHours(2));
        var service = PortalWorkDraft.From(saved, zone);
        var ata = new PortalOperationTime(zone);
        ata.SetUtc(start.AddHours(1));
        var adjustment = new PortalActualWorkAdjustment(arrival: true);

        adjustment.Update(ata, [service], [], saved.CreatedByUserId, true, true);

        service.Start.Local.ShouldBe(zone.ToLocalDateTime(start));
        service.Start.UtcOrNull.ShouldBe(start.AddHours(1));
        service.HasChanges().ShouldBeTrue();
        adjustment.Undo();
        service.HasChanges().ShouldBeFalse();
    }

    [Fact]
    public void Actual_bounds_report_periods_on_retained_records_when_actual_time_changes()
    {
        var existing = PortalWorkDraft.From(RecordedService(Hour, Hour.AddHours(1)), Zone);
        var errors = new DialogValidation();

        PortalWorkDraft.ValidateActualBounds([existing], errors, Hour.AddMinutes(15), Hour.AddMinutes(45));
        errors.Count.ShouldBe(0);

        PortalWorkDraft.ValidateActualBounds([existing], errors, Hour.AddMinutes(15), Hour.AddMinutes(45), includeUnchanged: true);
        errors.HasError(DialogValidation.Field(existing.Id, "start")).ShouldBeTrue();
        errors.HasError(DialogValidation.Field(existing.Id, "end")).ShouldBeTrue();
    }

    private static PortalWorkDraft Service(DateTimeOffset? start, DateTimeOffset? end, Guid? serviceId = null) =>
        new(Guid.NewGuid(), false, Zone, start, end) { ServiceId = serviceId ?? ServiceId };

    private static PortalFlightService RecordedService(DateTimeOffset start, DateTimeOffset? end) =>
        new(Guid.NewGuid(), ServiceId, "Service", start, end, null, null, [], [],
            true, true, true, true, null, null, Guid.NewGuid(), false);

    private static PortalPerformerDraft Performer(Guid staffId, DateTimeOffset start, DateTimeOffset? end) =>
        new(Guid.NewGuid(), Zone, start, end) { StaffMemberId = staffId };

    private static PortalResourceDraft Resource(ResourceCalculationType type, DateTimeOffset? start, DateTimeOffset? end) =>
        new(Guid.NewGuid(), Guid.NewGuid(), "Resource", type, Zone, start, end)
        {
            Quantity = type == ResourceCalculationType.Quantity ? 1 : null
        };
}
