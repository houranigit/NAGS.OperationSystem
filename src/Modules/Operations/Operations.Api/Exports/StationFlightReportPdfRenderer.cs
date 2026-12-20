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

internal sealed partial class StationReportPage(StationFlightReport report, PdfPage page, XGraphics graphics)
{
    // Coordinates are in points on landscape A4, measured from the top left.
    private const double Left = 32;
    private const double Right = 810;
    private const double Width = Right - Left;
    private const int Ink = 0x192839;
    private const int Grey = 0x536374;
    private const int Brand = 0x792943;
    private const int White = 0xFFFFFF;
    private const int Border = 0xD9E1E8;
    private readonly Dictionary<(double, bool), XFont> _fonts = [];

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

    private static XColor Color(int rgb) => XColor.FromArgb(0xFF000000 | (uint)rgb);
    private static XSolidBrush Brush(int rgb) => new(Color(rgb));

    private XFont Font(double size, bool bold = false)
    {
        if (!_fonts.TryGetValue((size, bold), out var font))
        {
            font = new XFont(PdfDocumentAssets.FontFamily, size, bold ? XFontStyleEx.Bold : XFontStyleEx.Regular);
            _fonts.Add((size, bold), font);
        }
        return font;
    }

    private double Measure(string text, double size, bool bold = false) =>
        graphics.MeasureString(text, Font(size, bold)).Width;

    private void Text(double x, double baseline, string text, double size, int color = Ink, bool bold = false,
        bool right = false, double maxWidth = double.MaxValue)
    {
        if (string.IsNullOrWhiteSpace(text))
            return;
        if (maxWidth < double.MaxValue && Measure(text, size, bold) > maxWidth)
        {
            // Only compact dashboard labels are shortened. The detail table wraps the full value.
            var length = FittingLength(text, maxWidth - Measure("…", size, bold), size, bold);
            text = text[..length].TrimEnd() + "…";
        }
        graphics.DrawString(text, Font(size, bold), Brush(color), new XPoint(x, baseline),
            right ? XStringFormats.BaseLineRight : XStringFormats.BaseLineLeft);
    }

    private int FittingLength(string text, double width, double size, bool bold)
    {
        int low = 0, high = text.Length;
        while (low < high)
        {
            var mid = (low + high + 1) / 2;
            if (Measure(text[..mid], size, bold) <= width)
                low = mid;
            else
                high = mid - 1;
        }
        return low > 0 && char.IsHighSurrogate(text[low - 1]) ? low - 1 : low;
    }

    private void Line(double x1, double y1, double x2, double y2, int color = Border, double width = 0.65) =>
        graphics.DrawLine(new XPen(Color(color), width), x1, y1, x2, y2);

    private void Link(double x, double top, double width, double height, int destination) =>
        page.AddDocumentLink(new PdfRectangle(new XRect(x, page.Height.Point - top - height, width, height)), destination);

    private void Header(XImage logo, string? range = null)
    {
        graphics.DrawImage(logo, Left, 21.7, 38, 41.3);
        Text(Left + 50, 33, "National Aviation Ground Support", 9.3, Brand, true);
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
