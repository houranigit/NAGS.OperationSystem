using PdfSharp.Drawing;
using static Operations.Api.Exports.FlightGridReport;

namespace Operations.Api.Exports;

internal sealed partial class FlightGridPage
{
    internal void DrawDashboard(XImage logo, string[] filters)
    {
        DrawBrand(logo);
        Text(81, 58, "Daily Operation Report", 22, Ink, true);
        DrawBanner();
        var stations = report.Stations.Count;
        var customers = report.Customers.Count;
        var stationText = stations == 1 ? "1 station" : $"{Number(stations)} stations";
        var customerText = customers == 1 ? "1 customer" : $"{Number(customers)} customers";
        DrawMetric(0, 4, "Flights in report", Number(report.Rows.Count), $"{stationText}, {customerText}");
        Metric(1, "Approved", report.Approved);
        Metric(2, "With services listed", report.WithServices);
        Metric(3, "With remarks", report.WithRemarks);

        DrawFilters(filters, 197);
        var heading = 216 + filters.Length * FilterPitch;
        if (report.Rows.Count == 0)
        {
            Text(Left, heading + 10, "No flights match the selected filters.", 14.5, Ink, true);
            return;
        }

        Line(407, heading - 13, 407, 534);
        DrawStations(heading);
        DrawCustomers(heading, customerText);

        void Metric(int index, string label, int count) =>
            DrawMetric(index, 4, label, Number(count), $"{Share(count)} of flights");
    }

    private static IEnumerable<Breakdown> TopGroups(IReadOnlyList<Breakdown> groups, int limit, string other)
    {
        foreach (var item in groups.Take(limit))
            yield return item;
        if (groups.Count > limit)
            yield return new(other, groups.Skip(limit).Sum(g => g.Count));
    }

    private void DrawStations(double heading)
    {
        ChartHeader(Left, 385, heading, "Flights by station", "STATION");
        var groups = TopGroups(report.Stations, 5, "Other stations").ToArray();
        var highlights = report.Highlights;
        var first = heading + 56;
        var pitch = Math.Min(29, (522 - first - 80) / Math.Max(1, groups.Length + highlights.Count - 2));
        var largest = groups.Max(g => g.Count);
        int[] colors = [0x274F72, 0x3279B3, 0x578CAC, 0x739DB9, 0x819EB1, 0x96ABBD];
        for (var i = 0; i < groups.Length; i++)
        {
            var item = groups[i];
            var y = first + i * pitch;
            Text(Left, y, item.Name, 9.45, maxWidth: 108);
            var width = Math.Max(2, 134.0 * item.Count / largest);
            Graphics.DrawRoundedRectangle(Brush(colors[i]), 145, y - 7.4, width, 7, 3, 3);
            Totals(385, y, item.Count);
        }

        if (highlights.Count == 0)
            return;
        var top = first + (groups.Length - 1) * pitch + 45;
        Line(Left, top - 26, 385, top - 26);
        Text(Left, top, "Row highlights", 14.5, Ink, true);
        for (var i = 0; i < highlights.Count; i++)
        {
            var (item, count) = highlights[i];
            var y = top + 35 + i * pitch;
            Swatch(Left, y - 10, item, 13);
            Text(55, y, item.Label, 9.55);
            Totals(385, y, count);
        }
    }

    private void DrawCustomers(double heading, string customerText)
    {
        const double left = 430;
        ChartHeader(left, Right, heading, "Flights by customer", "CUSTOMER");
        Text(Right, heading, customerText, 8.4, Grey, right: true);
        var groups = TopGroups(report.Customers, 8, "Other customers").ToArray();
        var first = heading + 55.5;
        var pitch = Math.Min(31.4, (523 - first) / 8);
        for (var i = 0; i < groups.Length; i++)
        {
            var y = first + i * pitch;
            var other = i == 8;
            if (i > 0)
                Line(left, y - pitch / 2 - 3, Right, y - pitch / 2 - 3, other ? 0xC1D0DD : 0xE2E8ED);
            Text(left, y, groups[i].Name, 9.1, other ? Grey : Ink, other, maxWidth: 274);
            Totals(Right, y, groups[i].Count);
        }
    }

    private void ChartHeader(double left, double right, double y, string title, string name)
    {
        Text(left, y, title, 14.5, Ink, true);
        Text(left, y + 24, name, 7.6, Grey, true);
        Text(right - 54, y + 24, "FLIGHTS", 7.6, Grey, true, right: true);
        Text(right, y + 24, "SHARE", 7.6, Grey, true, right: true);
        Line(left, y + 33, right, y + 33);
    }

    private void Totals(double right, double y, int count)
    {
        Text(right - 54, y, Number(count), 9.8, Ink, true, right: true);
        Text(right, y, Share(count), 9.35, Grey, right: true);
    }
}
