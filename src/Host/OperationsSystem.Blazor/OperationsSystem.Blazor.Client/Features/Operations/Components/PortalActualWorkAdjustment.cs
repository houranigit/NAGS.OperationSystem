using static OperationsSystem.Blazor.Client.Features.Operations.Components.PortalWorkDraft;

namespace OperationsSystem.Blazor.Client.Features.Operations.Components;

// One per actual, so revising ATA doesn't undo an ATD edit (or vice versa).
public sealed class PortalActualWorkAdjustment(bool arrival)
{
    internal sealed record PeriodEdit(PortalOperationTime Start, PortalOperationTime End, WorkPeriod Before, WorkPeriod After)
    {
        internal bool ZeroMinutes => After.Start == After.End;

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
            if (Before.End != After.End && End.UtcOrNull == After.End && Before.End is { } end)
                End.SetUtc(end);
        }
    }

    internal sealed record WorkEdit(PortalWorkDraft Row, int Number, PeriodEdit Period, List<PeriodEdit> Shifts);

    private readonly List<WorkEdit> edits = [];
    internal IReadOnlyList<WorkEdit> Edits => edits;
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
        edits.Clear();
        Blocked = false;
        Dismissed = false;
    }

    internal void Update(PortalOperationTime actual, IReadOnlyList<PortalWorkDraft> services,
        IReadOnlyList<PortalWorkDraft> tasks, Guid? userId, bool canSaveServices, bool canSaveTasks)
    {
        Undo();
        if (!actual.HasChanged || actual.UtcOrNull is not { } boundary)
            return;

        // Check the whole correction before changing any work or employee time.
        if (!Collect(services, canSaveServices) || !Collect(tasks, canSaveTasks))
        {
            edits.Clear();
            Blocked = true;
            return;
        }

        foreach (var edit in edits)
        {
            edit.Period.Apply();
            foreach (var shift in edit.Shifts)
                shift.Apply();
        }

        bool Collect(IReadOnlyList<PortalWorkDraft> rows, bool canSave)
        {
            for (var i = 0; i < rows.Count; i++)
            {
                var row = rows[i];
                if (row.Deleted || Fit(row.Start, row.End) is not { } period)
                    continue;

                if (!canSave || !row.CanEdit || row.SubmittedByColleague(userId) && !row.CorrectionsUnlocked)
                    return false;

                var shifts = row.Performers.Select(person => Fit(person.Start, person.End)).OfType<PeriodEdit>().ToList();
                if (!row.CanSetEnd && (period.Before.End != period.After.End || shifts.Any(s => s.Before.End != s.After.End)))
                    return false;

                edits.Add(new(row, i + 1, period, shifts));
            }
            return true;
        }

        PeriodEdit? Fit(PortalOperationTime start, PortalOperationTime end)
        {
            if (ReadPeriod(start, end) is not { } before)
                return null;

            var after = new WorkPeriod(Clamp(before.Start), before.End is { } finish ? Clamp(finish) : null);
            return before == after ? null : new(start, end, before, after);
        }

        DateTimeOffset Clamp(DateTimeOffset value) =>
            (arrival ? value < boundary : value > boundary) ? boundary : value;
    }
}
