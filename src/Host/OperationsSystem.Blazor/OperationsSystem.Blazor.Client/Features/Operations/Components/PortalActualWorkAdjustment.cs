using OperationsSystem.Blazor.Client.Api;
using static OperationsSystem.Blazor.Client.Features.Operations.Components.PortalWorkDraft;

namespace OperationsSystem.Blazor.Client.Features.Operations.Components;

// One per actual, so revising ATA doesn't undo an ATD edit (or vice versa).
public sealed class PortalActualWorkAdjustment(bool arrival)
{
    internal sealed record PeriodEdit(PortalOperationTime Start, PortalOperationTime End, WorkPeriod Before, WorkPeriod After)
    {
        internal bool Changed => Before != After;
        internal bool ZeroMinutes => Changed && After.Start == After.End;

        internal void Apply()
        {
            if (Before.Start != After.Start)
                Start.SetUtc(After.Start);
            if (Before.End != After.End && After.End is { } end)
                End.SetUtc(end);
        }

        internal void Undo()
        {
            // A period collapsed to a point can only be restored as a pair.
            if (Before.Start != After.Start && Before.End != After.End &&
                (Start.UtcOrNull != After.Start || End.UtcOrNull != After.End))
                return;

            if (Before.Start != After.Start && Start.UtcOrNull == After.Start)
                Start.SetUtc(Before.Start);
            if (Before.End != After.End && End.UtcOrNull == After.End)
            {
                if (Before.End is { } end)
                    End.SetUtc(end);
                else
                    End.Confirm(null, null);
            }
        }
    }

    internal sealed record WorkEdit(PortalWorkDraft Row, int Number, PeriodEdit Period, List<PeriodEdit> Shifts);
    internal sealed record ResourceEdit(string Name, int? TaskNumber, PeriodEdit Period);

    private readonly List<WorkEdit> edits = [];
    private readonly List<ResourceEdit> resourceEdits = [];
    internal IReadOnlyList<WorkEdit> Edits => edits;
    internal IReadOnlyList<ResourceEdit> ResourceEdits => resourceEdits;
    internal bool Blocked { get; private set; }
    internal bool Dismissed { get; set; }

    internal void Undo()
    {
        foreach (var edit in edits)
        {
            edit.Period.Undo();
            foreach (var shift in edit.Shifts)
                shift.Undo();
        }
        foreach (var resource in resourceEdits)
            resource.Period.Undo();
        edits.Clear();
        resourceEdits.Clear();
        Blocked = false;
        Dismissed = false;
    }

    internal void Update(PortalOperationTime actual, IReadOnlyList<PortalWorkDraft> services,
        IReadOnlyList<PortalWorkDraft> tasks, Guid? userId, bool canSaveServices, bool canSaveTasks,
        IEnumerable<PortalResourceDraft>? flightResources = null, bool canSaveResources = false)
    {
        Undo();
        if (!actual.HasChanged || actual.UtcOrNull is not { } boundary)
            return;

        // Check the whole correction before changing any work or employee time.
        if (!Collect(services, canSaveServices) || !Collect(tasks, canSaveTasks) ||
            !arrival && !CollectResources(flightResources ?? [], null, boundary, canSaveResources, canSaveResources))
        {
            edits.Clear();
            resourceEdits.Clear();
            Blocked = true;
            return;
        }

        foreach (var edit in edits)
        {
            edit.Period.Apply();
            foreach (var shift in edit.Shifts)
                shift.Apply();
        }
        foreach (var resource in resourceEdits)
            resource.Period.Apply();

        bool Collect(IReadOnlyList<PortalWorkDraft> rows, bool canSave)
        {
            for (var i = 0; i < rows.Count; i++)
            {
                var row = rows[i];
                if (row.Deleted || Fit(row.Start, row.End, boundary) is not { } period || arrival && !period.Changed)
                    continue;

                var canEdit = canSave && row.CanEdit && (!row.SubmittedByColleague(userId) || row.CorrectionsUnlocked);
                var canSetEnd = canSave && row.CanSetEnd;
                var limit = !arrival && period.After.End < boundary ? period.After.End.Value : boundary;
                if (!arrival && row.IsTask && !CollectResources(row.DurationResources(), i + 1, limit, canEdit, canSetEnd))
                    return false;
                var shifts = row.Performers.Select(person => Fit(person.Start, person.End, limit))
                    .OfType<PeriodEdit>().Where(edit => edit.Changed).ToList();
                if (!period.Changed && shifts.Count == 0)
                    continue;

                // A colleague's open end can be filled where the editor allows it. Corrections still need an unlock.
                bool EndLocked(PeriodEdit edit) => edit.Before.End != edit.After.End &&
                    (!canSetEnd || edit.End.HasOriginal && !canEdit);
                if (arrival && !canEdit || EndLocked(period) || shifts.Any(EndLocked))
                    return false;

                edits.Add(new(row, i + 1, period, shifts));
            }
            return true;
        }

        bool CollectResources(IEnumerable<PortalResourceDraft> resources, int? taskNumber, DateTimeOffset limit,
            bool canEdit, bool canSetEnd)
        {
            foreach (var resource in resources)
            {
                if (resource.CalculationType != ResourceCalculationType.Duration ||
                    Fit(resource.Start, resource.End, limit) is not { Changed: true } period)
                    continue;
                if (!canSetEnd || resource.End.HasOriginal && !canEdit)
                    return false;

                resourceEdits.Add(new(resource.Name, taskNumber, period));
            }
            return true;
        }

        PeriodEdit? Fit(PortalOperationTime start, PortalOperationTime end, DateTimeOffset limit)
        {
            if (ReadPeriod(start, end) is not { } before)
                return null;

            // Leave conflicting input intact for validation, including an open end when ATD precedes Start.
            var after = arrival
                ? new WorkPeriod(MaxArrival(before.Start), before.End is { } finish ? MaxArrival(finish) : null)
                : before.Start <= limit && (before.End is null || before.End > limit)
                    ? before with { End = limit }
                    : before;
            return new(start, end, before, after);
        }

        DateTimeOffset MaxArrival(DateTimeOffset value) => value < boundary ? boundary : value;
    }
}
