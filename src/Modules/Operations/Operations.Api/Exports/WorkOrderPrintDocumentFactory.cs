using System.Globalization;
using System.Text;
using MigraDoc.DocumentObjectModel;
using MigraDoc.DocumentObjectModel.Tables;
using MigraDoc.Rendering;
using Operations.Application.Contracts;
using Operations.Application.Features.Flights;
using PdfSharp.Drawing;

namespace Operations.Api.Exports;

internal sealed class FlightWorkOrderPdfRenderer : IFlightWorkOrderPdfRenderer
{
    public WorkOrderPrintFile Render(WorkOrderPrintDto source) => WorkOrderPrintDocumentFactory.Create(source);
}

internal static class WorkOrderPrintDocumentFactory
{
    private const string LogoResource = "Operations.Api.Assets.NagsLogo.png";
    private const string CompanyName = "National Aviation Ground Support";
    private const double ContentWidth = 18.2;
    private static readonly Color Brand = Color.Parse("#722F37");
    private static readonly Color Ink = Color.Parse("#182239");
    private static readonly Color Muted = Color.Parse("#515E70");
    private static readonly Color Line = Color.Parse("#D4DAE1");
    private static readonly Color TimeDivider = Color.Parse("#AA7077");

    public static WorkOrderPrintFile Create(WorkOrderPrintDto source)
    {
        PdfDocumentAssets.EnsureFontResolver();
        var renderer = new PdfDocumentRenderer { Document = BuildDocument(source) };
        renderer.RenderDocument();

        using var output = new MemoryStream();
        renderer.Save(output, closeStream: false);
        var reference = string.Concat(Reference(source).Select(c => char.IsLetterOrDigit(c) || c is '-' or '_' ? c : '-'));
        return new WorkOrderPrintFile(output.ToArray(), $"work-order-{reference}.pdf");
    }

    private static string Reference(WorkOrderPrintDto source) =>
        source.ApprovalNumber ?? Join("-", source.StationIata, source.FlightNumber);

    internal static Document BuildDocument(WorkOrderPrintDto source)
    {
        var document = new Document();
        document.Info.Title = $"Work Order {Reference(source)}";
        document.Info.Author = CompanyName;
        var normal = document.Styles[StyleNames.Normal]!;
        normal.Font.Name = PdfDocumentAssets.FontFamily;
        normal.Font.Size = Unit.FromPoint(9.5);
        normal.Font.Color = Ink;
        normal.ParagraphFormat.SpaceAfter = Unit.Zero;

        var section = document.AddSection();
        section.PageSetup.PageFormat = PageFormat.A4;
        section.PageSetup.TopMargin = Unit.FromCentimeter(1.25);
        section.PageSetup.BottomMargin = Unit.FromCentimeter(1.65);
        section.PageSetup.LeftMargin = Unit.FromCentimeter(1.4);
        section.PageSetup.RightMargin = Unit.FromCentimeter(1.4);
        section.PageSetup.FooterDistance = Unit.FromCentimeter(0.65);

        using var logoStream = PdfDocumentAssets.OpenEmbeddedResource(LogoResource);
        using var logo = new MemoryStream();
        logoStream.CopyTo(logo);
        var logoImage = "base64:" + Convert.ToBase64String(logo.ToArray());
        AddDetails(section, source, source.WorkOrder, logoImage);
        foreach (var ramp in source.ReturnToRamps)
            AddDetails(document.AddSection(), source, ramp, logoImage);
        return document;
    }

    private static void AddDetails(Section section, WorkOrderPrintDto source, WorkOrderPrintDetailsDto work, string logo)
    {
        var returnLabel = work.ReturnToRampSequence is { } sequence ? $"Return to ramp {sequence}" : null;
        AddFooter(section.Footers.Primary, source, returnLabel);
        if (returnLabel is not null)
        {
            // The first page already identifies this visit beside the work order number.
            section.PageSetup.DifferentFirstPageHeaderFooter = true;
            section.PageSetup.HeaderDistance = Unit.FromCentimeter(0.5);
            section.Footers.FirstPage = section.Footers.Primary.Clone();
            var continuation = section.Headers.Primary.AddParagraph($"{returnLabel} (continued)");
            continuation.Format.Alignment = ParagraphAlignment.Right;
            continuation.Format.Font.Bold = true;
            continuation.Format.Font.Color = Brand;
        }

        AddHeader(section, source.ApprovalNumber, returnLabel, logo);
        AddFacts(section, ("Station", Join(" - ", source.StationIata, source.StationName)), ("Customer", source.CustomerName));
        var aircraft = Join(" ", source.AircraftManufacturer, source.AircraftModel);
        AddFacts(section, ("Flight No", source.FlightNumber), ("Operation type", source.OperationTypeName),
            ("Aircraft", Join(" / ", aircraft, source.AircraftTailNumber)));
        if (returnLabel is null)
            AddTimes(section, source.StationTimeZone, 2.65,
                ("STA", source.ScheduledArrivalUtc), ("STD", source.ScheduledDepartureUtc),
                ("ATA", work.ActualArrivalUtc), ("ATD", work.ActualDepartureUtc));
        else
            AddTimes(section, source.StationTimeZone, 4.55,
                ("Returned to ramp", work.ActualArrivalUtc), ("Departed from ramp", work.ActualDepartureUtc));

        if (!string.IsNullOrWhiteSpace(work.ArrivalRemarks) || !string.IsNullOrWhiteSpace(work.DepartureRemarks))
        {
            var remarks = CreateTable(section.AddTable(), ContentWidth / 4, 3 * ContentWidth / 4);
            AddRemarks(remarks, "Arrival remarks", work.ArrivalRemarks);
            AddRemarks(remarks, "Departure remarks", work.DepartureRemarks);
        }

        AddServices(section, work.ServiceLines);
        AddTasks(section, work.Tasks);
        AddResources(section, work);
        AddSignature(section, work.CustomerSignatureContent);
    }

    private static void AddHeader(Section section, string? number, string? returnLabel, string logo)
    {
        var table = CreateTable(section.AddTable(), 1.55, 9.65, 7);
        table.Borders.Bottom.Color = Brand;
        table.Borders.Bottom.Width = Unit.FromPoint(1.5);
        var row = AddRow(table, 0);
        row.BottomPadding = Unit.FromPoint(10);
        row.VerticalAlignment = VerticalAlignment.Center;
        row.Cells[0].AddParagraph().AddImage(logo).Height = Unit.FromCentimeter(1.35);
        var brand = row.Cells[1].AddParagraph("NAGS");
        brand.Format.Font.Size = Unit.FromPoint(17);
        brand.Format.Font.Bold = true;
        brand.Format.Font.Color = Brand;
        var company = row.Cells[1].AddParagraph(CompanyName);
        company.Format.Font.Size = Unit.FromPoint(8.5);
        company.Format.Font.Color = Muted;

        var reference = row.Cells[2];
        reference.Format.Alignment = ParagraphAlignment.Right;
        reference.Format.Font.Bold = true;
        reference.AddParagraph("Work Order").Format.Font.Size = Unit.FromPoint(21);
        var subtitle = Join("   /   ", number, returnLabel);
        if (subtitle.Length > 0)
        {
            var id = reference.AddParagraph(subtitle);
            id.Format.Font.Size = Unit.FromPoint(10.5);
            id.Format.Font.Color = Brand;
        }
    }

    private static void AddFooter(HeaderFooter footer, WorkOrderPrintDto source, string? returnLabel)
    {
        var table = CreateTable(footer.AddTable(), 14.7, 3.5);
        table.Borders.Top.Color = Line;
        table.Borders.Top.Width = Unit.FromPoint(0.75);
        table.Format.Font.Size = Unit.FromPoint(8);
        table.Format.Font.Color = Muted;
        var row = AddRow(table, 5);
        var reference = row.Cells[0].AddParagraph();
        reference.AddFormattedText("NAGS", TextFormat.Bold).Font.Color = Brand;
        reference.AddSpace(3);
        reference.AddText(Join("   /   ", Join(" ", "Work order", source.ApprovalNumber), source.FlightNumber));
        if (returnLabel is not null)
            reference.AddFormattedText($" / {returnLabel}", TextFormat.Bold).Font.Color = Brand;
        var page = row.Cells[1].AddParagraph("Page ");
        page.Format.Alignment = ParagraphAlignment.Right;
        page.AddPageField();
        page.AddText(" of ");
        page.AddNumPagesField();
    }

    private static void AddFacts(Section section, params (string Label, string? Value)[] fields)
    {
        var facts = fields.Where(field => !string.IsNullOrWhiteSpace(field.Value)).ToArray();
        if (facts.Length == 0)
            return;

        // Align the aircraft with the customer above it on the four-column grid.
        double[] widths = facts.Length switch
        {
            1 => [1],
            2 => [0.5, 0.5],
            _ => [0.25, 0.25, 0.5]
        };
        var table = CreateTable(section.AddTable(), widths.Select(width => ContentWidth * width).ToArray());
        var row = AddRow(table, 7);
        for (var i = 0; i < facts.Length; i++)
        {
            var cell = row.Cells[i];
            var fact = facts[i];
            AddLabel(cell, fact.Label);
            var value = cell.AddParagraph(Clean(fact.Value, (int)(44 * widths[i]), wordBreak: '\u00AD'));
            value.Format.SpaceBefore = Unit.FromPoint(2);
            value.Format.Font.Bold = true;
            value.Format.Font.Size = Unit.FromPoint(10.5);
        }
    }

    private static void AddTimes(Section section, TimeZoneInfo zone, double dateWidth,
        params (string Label, DateTimeOffset? Time)[] fields)
    {
        var times = fields.Where(field => field.Time.HasValue).ToArray();
        if (times.Length == 0)
            return;

        var width = ContentWidth / times.Length;
        var table = CreateTable(section.AddTable(), times.SelectMany(_ => new[] { dateWidth, width - dateWidth }).ToArray());
        var row = AddRow(table, 7);
        row.VerticalAlignment = VerticalAlignment.Center;
        row.Shading.Color = Brand;
        row.Format.Font.Color = Colors.White;
        for (var i = 0; i < times.Length; i++)
        {
            var time = TimeZoneInfo.ConvertTime(times[i].Time!.Value, zone);
            var cell = row.Cells[2 * i];
            if (i > 0)
            {
                cell.Borders.Left.Color = TimeDivider;
                cell.Borders.Left.Width = Unit.FromPoint(0.5);
            }
            cell.Format.LeftIndent = Unit.FromPoint(10);
            var label = cell.AddParagraph(times[i].Label);
            label.Format.Font.Bold = true;
            label.Format.Font.Size = Unit.FromPoint(8.5);
            var date = cell.AddParagraph(time.ToString("dd MMM yyyy", CultureInfo.InvariantCulture));
            date.Format.Font.Size = Unit.FromPoint(8.5);
            date.Format.SpaceBefore = Unit.FromPoint(1);
            var clock = row.Cells[2 * i + 1].AddParagraph(time.ToString("HH:mm", CultureInfo.InvariantCulture));
            clock.Format.Font.Size = Unit.FromPoint(15);
            clock.Format.Font.Bold = true;
        }
    }

    private static void AddServices(Section section, IReadOnlyList<WorkOrderServiceLineDto> services)
    {
        if (services.Count == 0)
            return;

        var table = WorkTable(section, "Performed services", services.Any(service => service.PerformedBy.Count > 0));
        foreach (var service in services)
            AddActivity(table, service.ServiceName, null, service.Duration, service.PerformedBy, service.Remarks);
    }

    private static void AddTasks(Section section, IReadOnlyList<WorkOrderTaskDto> tasks)
    {
        if (tasks.Count == 0)
            return;

        var table = WorkTable(section, "Tasks", tasks.Any(task => task.PerformedBy.Count > 0));
        for (var i = 0; i < tasks.Count; i++)
        {
            var task = tasks[i];
            var chapter = Join(" - ", task.AtaChapterCode, task.AtaChapterTitle);
            AddActivity(table, $"Task {i + 1} - {task.TaskType}", chapter.Length > 0 ? $"ATA {chapter}" : null,
                task.Duration, task.PerformedBy, task.Remarks);
        }
    }

    private static Table WorkTable(Section section, string title, bool hasPerformers) =>
        hasPerformers
            ? AddList(section, (7.4, title), (2.7, "Duration"), (5.9, "Performed by"), (2.2, "Time worked"))
            : AddList(section, (15.2, title), (3.0, "Duration"));

    private static void AddActivity(Table table, string name, string? chapter, TimeSpan? duration,
        IReadOnlyList<WorkOrderPrintPerformerDto> performers, string? remarks)
    {
        // Keep each performer's name, role and duration together even when the text wraps.
        const int groupSize = 6;
        var first = AddRow(table, 5);
        first.Cells[0].AddParagraph(Clean(name)).Format.Font.Bold = true;
        if (chapter is not null)
            first.Cells[0].AddParagraph(Clean(chapter)).Format.Font.Color = Muted;
        first.Cells[1].AddParagraph(FormatDuration(duration)).Format.Font.Bold = true;

        for (var start = 0; start < performers.Count; start += groupSize)
        {
            var group = start == 0 ? first : AddRow(table, 0);
            if (start > 0)
                group.Cells[0].AddParagraph($"{Clean(name)} (continued)").Format.Font.Color = Muted;

            var count = Math.Min(groupSize, performers.Count - start);
            group.Cells[0].MergeDown = count - 1;
            group.Cells[1].MergeDown = count - 1;
            for (var i = 0; i < count; i++)
            {
                var row = i == 0 ? group : AddRow(table, 0);
                row.BottomPadding = Unit.FromPoint(i == count - 1 ? 5 : 0);
                var performer = performers[start + i];
                var person = row.Cells[2];
                person.AddParagraph(Clean(performer.EmployeeName)).Format.Font.Size = Unit.FromPoint(9);
                var type = person.AddParagraph(string.IsNullOrWhiteSpace(performer.ManpowerTypeName)
                    ? "Unspecified" : Clean(performer.ManpowerTypeName));
                type.Format.Font.Size = Unit.FromPoint(7.75);
                type.Format.Font.Color = Muted;
                type.Format.LineSpacingRule = LineSpacingRule.Exactly;
                type.Format.LineSpacing = Unit.FromPoint(8.5);
                row.Cells[3].AddParagraph(FormatDuration(performer.Duration)).Format.Font.Color = Muted;
            }
        }
        FinishItem(table, first, remarks);
    }

    private static void AddResources(Section section, WorkOrderPrintDetailsDto work)
    {
        var hasTaskResources = work.Tasks.Any(task => task.Resources.Count > 0);
        if (work.Resources.Count == 0 && !hasTaskResources)
            return;

        var table = hasTaskResources
            ? AddList(section, (7.4, "Resources"), (3.7, "Type"), (4.0, "Usage"), (3.1, "Used for"))
            : AddList(section, (7.4, "Resources"), (5.4, "Type"), (5.4, "Usage"));
        AddRows(work.Resources, "Work order");
        for (var i = 0; i < work.Tasks.Count; i++)
            AddRows(work.Tasks[i].Resources, $"Task {i + 1}");

        void AddRows(IReadOnlyList<WorkOrderPrintResourceDto> resources, string owner)
        {
            foreach (var item in resources)
            {
                var row = AddRow(table, 5);
                row.Cells[0].AddParagraph(Clean(item.Name)).Format.Font.Bold = true;
                row.Cells[1].AddParagraph(item.Type);
                row.Cells[2].AddParagraph(item.Quantity is { } quantity
                    ? $"Qty {quantity.ToString("0.##", CultureInfo.InvariantCulture)}"
                    : FormatDuration(item.Duration));
                if (hasTaskResources)
                    row.Cells[3].AddParagraph(owner);
                FinishItem(table, row, item.Remarks);
            }
        }
    }

    private static void FinishItem(Table table, Row first, string? remarks)
    {
        if (!string.IsNullOrWhiteSpace(remarks))
        {
            if (remarks.Length <= 90 && !remarks.Contains('\n'))
            {
                var note = first.Cells[0].AddParagraph(Clean(remarks));
                note.Format.Font.Color = Muted;
                note.Format.Font.Size = Unit.FromPoint(8.75);
                note.Format.SpaceBefore = Unit.FromPoint(2);
                if (first.Cells[0].MergeDown > 0)
                    note.Format.SpaceAfter = Unit.FromPoint(5);
            }
            else
            {
                var item = table.Rows[table.Rows.Count - 1];
                item.KeepWith = 1;
                item.BottomPadding = Unit.Zero;
                AddRemarks(table, null, remarks);
            }
        }
        var last = table.Rows[table.Rows.Count - 1];
        last.Borders.Bottom.Width = Unit.FromPoint(0.5);
        last.Borders.Bottom.Color = Line;
    }

    private static void AddRemarks(Table table, string? label, string? value)
    {
        if (string.IsNullOrWhiteSpace(value))
            return;

        var remaining = Clean(value, label is null ? 45 : 36);
        var first = true;
        while (remaining.Length > 0)
        {
            // Bound both text and explicit line breaks so even a lengthy remark can flow to the next page.
            var length = Math.Min(600, remaining.Length);
            var breaks = 0;
            for (var i = 0; i < length; i++)
            {
                if (remaining[i] == '\n' && ++breaks == 12)
                    length = i;
            }
            if (length < remaining.Length && remaining[length] != '\n')
            {
                var space = remaining.LastIndexOfAny([' ', '\n'], length - 1, length);
                if (space > length / 2)
                    length = space;
            }

            var row = AddRow(table, 3);
            if (row.Index == 0)
                row.TopPadding = Unit.FromPoint(8);
            if (label is null)
                row.Cells[0].MergeRight = table.Columns.Count - 1;
            else if (first)
                row.Cells[0].AddParagraph(label).Format.Font.Bold = true;
            var text = row.Cells[label is null ? 0 : 1].AddParagraph(remaining[..length]);
            row.Format.Font.Size = Unit.FromPoint(8.75);
            if (label is null)
                text.Format.Font.Color = Muted;
            remaining = remaining[length..].TrimStart();
            first = false;
        }
    }

    private static void AddSignature(Section section, byte[]? content)
    {
        if (content is not { Length: > 0 })
            return;

        double height;
        try
        {
            using var stream = new MemoryStream(content, writable: false);
            using var image = XImage.FromStream(stream);
            height = Math.Min(1.5, 6 * image.PointHeight / image.PointWidth);
        }
        catch (Exception exception) when (exception is InvalidOperationException or NotSupportedException or ArgumentException or IOException)
        {
            return;
        }

        // Keep the signature with the final item when the list runs onto a new page.
        var table = section.Elements.OfType<Table>().Last(item => item.Rows.Count > 0);
        table.Rows[table.Rows.Count - 1].KeepWith = 1;
        var row = AddRow(table, 0);
        row.TopPadding = Unit.FromPoint(12);
        var cell = row.Cells[0];
        cell.MergeRight = table.Columns.Count - 1;
        cell.Format.LeftIndent = Unit.FromCentimeter(ContentWidth - 6);
        cell.Format.Alignment = ParagraphAlignment.Center;
        var drawing = cell.AddParagraph();
        drawing.AddImage("base64:" + Convert.ToBase64String(content)).Height = Unit.FromCentimeter(height);
        var label = cell.AddParagraph("CUSTOMER SIGNATURE");
        label.Format.Borders.Top.Width = Unit.FromPoint(0.6);
        label.Format.Borders.Top.Color = Muted;
        label.Format.Borders.DistanceFromTop = Unit.FromPoint(4);
        label.Format.SpaceBefore = Unit.FromPoint(6);
        label.Format.Font.Size = Unit.FromPoint(7.5);
        label.Format.Font.Bold = true;
        label.Format.Font.Color = Muted;
    }

    private static Table AddList(Section section, params (double Width, string Label)[] columns)
    {
        AddSpace(section);
        var table = CreateTable(section.AddTable(), columns.Select(column => column.Width).ToArray());
        table.Columns[columns.Length - 1].Format.Alignment = ParagraphAlignment.Right;
        var heading = AddRow(table, 5);
        heading.HeadingFormat = true;
        heading.VerticalAlignment = VerticalAlignment.Bottom;
        heading.Borders.Bottom.Width = Unit.FromPoint(0.95);
        heading.Borders.Bottom.Color = Brand;
        var title = heading.Cells[0].AddParagraph(columns[0].Label);
        title.Format.Font.Bold = true;
        title.Format.Font.Size = Unit.FromPoint(12);
        title.Format.Font.Color = Brand;
        for (var i = 1; i < columns.Length; i++)
            AddLabel(heading.Cells[i], columns[i].Label);
        return table;
    }

    private static void AddLabel(Cell cell, string label)
    {
        var text = cell.AddParagraph(label.ToUpperInvariant());
        text.Format.Font.Color = Muted;
        text.Format.Font.Size = Unit.FromPoint(7.5);
        text.Format.Font.Bold = true;
    }

    private static Table CreateTable(Table table, params double[] widths)
    {
        table.Rows.LeftIndent = Unit.Zero;
        table.LeftPadding = Unit.Zero;
        table.RightPadding = Unit.FromPoint(8);
        foreach (var width in widths)
            table.AddColumn(Unit.FromCentimeter(width));
        table.Columns[widths.Length - 1].RightPadding = Unit.Zero;
        return table;
    }

    private static Row AddRow(Table table, double padding)
    {
        var row = table.AddRow();
        row.TopPadding = Unit.FromPoint(padding);
        row.BottomPadding = Unit.FromPoint(padding);
        return row;
    }

    private static void AddSpace(Section section)
    {
        var spacer = section.AddParagraph();
        spacer.Format.KeepWithNext = true;
        spacer.Format.Font.Size = Unit.FromPoint(1);
        spacer.Format.SpaceAfter = Unit.FromPoint(9);
    }

    private static string FormatDuration(TimeSpan? duration)
    {
        if (duration is null)
            return "Open";

        var minutes = (long)Math.Round(duration.Value.TotalMinutes);
        return minutes >= 60 ? $"{minutes / 60}h {minutes % 60:D2}m" : $"{minutes}m";
    }

    private static string Join(string separator, params string?[] parts) =>
        string.Join(separator, parts.Where(part => !string.IsNullOrWhiteSpace(part)));

    private static string Clean(string? value, int maxWordLength = 18, char wordBreak = '\n')
    {
        if (string.IsNullOrWhiteSpace(value))
            return string.Empty;

        var text = new StringBuilder(value.Length);
        var wordLength = 0;
        foreach (var character in value.Trim())
        {
            if (char.IsControl(character) && character is not ('\n' or '\t'))
                continue;
            if (char.IsWhiteSpace(character))
                wordLength = 0;
            else if (++wordLength > maxWordLength)
            {
                text.Append(wordBreak);
                wordLength = 1;
            }
            text.Append(character == '\t' ? ' ' : character);
        }
        return text.ToString();
    }
}
