using System.Globalization;
using PdfSharp.Drawing;
using static Operations.Api.Exports.StationFlightReport;
using static Operations.Application.Contracts.FlightReportStatus;

namespace Operations.Api.Exports;

internal sealed partial class StationReportPage
{
    private const double TableTop = 119;
    private const double TableBottom = 522;
    private const double LineHeight = 11;
    private const double RowHeight = 33.55;

    internal sealed record DetailRow(Flight Flight, string[] Number, string[] Customer, string[] Aircraft,
        string[] Services, string[] Remarks, double Height);

    internal static string Range(List<DetailRow> rows) =>
        rows[0].Flight.Sequence == rows[^1].Flight.Sequence
            ? rows[0].Flight.Sequence.ToString("D2", CultureInfo.InvariantCulture)
            : $"{rows[0].Flight.Sequence:D2}–{rows[^1].Flight.Sequence:D2}";

    // Measure before drawing so the dashboard links and page counts reflect actual row heights.
    internal List<List<DetailRow>> Paginate()
    {
        var pages = new List<List<DetailRow>>();
        var top = TableTop;
        const int linesPerPage = (int)((TableBottom - TableTop - 10) / LineHeight);
        foreach (var flight in report.Rows)
        {
            var number = Wrap(flight.Number, 62, 9.1, bold: true).ToArray();
            var customer = Wrap(flight.Customer, 76, 8.75).ToArray();
            var aircraft = Wrap(flight.Aircraft, 58, 8.6).ToArray();
            var services = Wrap(flight.Services, 154, 8.3, separateServices: true).ToArray();
            var remarks = Wrap(flight.Remarks, 171, 8.3).ToArray();
            var lines = Math.Max(Math.Max(number.Length, customer.Length),
                Math.Max(aircraft.Length, Math.Max(services.Length, remarks.Length)));

            // Keep flights together unless an individual entry is taller than a page.
            for (var start = 0; start < lines; start += linesPerPage)
            {
                var height = Math.Max(RowHeight, Math.Min(linesPerPage, lines - start) * LineHeight + 10);
                if (pages.Count == 0 || top + height > TableBottom)
                {
                    pages.Add([]);
                    top = TableTop;
                }
                string[] Slice(string[] cell) => cell.Length <= linesPerPage && start == 0
                    ? cell : cell.Skip(start).Take(linesPerPage).ToArray();
                pages[^1].Add(new(flight, number, Slice(customer), Slice(aircraft), Slice(services), Slice(remarks), height));
                top += height;
            }
        }
        return pages;
    }

    private IEnumerable<string> Wrap(string value, double width, double size, bool bold = false, bool separateServices = false)
    {
        if (string.IsNullOrWhiteSpace(value))
        {
            yield return "—";
            yield break;
        }

        foreach (var paragraph in value.ReplaceLineEndings("\n").Split('\n'))
        {
            var line = paragraph.Trim();
            while (Measure(line, size, bold) > width)
            {
                var fit = FittingLength(line, width, size, bold);
                var split = separateServices ? line.LastIndexOf(',', fit - 1) + 1 : 0;
                if (split == 0)
                    split = line.LastIndexOf(' ', fit);
                if (split <= 0)
                    split = fit;
                yield return line[..split].TrimEnd();
                line = line[split..].TrimStart();
            }
            yield return line;
        }
    }

    internal void DrawDetails(XImage logo, List<DetailRow> rows, int pageNumber)
    {
        Header(logo, Range(rows));
        Text(Left, 84, "Sorted by scheduled arrival", 8.9, Grey);
        Text(Right, 84, "If no services are recorded, the table shows planned services or “Per Landing”.", 8.6, Grey, right: true);
        var header = Brush(0x572030);
        graphics.DrawRoundedRectangle(header, Left, 94, Width, 25, 8, 8);
        graphics.DrawRectangle(header, Left, 112, Width, 7);
        Text(44, 110, "#", 8.5, White, true);
        Text(69, 110, "Flight no.", 8.5, White, true);
        Text(141, 110, "Status", 8.5, White, true);
        Text(245, 110, "Station time", 8.5, White, true);
        Text(317, 110, "Customer", 8.5, White, true);
        Text(403, 110, "Aircraft", 8.5, White, true);
        Text(471, 110, "Services", 8.5, White, true);
        Text(637, 110, "Remarks", 8.5, White, true);

        var top = TableTop;
        foreach (var row in rows)
        {
            var flight = row.Flight;
            var center = top + row.Height / 2;
            if (flight.Sequence % 2 == 0)
                graphics.DrawRectangle(Brush(0xF6F8FA), Left, top, Width, row.Height);
            Text(51, center + 3, flight.Sequence.ToString("D2", CultureInfo.InvariantCulture), 8, Grey, right: true);
            Cell(69, center, row.Number, 9.1, bold: true);

            var status = Status(flight.Status);
            graphics.DrawRoundedRectangle(Brush(status.Background), 141, center - 8.4,
                Measure(status.Label, 8.15, true) + 24, 16.8, 8, 8);
            graphics.DrawEllipse(Brush(status.Accent), 146.5, center - 2.3, 4.6, 4.6);
            Text(155, center + 2.85, status.Label, 8.15, status.Text, true);

            if (flight.Time is { } local)
            {
                Text(245, center - 1.65, FormattableString.Invariant($"{flight.TimeLabel} {local:HH:mm}").TrimStart(), 8.75, Ink, true);
                Text(245, center + 9.1, local.ToString("dd MMM yyyy", CultureInfo.InvariantCulture), 7.6, Grey);
            }
            else
                Text(245, center + 3, "—", 8.75, Grey);

            Cell(317, center, row.Customer, 8.75);
            Cell(403, center, row.Aircraft, 8.6);
            Cell(471, center, row.Services, 8.3);
            Cell(637, center, row.Remarks, 8.3, Grey);
            top += row.Height;
            Line(Left, top, Right, top);
        }
        DrawTimeKey();
        Footer(pageNumber);
    }

    private void Cell(double x, double center, string[] lines, double size, int color = Ink, bool bold = false)
    {
        var y = center + 3 - (lines.Length - 1) * LineHeight / 2;
        foreach (var line in lines)
        {
            Text(x, y, line, size, line == "—" ? 0x8B9AAA : color, bold);
            y += LineHeight;
        }
    }

    private void DrawTimeKey()
    {
        var x = Left;
        void Key(string abbreviation, string meaning)
        {
            Text(x, 540, abbreviation, 7.65, Brand, true);
            x += Measure(abbreviation, 7.65, true) + 4;
            Text(x, 540, meaning, 7.65, Grey);
            x += Measure(meaning, 7.65) + 17;
        }

        if (report.Counts.Keys.Any(status => status is Scheduled or DueSoon or ArrivalNotRecorded or OnGround))
            Key("STA", "Scheduled arrival");
        if (report.Counts.ContainsKey(ArrivalNotRecorded))
            Key("ATA", "Actual arrival");
        if (report.Counts.ContainsKey(Departed))
            Key("ATD", "Actual departure");
        if (report.Counts.ContainsKey(ReturnedToRamp))
            Key("RTR", "Return to ramp");
        if (report.Rows.Any(f => f.TimeLabel == "RTRD"))
            Key("RTRD", "Departure after a return to ramp");
        Text(Right, 540, $"All times local to {report.Station.IataCode}", 8, Grey, right: true);
    }
}
