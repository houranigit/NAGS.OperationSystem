using System.Globalization;
using Operations.Application.Contracts;
using PdfSharp.Drawing;
using static Operations.Api.Exports.FlightExportDocumentFactory;

namespace Operations.Api.Exports;

internal sealed partial class FlightGridPage
{
    private const double FirstRow = 100;
    private const double TableBottom = 529;
    private const double MinimumHeight = 15.15;
    private const double LinePitch = 9.55;
    private const double NotePitch = 11.8;

    private sealed record Column(string Label, double Width, double Size, bool Bold = false);
    internal sealed record DetailRow(int Sequence, string[][] Cells, string[] Notes, double BodyHeight)
    {
        public double Height => BodyHeight + (Notes.Length == 0 ? 0 : 12 + Notes.Length * NotePitch);
    }

    // Match the register's column selection and use the space freed by a single station or customer.
    private readonly IReadOnlyList<PdfColumnSpec<FlightExportRowDto>> _fields = BuildPdfColumns(report.Criteria);

    private Column[] Columns()
    {
        var lastNumber = report.Rows.Count.ToString(CultureInfo.InvariantCulture);
        var numberWidth = Math.Max(34, Math.Ceiling(Measure(lastNumber, 7.6, true)) + 10);
        var extra = (report.Criteria.CustomerIds.Count == 1 ? 164 : 0) +
                    (report.Criteria.StationIds.Count == 1 ? 77 : 0);
        return _fields.Select(field => field.Header switch
        {
            "#" => new Column("#", numberWidth, 7.6),
            "WO#" => new("WO no.", 59, 7.6, true),
            "Flight#" => new("Flight no.", 69, 8.15, true),
            "Customer" => new("Customer", 164, 7.65),
            "Station" => new("Station", 77, 7.8),
            "Aircraft" => new("Aircraft", 57, 7.8),
            "Services" => new("Services", 145 + extra / 2.0, 7.45),
            "Remarks" => new("Remarks", 173 + extra / 2.0 - (numberWidth - 34), 7.45),
            _ => throw new InvalidOperationException($"Unknown export field {field.Header}")
        }).ToArray();
    }

    internal List<List<DetailRow>> Paginate(int filterCount)
    {
        var columns = Columns();
        var pages = new List<List<DetailRow>>();
        var capacity = TableBottom - FirstRow - FilterPitch * filterCount;
        var remaining = 0.0;
        for (var i = 0; i < report.Rows.Count; i++)
        {
            foreach (var row in Layout(report.Rows[i], i + 1, columns, capacity))
            {
                if (row.Height > remaining)
                {
                    pages.Add([]);
                    remaining = capacity;
                }
                pages[^1].Add(row);
                remaining -= row.Height;
            }
        }
        return pages;
    }

    private IEnumerable<DetailRow> Layout(FlightExportRowDto row, int sequence, Column[] columns, double capacity)
    {
        var cells = new string[columns.Length][];
        for (var i = 0; i < columns.Length; i++)
        {
            var value = _fields[i].Value(row, sequence);
            var column = columns[i];
            cells[i] = string.IsNullOrWhiteSpace(value)
                ? [] : Wrap(value, column.Width - 10, column.Size, column.Bold).ToArray();
        }

        // Give extended remarks the full row width. Keep ordinary remarks inside the table.
        string[] notes = [];
        if (cells[^1].Length > 3)
        {
            notes = Wrap(_fields[^1].Value(row, sequence), 649, 8.3).ToArray();
            cells[^1] = [];
        }

        var lineCount = cells.Max(cell => cell.Length);
        var maxLines = 1 + (int)((capacity - MinimumHeight) / LinePitch);
        var noteIndex = 0;
        for (var line = 0; line < lineCount || noteIndex < notes.Length; line += maxLines)
        {
            // A single flight can span pages. Repeat its identifiers while advancing through the text.
            var segment = lineCount <= maxLines && line == 0 ? cells : cells.Select((cell, i) =>
                i < 3 ? cell : cell.Skip(line).Take(maxLines).ToArray()).ToArray();
            var height = MinimumHeight + (segment.Max(cell => cell.Length) - 1) * LinePitch;
            var room = Math.Max(0, (int)((capacity - height - 12) / NotePitch));
            var end = Math.Min(notes.Length, noteIndex + room);
            yield return new(sequence, segment, notes[noteIndex..end], height);
            noteIndex = end;
        }
    }

    internal void DrawDetails(XImage logo, string[] filters, List<DetailRow> rows)
    {
        DrawBrand(logo);
        Text(81, 58, "Flight details", 22, Ink, true);
        Line(234, 42, 234, 57);
        var range = rows[0].Sequence == rows[^1].Sequence ? Number(rows[0].Sequence)
            : $"{Number(rows[0].Sequence)}–{Number(rows[^1].Sequence)}";
        Text(246, 55, $"{range} of {Number(report.Rows.Count)}", 10.4, Grey);
        Text(Right, 55, "Daily Operation Report", 14, Ink, true, right: true);
        DrawFilters(filters, 79);

        var columns = Columns();
        var y = FirstRow + FilterPitch * filters.Length;
        var header = Brush(0x572030);
        Graphics.DrawRoundedRectangle(header, Left, y - 23, Width, 23, 8, 8);
        Graphics.DrawRectangle(header, Left, y - 7, Width, 7);
        var x = Left;
        foreach (var column in columns)
        {
            var number = column.Label == "#";
            Text(x + (number ? column.Width - 7 : 5), y - 8.3, column.Label, 8.4, White, true, right: number);
            x += column.Width;
        }

        var padding = Math.Clamp((TableBottom - y - rows.Sum(r => r.Height)) / rows.Count, 0, 2.35);
        foreach (var row in rows)
        {
            DrawRow(columns, row, y, padding);
            y += row.Height + padding;
            Line(Left, y, Right, y, 0xD5DEE7, 0.48);
        }

        x = Left;
        foreach (var (highlight, _) in report.Highlights)
        {
            Swatch(x, 536, highlight, 10);
            Text(x + 16, 544, highlight.Label, 7.9, Grey);
            x += 81;
        }
    }

    private void DrawRow(Column[] columns, DetailRow row, double y, double padding)
    {
        var height = row.Height + padding;
        var style = FlightGridReport.HighlightFor(report.Rows[row.Sequence - 1]);
        if (style != null)
        {
            Graphics.DrawRectangle(Brush(style.Fill), Left, y, Width, height);
            Graphics.DrawRectangle(Brush(style.Accent), Left, y, 2.6, height);
        }
        else if (row.Sequence % 2 == 0)
            Graphics.DrawRectangle(Brush(0xF5F7FA), Left, y, Width, height);

        var x = Left;
        var center = y + (row.BodyHeight + padding) / 2;
        for (var i = 0; i < columns.Length; i++)
        {
            var cell = row.Cells[i];
            var column = columns[i];
            var color = i switch
            {
                0 => style?.Text ?? Grey,
                1 => cell.FirstOrDefault() == "-" ? 0x778898 : Brand,
                _ => i == columns.Length - 1 ? Grey : Ink
            };
            var landing = i == columns.Length - 2 && cell is ["Per Landing"];
            var baseline = center + column.Size * 0.345 - (cell.Length - 1) * LinePitch / 2;
            foreach (var value in cell)
            {
                Text(x + (i == 0 ? column.Width - 7 : 5), baseline, value, column.Size,
                    landing ? 0x775100 : color, column.Bold || landing || i == 0 && style != null, right: i == 0);
                baseline += LinePitch;
            }
            x += column.Width;
        }

        if (row.Notes.Length == 0)
            return;
        var cut = y + row.BodyHeight + padding;
        Line(71, cut, 800, cut, 0xD5DEE7, 0.45);
        Graphics.DrawRectangle(Brush(Brand), 68, cut + 6, 1.6, row.Notes.Length * NotePitch);
        Text(79, cut + 14.5, "Remarks", 8.1, Brand, true);
        for (var i = 0; i < row.Notes.Length; i++)
            Text(143, cut + 14.5 + i * NotePitch, row.Notes[i], 8.3, Grey);
    }
}
