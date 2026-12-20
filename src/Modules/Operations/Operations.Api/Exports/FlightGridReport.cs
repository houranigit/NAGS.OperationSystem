using Operations.Application.Contracts;
using Operations.Application.Features.Flights;
using Operations.Domain.Flights;

namespace Operations.Api.Exports;

/// <summary>The register query already applied visibility, filters and sorting. Summarize exactly those rows.</summary>
internal sealed class FlightGridReport
{
    internal sealed record Breakdown(string Name, int Count);
    internal sealed record Highlight(string Label, int Fill, int Accent, int Text);

    private static readonly Highlight Landing = new("Per Landing", 0xFFF5D5, 0xD39919, 0x845604);
    private static readonly Highlight Cancellation = new("Canceled", 0xFFE7E8, 0xC1434F, 0xA0312D);
    private static readonly Highlight Conflict = new("Conflict", 0xF6D2DF, 0xA61D4F, 0x8D173A);

    public IReadOnlyList<FlightExportRowDto> Rows { get; }
    public FlightExportCriteria Criteria { get; }
    public IReadOnlyList<Breakdown> Stations { get; }
    public IReadOnlyList<Breakdown> Customers { get; }
    public int Approved { get; }
    public int WithServices { get; }
    public int WithRemarks { get; }
    public int PerLanding { get; }
    public int Canceled { get; }
    public int Conflicts { get; }
    public IReadOnlyList<(Highlight Style, int Count)> Highlights { get; }

    public FlightGridReport(IReadOnlyList<FlightExportRowDto> rows, FlightExportCriteria criteria)
    {
        Rows = rows;
        Criteria = criteria;
        Stations = Group(rows, r => r.StationId, r => r.StationName);
        Customers = Group(rows, r => r.CustomerId, r => r.CustomerName);
        // Pending RTR can retain its original number while approval is suspended.
        Approved = rows.Count(r => r.ApprovedWorkOrder?.WorkOrderStatus == nameof(FlightApprovalStatus.Approved));
        WithServices = rows.Count(r => !string.IsNullOrWhiteSpace(FlightExportDocumentFactory.PdfServices(r)));
        WithRemarks = rows.Count(r => !string.IsNullOrWhiteSpace(r.ApprovedWorkOrder?.Remarks));
        foreach (var row in rows)
        {
            var highlight = HighlightFor(row);
            if (highlight == Landing) PerLanding++;
            if (highlight == Cancellation) Canceled++;
            if (highlight == Conflict) Conflicts++;
        }
        Highlights = SelectedHighlights().ToArray();
    }

    // Canceled and conflicting flights take precedence over the Per Landing highlight.
    public static Highlight? HighlightFor(FlightExportRowDto row) => row.Status switch
    {
        "Canceled" => Cancellation,
        "Conflict" => Conflict,
        _ => row.IsPerLanding ? Landing : null
    };

    private IEnumerable<(Highlight, int)> SelectedHighlights()
    {
        var statuses = Criteria.Statuses ?? [];
        var all = statuses.Count == 0;
        if (Criteria.FlightType != FlightListType.Scheduled &&
            (all || statuses.Any(s => s is not (FlightReportStatus.Canceled or FlightReportStatus.Conflict))))
            yield return (Landing, PerLanding);
        if (all || statuses.Contains(FlightReportStatus.Canceled))
            yield return (Cancellation, Canceled);
        if (Conflicts > 0 || statuses.Contains(FlightReportStatus.Conflict))
            yield return (Conflict, Conflicts);
    }

    private static Breakdown[] Group(IReadOnlyList<FlightExportRowDto> rows, Func<FlightExportRowDto, Guid> key,
        Func<FlightExportRowDto, string> name) =>
        rows.GroupBy(key).Select(g => new Breakdown(name(g.First()), g.Count()))
            .OrderByDescending(g => g.Count).ToArray();

    public string FilterSummary(TimeZoneInfo zone)
    {
        var parts = new List<string>();
        if (Criteria.FromUtc is { } from)
            parts.Add(FormattableString.Invariant($"From {TimeZoneInfo.ConvertTime(from, zone):dd MMM yyyy HH:mm}"));
        if (Criteria.ToUtc is { } to)
            parts.Add(FormattableString.Invariant($"To {TimeZoneInfo.ConvertTime(to, zone):dd MMM yyyy HH:mm}"));
        if (Criteria.HasOperationalRecords is { } hasRecords)
            parts.Add(hasRecords ? "With operational records" : "Without operational records");
        parts.AddRange(FlightExportDocumentFactory.BuildPdfScopeLines(Rows, Criteria));
        return string.Join("    ·    ", parts);
    }
}
