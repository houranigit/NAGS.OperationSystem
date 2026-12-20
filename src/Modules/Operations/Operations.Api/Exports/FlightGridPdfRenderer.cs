using System.Globalization;
using Operations.Application.Contracts;
using PdfSharp;
using PdfSharp.Drawing;
using PdfSharp.Pdf;

namespace Operations.Api.Exports;

internal static class FlightGridPdfRenderer
{
    public static byte[] Render(IReadOnlyList<FlightExportRowDto> rows, FlightExportCriteria criteria,
        DateTimeOffset generatedAtUtc, TimeZoneInfo timeZone)
    {
        PdfDocumentAssets.EnsureFontResolver();
        var report = new FlightGridReport(rows, criteria);
        var local = TimeZoneInfo.ConvertTime(generatedAtUtc, timeZone);
        using var logoStream = PdfDocumentAssets.OpenEmbeddedResource("Operations.Api.Assets.NagsLogo.png");
        using var logo = XImage.FromStream(logoStream);
        using var document = new PdfDocument();
        document.Info.Title = "Daily Operation Report";
        document.Info.Author = "Operations System";
        document.Info.Subject = "Filtered flight operations data";

        XGraphics AddPage()
        {
            var page = document.AddPage();
            page.Size = PageSize.A4;
            page.Orientation = PageOrientation.Landscape;
            return XGraphics.FromPdfPage(page);
        }

        List<List<FlightGridPage.DetailRow>> pages;
        string[] filters;
        using (var graphics = AddPage())
        {
            var dashboard = new FlightGridPage(report, graphics);
            filters = dashboard.FilterLines(report.FilterSummary(timeZone));
            pages = dashboard.Paginate(filters.Length);
            dashboard.DrawDashboard(logo, filters);
            dashboard.Footer(local, 1, pages.Count + 1);
        }
        for (var i = 0; i < pages.Count; i++)
        {
            using var graphics = AddPage();
            var page = new FlightGridPage(report, graphics);
            page.DrawDetails(logo, filters, pages[i]);
            page.Footer(local, i + 2, pages.Count + 1);
        }
        using var output = new MemoryStream();
        document.Save(output, closeStream: false);
        return output.ToArray();
    }
}

internal sealed partial class FlightGridPage(FlightGridReport report, XGraphics graphics) : FlightReportPage(graphics)
{
    private const double FilterPitch = 12;
    private static string Number(int count) => count.ToString("N0", CultureInfo.InvariantCulture);
    private string Share(int count) =>
        report.Rows.Count == 0 ? "0.0%" : FormattableString.Invariant($"{100.0 * count / report.Rows.Count:F1}%");

    internal string[] FilterLines(string summary)
    {
        if (summary.Length == 0)
            return [];
        // Bound the caption for unusually long search text. Row selection always uses the full query.
        var lines = Wrap(summary, Width - 10, 8.6).Take(6).ToArray();
        return lines.Length <= 5 ? lines : [.. lines[..4], lines[4] + "…"];
    }

    private void DrawFilters(string[] filters, double y)
    {
        foreach (var line in filters)
        {
            Text(Left, y, line, 8.6, Grey);
            y += FilterPitch;
        }
    }

    internal void Footer(DateTimeOffset local, int page, int total)
    {
        Line(Left, 553, Right, 553, 0xC4CFDA);
        Text(Left, 574, FormattableString.Invariant($"Generated {local:dd MMM yyyy}   ·   {local:HH:mm}"), 8.75, Grey);
        Text(Right, 574, $"Page {page} of {total}", 8.75, right: true);
    }

    private void Swatch(double x, double y, FlightGridReport.Highlight style, double size)
    {
        Graphics.DrawRoundedRectangle(Brush(style.Fill), x, y, size, size, 3, 3);
        Graphics.DrawRectangle(Brush(style.Accent), x, y, 2, size);
    }
}
