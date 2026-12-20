using OperationsSystem.Blazor.Client.Api;
using OperationsSystem.Blazor.Client.Localization;
using OperationsSystem.Blazor.Client.Shared;

namespace OperationsSystem.Blazor.Client.Features.Operations.Components;

public sealed partial class PortalWorkDraft
{
    internal static void ValidateServicePeriods(IReadOnlyList<PortalWorkDraft> services, DialogValidation errors,
        bool includeUnchanged = false)
    {
        var serviceGroups = services.Select((row, index) => (Row: row, Index: index + 1))
            .Where(item => !item.Row.Deleted && item.Row.ServiceId.HasValue && item.Row.ServiceId != Guid.Empty)
            .Select(item => (item.Row, item.Index, Period: ReadPeriod(item.Row.Start, item.Row.End)))
            .Where(item => item.Period.HasValue)
            .GroupBy(item => item.Row.ServiceId);

        foreach (var group in serviceGroups)
        {
            var periods = group.Select(item => (item.Row, item.Index, Period: item.Period!.Value,
                Validate: includeUnchanged || item.Row.HasChanges())).ToArray();
            for (var first = 0; first < periods.Length; first++)
            for (var second = first + 1; second < periods.Length; second++)
            {
                var left = periods[first];
                var right = periods[second];
                if (!(left.Validate || right.Validate) || !left.Period.ConflictsWith(right.Period))
                    continue;

                if (left.Validate)
                    errors.Add(left.Row.Field("start"), $"Service {left.Index} overlaps Service {right.Index} for the same service.");
                if (right.Validate)
                    errors.Add(right.Row.Field("start"), $"Service {right.Index} overlaps Service {left.Index} for the same service.");
            }
        }
    }

    internal static void ValidateDeparturePeriods(IReadOnlyList<PortalWorkDraft> services, IReadOnlyList<PortalWorkDraft> tasks,
        DialogValidation errors, string departureTimeField, DateTimeOffset? departure = null,
        IEnumerable<PortalResourceDraft>? flightResources = null)
    {
        if (departure.HasValue)
        {
            ValidateDepartureStarts(services, tasks, errors, departureTimeField, departure, flightResources);
            if (errors.HasError(departureTimeField))
                return;

            foreach (var resource in flightResources ?? [])
                if (resource.CalculationType == ResourceCalculationType.Duration &&
                    (resource.End.UtcOrNull is not { } end || end > departure))
                    errors.Add(departureTimeField, UiStrings.Flights.ResourceEndByDeparture(resource.Name));
        }

        Check(services, "Service");
        Check(tasks, "Task");

        void Check(IReadOnlyList<PortalWorkDraft> rows, string kind)
        {
            for (var index = 0; index < rows.Count; index++)
            {
                var row = rows[index];
                if (row.Deleted || row.Start.Local is null)
                    continue;

                if (row.HasOpenWork())
                    errors.Add(departureTimeField, $"Complete {kind} {index + 1} and all its work periods before entering departure.");
            }
        }
    }

    internal static void ValidateDepartureStarts(IReadOnlyList<PortalWorkDraft> services, IReadOnlyList<PortalWorkDraft> tasks,
        DialogValidation errors, string departureTimeField, DateTimeOffset? departure,
        IEnumerable<PortalResourceDraft>? flightResources = null)
    {
        if (departure is not { } atd)
            return;

        CheckRows(services);
        CheckRows(tasks);
        foreach (var resource in flightResources ?? [])
            if (resource.CalculationType == ResourceCalculationType.Duration)
                CheckStart(resource.Name, resource.Start);

        void CheckRows(IReadOnlyList<PortalWorkDraft> rows)
        {
            for (var index = 0; index < rows.Count; index++)
            {
                var row = rows[index];
                if (row.Deleted || row.Start.Local is null)
                    continue;

                var label = row.IsTask ? UiStrings.Flights.TaskNumber(index + 1)
                    : row.ServiceName ?? UiStrings.Flights.ServiceNumber(index + 1);
                CheckStart(label, row.Start);
                for (var i = 0; i < row.Performers.Count; i++)
                {
                    var person = row.Performers[i];
                    var name = person.FullName ?? person.DisplayName ?? UiStrings.Flights.PerformerNumber(i + 1);
                    CheckStart($"{label} · {name}", person.Start);
                }
                foreach (var resource in row.DurationResources())
                    CheckStart($"{label} · {resource.Name}", resource.Start);
            }
        }

        void CheckStart(string label, PortalOperationTime start)
        {
            if (start.UtcOrNull > atd)
                errors.Add(departureTimeField, UiStrings.Flights.DepartureBeforeStart(label, start.DisplayText));
        }
    }

    // Changed records already report these fields when their save requests are built.
    internal static void ValidateOpenWork(IReadOnlyList<PortalWorkDraft> rows, DialogValidation errors)
    {
        foreach (var row in rows)
            if (!row.Deleted && row.Start.Local.HasValue && !row.HasChanges())
                row.HasOpenWork(errors);
    }

    private bool HasOpenWork(DialogValidation? errors = null)
    {
        var open = Incomplete(Id, Start, End);
        if (Performers.Count == 0)
        {
            errors?.Add(Field("performers"), "Select at least one performer before departure.");
            open = true;
        }

        foreach (var person in Performers)
            open |= Incomplete(person.Id, person.Start, person.End);
        foreach (var resource in DurationResources())
            open |= Incomplete(resource.Id, resource.Start, resource.End);
        return open;

        bool Incomplete(Guid id, PortalOperationTime start, PortalOperationTime end)
        {
            if (ReadPeriod(start, end) is { End: not null })
                return false;
            if (errors is null)
                return true;

            var startField = DialogValidation.Field(id, "start");
            var endField = DialogValidation.Field(id, "end");
            var from = start.Read("Start", errors, startField, required: true);
            var to = end.Read("End", errors, endField, required: true);
            if (from == DateTimeOffset.MinValue)
                errors.Add(startField, "Choose a valid start before departure.");
            if (to < from)
                errors.Add(endField, "End cannot be before start.");
            return true;
        }
    }

    internal static void ValidateActualBounds(IReadOnlyList<PortalWorkDraft> work, DialogValidation errors,
        DateTimeOffset? actualArrival, DateTimeOffset? actualDeparture, bool includeUnchanged = false)
    {
        for (var index = 0; index < work.Count; index++)
        {
            var row = work[index];
            if (row.Deleted || row.Start.Local is null || !includeUnchanged && !row.HasChanges())
                continue;

            var label = $"{(row.IsTask ? "Task" : "Service")} {index + 1}";
            Check(row.Id, label, row.Start, row.End);
            for (var personIndex = 0; personIndex < row.Performers.Count; personIndex++)
            {
                var person = row.Performers[personIndex];
                Check(person.Id, $"{label} performer {personIndex + 1}", person.Start, person.End);
            }

            foreach (var resource in row.DurationResources())
                Check(resource.Id, $"{label} {resource.Name}", resource.Start, resource.End);
        }

        void Check(Guid id, string label, PortalOperationTime start, PortalOperationTime end)
        {
            if (start.TryReadUtc(out var from, out _) && from.HasValue)
            {
                if (from < actualArrival)
                    errors.Add(DialogValidation.Field(id, "start"), $"{label} start cannot be before actual arrival.");
                if (from > actualDeparture)
                    errors.Add(DialogValidation.Field(id, "start"), $"{label} start cannot be after actual departure.");
            }

            if (end.TryReadUtc(out var to, out _) && to.HasValue && to > actualDeparture)
                errors.Add(DialogValidation.Field(id, "end"), $"{label} end cannot be after actual departure.");
        }
    }

    internal IEnumerable<PortalResourceDraft> DurationResources() =>
        Tools.Concat(Materials).Concat(GeneralSupports).Where(item => item.CalculationType is ResourceCalculationType.Duration);

    private static void ValidateContainedPeriod(Guid id, string label, DateTimeOffset? start, DateTimeOffset? end,
        string parentLabel, DateTimeOffset? parentStart, DateTimeOffset? parentEnd, DialogValidation errors)
    {
        if (start < parentStart)
            errors.Add(DialogValidation.Field(id, "start"), $"{label} start cannot be before the start of {parentLabel}.");
        if (start > parentEnd)
            errors.Add(DialogValidation.Field(id, "start"), $"{label} start cannot be after the end of {parentLabel}.");
        if (end > parentEnd)
            errors.Add(DialogValidation.Field(id, "end"), $"{label} end cannot be after the end of {parentLabel}.");
    }

    private static void ValidatePerformerPeriods(IReadOnlyList<PortalFlightPerformerRequest> performers, string label,
        DialogValidation errors)
    {
        var employeeGroups = performers.Select((input, index) => (Input: input, Index: index + 1))
            .Where(item => item.Input.StaffMemberId != Guid.Empty && item.Input.StartUtc != default &&
                !errors.HasError(DialogValidation.Field(item.Input.Id, "start")) &&
                !errors.HasError(DialogValidation.Field(item.Input.Id, "end")))
            .GroupBy(item => item.Input.StaffMemberId);

        foreach (var employee in employeeGroups)
        {
            var periods = employee.Select(item => (item.Input.Id, item.Index,
                Period: new WorkPeriod(item.Input.StartUtc, item.Input.EndUtc))).ToArray();
            for (var first = 0; first < periods.Length; first++)
            for (var second = first + 1; second < periods.Length; second++)
            {
                var left = periods[first];
                var right = periods[second];
                if (left.Period.ConflictsWith(right.Period))
                    errors.Add(DialogValidation.Field(right.Id, "start"),
                        $"{label} performer {right.Index} overlaps performer {left.Index} for the same employee.");
            }
        }
    }

    internal static WorkPeriod? ReadPeriod(PortalOperationTime start, PortalOperationTime end)
    {
        if (!start.TryReadUtc(out var from, out _) || from is not { } utcStart || utcStart == default ||
            !end.TryReadUtc(out var to, out _) || to < utcStart)
            return null;

        return new(utcStart, to);
    }

    // The domain allows adjacent periods and distinct zero-duration periods, but never identical periods.
    internal readonly record struct WorkPeriod(DateTimeOffset Start, DateTimeOffset? End)
    {
        public bool ConflictsWith(WorkPeriod other) => this == other ||
            End != Start && other.End != other.Start &&
            (!other.End.HasValue || Start < other.End.Value) && (!End.HasValue || other.Start < End.Value);
    }
}
