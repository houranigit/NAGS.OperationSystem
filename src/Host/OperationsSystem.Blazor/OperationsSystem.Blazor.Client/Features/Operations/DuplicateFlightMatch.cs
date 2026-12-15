using OperationsSystem.Blazor.Client.Api;
using OperationsSystem.Blazor.Client.Localization;

namespace OperationsSystem.Blazor.Client.Features.Operations;

internal readonly record struct DuplicateFlightMatch(int GroupNumber, TimeSpan NearestGap, bool StartsGroup)
{
    public bool IsExact => NearestGap == TimeSpan.Zero;
    public string Label => IsExact ? UiStrings.Flights.ExactSta :
        UiStrings.Flights.ArrivalGap(NearestGap.TotalMinutes < 1 ? "<1" : NearestGap.TotalMinutes.ToString("0.#"));

    public string RowClass => (GroupNumber % 2 == 1 ? "ofl-group-odd" : "ofl-group-even")
        + (IsExact ? " ofl-exact" : "")
        + (StartsGroup ? " ofl-group-start" : "");

    public static Dictionary<Guid, DuplicateFlightMatch> ForPage(PagedResult<DuplicateFlightGroup> page)
    {
        var matches = new Dictionary<Guid, DuplicateFlightMatch>();
        var groupNumber = (page.Page - 1) * page.PageSize;
        foreach (var group in page.Items)
        {
            groupNumber++;
            // Flights arrive in STA order. Only a direct neighbour can be the closest match.
            var rows = group.Flights;
            for (var i = 0; i < rows.Count; i++)
            {
                var sta = rows[i].ScheduledArrivalUtc!.Value;
                var before = i > 0 ? sta - rows[i - 1].ScheduledArrivalUtc!.Value : TimeSpan.MaxValue;
                var after = i + 1 < rows.Count ? rows[i + 1].ScheduledArrivalUtc!.Value - sta : TimeSpan.MaxValue;
                matches.Add(rows[i].Id, new(groupNumber, before < after ? before : after, i == 0));
            }
        }
        return matches;
    }
}
