using System.Globalization;
using PdfSharp.Drawing;
using static Operations.Api.Exports.StationFlightReport;
using static Operations.Application.Contracts.FlightReportStatus;

namespace Operations.Api.Exports;

internal sealed partial class StationReportPage
{
    private const double PreviewLeft = 430;
    private const double ChartRight = 385;

    internal void DrawDashboard(XImage logo, List<List<DetailRow>> details)
    {
        Header(logo);
        DrawMetrics();
        DrawBreakdown();
        Line(407, 198, 407, 490);

        if (report.Rows.Count == 0)
        {
            Text(PreviewLeft, 211, "No matching flights", 14.5, Ink, true);
            Text(PreviewLeft, 235, "No flights matched the selected statuses and time windows.", 9.4, Grey);
        }
        else
        {
            DrawPreview(details);
            if (report.Review.Count > 0)
                DrawReview(details);
        }
        graphics.DrawRoundedRectangle(Brush(0xF4F6F8), Left, 505, Width, 31, 8, 8);
        Text(44, 524, "Report window", 8.65, Ink, true);
        Line(126, 513, 126, 528, 0xB9C6D2);
        Text(138, 524, report.Window, 8.65, Grey);
        Footer(1);
    }

    private void DrawMetrics()
    {
        var gradient = new XLinearGradientBrush(new XPoint(Left, 130), new XPoint(Right, 130),
            Color(0x51192D), Color(0x852F48));
        graphics.DrawRoundedRectangle(gradient, Left, 80, Width, 97, 14, 14);
        StationReportIllustration.Draw(graphics, Right, 80);
        for (var i = 0; i < report.Metrics.Count; i++)
        {
            var x = 54 + i * (588.0 / report.Metrics.Count);
            if (i > 0)
                Line(x - 20, 99, x - 20, 159, 0x985369);
            var metric = report.Metrics[i];
            Text(x, 104, metric.Label, 10.5, White, true);
            Text(x, 140, metric.Value.ToString(CultureInfo.InvariantCulture), 32, White, true);
            Text(x, 159, metric.Caption, 8.6, 0xF5DDE1);
        }
    }

    private void DrawBreakdown()
    {
        ChartHeading("Flights by status", "STATUS", 211);
        var y = 262.5;
        var max = report.Counts.Values.DefaultIfEmpty().Max();
        foreach (var (status, count) in report.Counts.OrderByDescending(pair => pair.Value).ThenBy(pair => pair.Key))
        {
            var style = Status(status);
            Text(Left, y, status == ReturnedToRamp ? "Return to ramp (RTR)" : style.Label, 9.45);
            if (count > 0)
                graphics.DrawRoundedRectangle(Brush(style.Accent), 149, y - 7.5, Math.Max(2, 133.0 * count / max), 7, 2, 2);
            CountAndShare(count, y);
            y += 26.8;
        }

        // Use the remaining space for customer totals when the station selects only a few statuses.
        if (report.Counts.Count > 4 || report.Rows.Count == 0)
            return;
        var customers = report.Rows.GroupBy(f => f.CustomerId).OrderByDescending(g => g.Count()).ToArray();
        var capacity = 7 - report.Counts.Count;
        var shown = customers.Length > capacity ? capacity - 1 : customers.Length;
        ChartHeading("Flights by customer", "CUSTOMER", y + 10);
        y += 61.5;
        foreach (var group in customers.Take(shown))
        {
            Text(Left, y, group.First().Customer, 9.35, maxWidth: 235);
            CountAndShare(group.Count(), y);
            y += 23;
        }
        if (shown < customers.Length)
        {
            Text(Left, y, "Other customers", 9.35, Grey);
            CountAndShare(customers.Skip(shown).Sum(g => g.Count()), y);
        }
    }

    private void ChartHeading(string title, string label, double y)
    {
        Text(Left, y, title, 14.5, Ink, true);
        Text(Left, y + 24, label, 7.55, Grey, true);
        Text(331, y + 24, "FLIGHTS", 7.55, Grey, true, right: true);
        Text(ChartRight, y + 24, "SHARE", 7.55, Grey, true, right: true);
        Line(Left, y + 33, ChartRight, y + 33);
    }

    private void CountAndShare(int count, double y)
    {
        var share = report.Rows.Count == 0 ? 0 : 100.0 * count / report.Rows.Count;
        Text(331, y, count.ToString(CultureInfo.InvariantCulture), 10.1, Ink, true, right: true);
        Text(ChartRight, y, FormattableString.Invariant($"{share:F1}%"), 9.3, Grey, right: true);
    }

    private void DrawPreview(List<List<DetailRow>> details)
    {
        var arrivals = report.Arrivals.Count > 0;
        var rows = arrivals ? report.Arrivals : report.Rows.Take(report.Review.Count > 0 ? 5 : 10).ToArray();
        var title = report.Arrivals.Count switch
        {
            0 => "Flight overview",
            5 => "Next five arrivals",
            _ => "Upcoming arrivals"
        };
        Text(PreviewLeft, 211, title, 14.5, Ink, true);
        var sameDate = arrivals && rows.All(f => f.Time?.Date == rows[0].Time?.Date);
        var flightX = !arrivals ? 530 : sameDate ? 485 : 515;
        var customerX = flightX + 90;
        if (sameDate)
            Text(Right, 211, rows[0].Time!.Value.ToString("dd MMM yyyy", CultureInfo.InvariantCulture), 8.4, Grey, right: true);
        Text(PreviewLeft, 235, arrivals ? "STA" : "STATUS", 7.55, Grey, true);
        Text(flightX, 235, "FLIGHT NO.", 7.55, Grey, true);
        Text(customerX, 235, "CUSTOMER", 7.55, Grey, true);
        Text(Right, 235, "AIRCRAFT", 7.55, Grey, true, right: true);
        Line(PreviewLeft, 244, Right, 244);
        var y = 262.5;
        foreach (var flight in rows)
        {
            if (arrivals)
                Text(PreviewLeft, y, flight.Time!.Value.ToString(sameDate ? "HH:mm" : "dd MMM HH:mm", CultureInfo.InvariantCulture), 9.45, Ink, true);
            else
            {
                var style = Status(flight.Status);
                Text(PreviewLeft, y, style.Label, 9, style.Text, true);
            }
            FlightLink(flight, details, flightX, y, 80, 9.45, true);
            Text(customerX, y, flight.Customer, 9.45, maxWidth: Right - customerX - 81);
            Text(Right, y, flight.Aircraft.Length == 0 ? "—" : flight.Aircraft, 9.2, Grey, right: true, maxWidth: 76);
            Line(PreviewLeft, y + 9, Right, y + 9);
            y += 23.6;
        }
    }

    private void DrawReview(List<List<DetailRow>> details)
    {
        Text(PreviewLeft, 396, "Flights to review", 14.5, Ink, true);
        var y = 423.0;
        foreach (var status in new[] { ArrivalNotRecorded, ReturnedToRamp, Conflict })
        {
            var flights = report.Review.Where(f => f.Status == status).ToArray();
            if (flights.Length == 0)
                continue;
            var style = Status(status);
            graphics.DrawEllipse(Brush(style.Accent), PreviewLeft, y - 6, 5.5, 5.5);
            Text(443, y, status == ReturnedToRamp ? "Open RTR" : style.Label, 9.45);
            for (var i = 0; i < Math.Min(flights.Length, 4); i++)
            {
                var more = i == 3 && flights.Length > 4 ? $"+{flights.Length - 3} more" : null;
                FlightLink(flights[i], details, 536 + i * 69.5, y, 65, 9.1, false, more);
            }
            y += 26.8;
        }
    }

    private void FlightLink(Flight flight, List<List<DetailRow>> details, double x, double y,
        double width, double size, bool bold, string? label = null)
    {
        var destination = details.FindIndex(rows => rows[^1].Flight.Sequence >= flight.Sequence) + 2;
        Text(x, y, label ?? (string.IsNullOrWhiteSpace(flight.Number) ? $"#{flight.Sequence}" : flight.Number),
            size, Brand, bold, maxWidth: width);
        Link(x, y - 11, width, 16, destination);
    }
}
