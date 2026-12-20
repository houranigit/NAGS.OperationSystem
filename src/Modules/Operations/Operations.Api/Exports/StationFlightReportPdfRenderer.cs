using MasterData.Contracts.Readers;
using Operations.Application.Contracts;
using Operations.Application.Features.Flights;
using PdfSharp;
using PdfSharp.Drawing;
using PdfSharp.Pdf;
using static Operations.Application.Contracts.FlightReportStatus;

namespace Operations.Api.Exports;

internal sealed class StationFlightReportPdfRenderer : IStationFlightReportPdfRenderer
{
    public byte[] Render(StationFlightReportSchedule station, DateTimeOffset reportAtUtc, IReadOnlyList<StationFlightReportRow> rows)
    {
        PdfDocumentAssets.EnsureFontResolver();
        var report = new StationFlightReport(station, reportAtUtc, rows);
        using var logoStream = PdfDocumentAssets.OpenEmbeddedResource("Operations.Api.Assets.NagsLogo.png");
        using var logo = XImage.FromStream(logoStream);
        using var document = new PdfDocument();
        document.Info.Title = $"Flight Report - {station.IataCode} - {station.Name}";
        document.Info.Subject = "Filtered flight operations data";
        document.Info.Author = "Operations System";

        var first = AddPage(document, "Station dashboard");
        List<List<StationReportPage.DetailRow>> details;
        using (var graphics = XGraphics.FromPdfPage(first))
        {
            var dashboard = new StationReportPage(report, first, graphics);
            details = dashboard.Paginate();
            foreach (var rowsOnPage in details)
                AddPage(document, $"Flights {StationReportPage.Range(rowsOnPage)}");
            dashboard.DrawDashboard(logo, details);
        }
        for (var i = 0; i < details.Count; i++)
        {
            var page = document.Pages[i + 1];
            using var canvas = XGraphics.FromPdfPage(page);
            new StationReportPage(report, page, canvas).DrawDetails(logo, details[i], i + 2);
        }

        using var output = new MemoryStream();
        document.Save(output, closeStream: false);
        return output.ToArray();
    }

    private static PdfPage AddPage(PdfDocument document, string title)
    {
        var page = document.AddPage();
        page.Size = PageSize.A4;
        page.Orientation = PageOrientation.Landscape;
        document.Outlines.Add(title, page);
        return page;
    }
}

internal sealed partial class StationReportPage(StationFlightReport report, PdfPage page, XGraphics graphics) : FlightReportPage(graphics)
{
    private sealed record Style(string Label, int Text, int Background, int Accent);

    private static Style Status(FlightReportStatus status) => status switch
    {
        Scheduled => new("Scheduled", 0x526478, 0xEBEFF3, 0x647789),
        DueSoon => new("Due soon", 0x795300, 0xFFF2C5, 0xD39919),
        ArrivalNotRecorded => new("Awaiting ATA", 0x934409, 0xFFE8D4, 0xDD782C),
        OnGround => new("On ground", 0x1C568F, 0xE1EFFD, 0x337BC4),
        ReturnedToRamp => new("Return to ramp", 0x65419C, 0xEFE6FD, 0x8755C6),
        Departed => new("Departed", 0x264967, 0xE4EDF4, 0x284F72),
        AutoClosed => new("Auto closed", 0x3D5367, 0xD6E1EB, 0x859DB2),
        Canceled => new("Canceled", 0xA0312D, 0xFDE4E0, 0xD15B51),
        Conflict => new("Conflict", 0x8D173A, 0xF6D2DF, 0xA61D4F),
        _ => throw new ArgumentOutOfRangeException(nameof(status))
    };

    private void Link(double x, double top, double width, double height, int destination) =>
        page.AddDocumentLink(new PdfRectangle(new XRect(x, page.Height.Point - top - height, width, height)), destination);

    private void Header(XImage logo, string? range = null)
    {
        DrawBrand(logo);
        Text(Left + 49, 58, range is null ? "Station flight report" : "Flight details", 22, Ink, true);
        if (range is not null)
        {
            Line(234, 42, 234, 57);
            Text(246, 55, $"{range} of {report.Rows.Count}", 10.4, Grey);
        }

        var name = report.Station.Name;
        var nameWidth = Math.Min(Measure(name, 15, true), 345);
        Text(Right, 36, name, 15, Ink, true, right: true, maxWidth: nameWidth);
        Line(Right - nameWidth - 11, 24, Right - nameWidth - 11, 37, Border, 1);
        Text(Right - nameWidth - 21, 36, report.Station.IataCode, 15, Brand, true, right: true);
        Text(Right, 55, FormattableString.Invariant($"{report.LocalTime:dd MMM yyyy}   ·   {report.LocalTime:HH:mm} station time   ·   {report.Station.IntervalHours}-hour interval"),
            9.4, Grey, right: true);
    }

    private void Footer(int number)
    {
        Line(Left, 553, Right, 553);
        Text(Left, 574, "NAGS", 9.3, Brand, true);
        Line(69, 565, 69, 576);
        Text(79, 574, FormattableString.Invariant($"{report.Station.IataCode}   /   {report.LocalTime:dd MMM yyyy}   ·   {report.LocalTime:HH:mm}  (UTC{report.LocalTime:zzz})"), 8.1, Grey);
        var total = page.Owner.PageCount;
        if (total > 1)
        {
            var first = number == 1;
            Text(Right - (first ? 101 : 84), 574, first ? "Flight details" : "Dashboard", 8.75, Brand, true, right: true);
            var tip = Right - (first ? 84 : 151);
            var direction = first ? 1 : -1;
            Line(tip - direction * 10, 571, tip, 571, Brand, 1);
            Line(tip - direction * 3.5, 567.5, tip, 571, Brand, 1);
            Line(tip - direction * 3.5, 574.5, tip, 571, Brand, 1);
            Link(Right - 170, 558, 100, 25, first ? 2 : 1);
            Line(Right - 69, 565, Right - 69, 576);
        }
        Text(Right, 574, $"Page {number} of {total}", 8.75, Ink, right: true);
    }
}
