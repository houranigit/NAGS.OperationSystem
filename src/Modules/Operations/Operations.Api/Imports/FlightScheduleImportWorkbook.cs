using System.Buffers;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text.Json;
using System.Xml;
using BuildingBlocks.Domain.Results;
using ClosedXML.Excel;
using DocumentFormat.OpenXml.Packaging;
using Microsoft.AspNetCore.DataProtection;
using Operations.Application.Features.Flights;
using static Operations.Application.Features.Flights.FlightScheduleImportColumns;

namespace Operations.Api.Imports;

internal sealed class FlightScheduleImportWorkbook(IDataProtectionProvider protection)
{
    public const string ContentType = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
    public const int MaxFileBytes = 5 * 1024 * 1024;
    public const int MaxRows = 5_000;
    private const int MaxExpandedBytes = 32 * 1024 * 1024;
    private const int FirstDataRow = 2;
    private const int LastDataRow = FirstDataRow + MaxRows - 1;
    private const string ScheduleSheetName = "Flight Schedule";
    private const string LookupSheetName = "_Lists";
    private const string IssuanceCell = "J1";
    private const string TemplateVersion = "1";
    private const string ErrorPrefix = "Operations.FlightScheduleImport.";

    public static readonly Error InvalidTemplate = Error.Validation(
        "Download the current flight schedule template from Operations System and upload that workbook.",
        ErrorPrefix + "InvalidTemplate");

    public static readonly Error UploadTooLarge = Error.Validation("Use a workbook no larger than 5 MiB.",
        ErrorPrefix + "WorkbookTooLarge");

    public static readonly Error ExpandedWorkbookTooLarge = Error.Validation(
        "The workbook contains too much data. Download a fresh template and upload fewer rows.",
        ErrorPrefix + "WorkbookTooLarge");

    private static readonly Lookup[] Lookups =
    [
        new(1, 1, Station, "ScheduleStations", catalog => catalog.Stations),
        new(2, 3, Customer, "ScheduleCustomers", catalog => catalog.Customers),
        new(8, 5, ScheduledServices, "ScheduleServices", catalog => catalog.Services, IsServiceList: true),
        new(9, 7, OperationType, "ScheduleOperationTypes", catalog => catalog.OperationTypes)
    ];

    private readonly IDataProtector protector = protection.CreateProtector("OperationsSystem.FlightScheduleImport.Template");

    public byte[] Create(FlightScheduleImportCatalog catalog)
    {
        using var workbook = new XLWorkbook();
        var schedule = workbook.AddWorksheet(ScheduleSheetName);
        var lists = workbook.AddWorksheet(LookupSheetName);

        int[] widths = [12, 34, 17, 19, 24, 19, 25, 40, 25];
        for (var index = 0; index < Headers.Count; index++)
        {
            var column = index + 1;
            schedule.Cell(1, column).SetValue(Headers[index]);
            schedule.Column(column).Width = widths[index];
        }

        schedule.SheetView.FreezeRows(1);
        var table = schedule.Range(1, 1, LastDataRow, Headers.Count).CreateTable("FlightSchedule");
        table.Theme = XLTableTheme.TableStyleMedium2;
        table.ShowRowStripes = true;

        var number = DataColumn(schedule, 3);
        number.Style.NumberFormat.Format = "@";
        var flightNumberRule = number.CreateDataValidation();
        flightNumberRule.TextLength.Between(1, 12);
        SetRuleMessage(flightNumberRule, FlightNumber,
            "Enter the flight number as text to preserve leading zeros. The maximum is 12 characters including the customer code.");

        SetDateRule(DataColumn(schedule, 4), ArrivalDate);
        SetDateRule(DataColumn(schedule, 6), DepartureDate);
        SetTimeRule(DataColumn(schedule, 5), ArrivalTime);
        SetTimeRule(DataColumn(schedule, 7), DepartureTime);

        var issuedLookups = new List<IReadOnlyList<FlightScheduleImportOption>>(Lookups.Length);
        foreach (var lookup in Lookups)
        {
            var options = lookup.GetOptions(catalog);
            if (lookup.IsServiceList)
                options = options.Select(option => option with { Label = FlightScheduleImportRows.QuoteService(option.Label) }).ToList();

            issuedLookups.Add(options);
            WriteLookup(workbook, lists, schedule, lookup, options);
        }

        lists.Cell(IssuanceCell).SetValue(protector.Protect(DescribeIssuance(issuedLookups)));
        lists.Visibility = XLWorksheetVisibility.VeryHidden;

        using var stream = new MemoryStream();
        workbook.SaveAs(stream);
        return stream.ToArray();
    }

    public Result<ImportFlightScheduleCommand> Read(Stream stream, CancellationToken cancellationToken)
    {
        try
        {
            if (!ArchiveFits(stream, cancellationToken))
                return ExpandedWorkbookTooLarge;

            using var workbook = new XLWorkbook(stream);
            if (workbook.Worksheets.Count != 2 ||
                !workbook.TryGetWorksheet(ScheduleSheetName, out var schedule) ||
                !workbook.TryGetWorksheet(LookupSheetName, out var lists) ||
                !Headers.Select((header, index) => ReadText(schedule.Cell(1, index + 1)) == header).All(matches => matches))
            {
                return InvalidTemplate;
            }

            var issuance = ReadText(lists.Cell(IssuanceCell));
            if (issuance is null)
                return InvalidTemplate;
            var expectedIssuance = protector.Unprotect(issuance);

            var issuedLookups = new List<IReadOnlyList<FlightScheduleImportOption>>(Lookups.Length);
            foreach (var lookup in Lookups)
            {
                var options = ReadLookup(lists, lookup);
                if (options is null)
                    return InvalidTemplate;
                issuedLookups.Add(options);
            }

            if (!string.Equals(expectedIssuance, DescribeIssuance(issuedLookups), StringComparison.Ordinal))
                return InvalidTemplate;

            if (schedule.LastColumnUsed(XLCellsUsedOptions.Contents)?.ColumnNumber() > Headers.Count)
                return InvalidTemplate;

            if (schedule.LastRowUsed(XLCellsUsedOptions.Contents)?.RowNumber() > LastDataRow)
            {
                return Error.Validation($"The template supports up to {MaxRows:N0} data rows.",
                    ErrorPrefix + "RowLimitExceeded");
            }

            var parsed = FlightScheduleImportRows.Read(schedule, issuedLookups, cancellationToken);
            if (parsed.Rows.Count == 0)
            {
                return Error.Validation("The workbook has no flight rows. Enter at least one flight and upload it again.",
                    ErrorPrefix + "EmptyWorkbook");
            }

            return parsed;
        }
        catch (Exception exception) when (exception is IOException or InvalidDataException or XmlException or
            OpenXmlPackageException or CryptographicException or FormatException or ArgumentException or
            InvalidOperationException or NotSupportedException or KeyNotFoundException or OverflowException)
        {
            // Workbook format and issuer failures are actionable without exposing spreadsheet contents.
            return InvalidTemplate;
        }
    }

    private static bool ArchiveFits(Stream stream, CancellationToken cancellationToken)
    {
        // Check both archive metadata and actual decompressed bytes before ClosedXML loads the package.
        var remainingBytes = MaxExpandedBytes;
        var buffer = ArrayPool<byte>.Shared.Rent(32 * 1024);
        try
        {
            using var archive = new ZipArchive(stream, ZipArchiveMode.Read, leaveOpen: true);
            foreach (var entry in archive.Entries)
            {
                if (entry.Length > remainingBytes)
                    return false;

                using var contents = entry.Open();
                int read;
                while ((read = contents.Read(buffer)) > 0)
                {
                    cancellationToken.ThrowIfCancellationRequested();
                    remainingBytes -= read;
                    if (remainingBytes < 0)
                        return false;
                }
            }
        }
        finally
        {
            ArrayPool<byte>.Shared.Return(buffer);
            stream.Position = 0;
        }

        return true;
    }

    private static void WriteLookup(XLWorkbook workbook, IXLWorksheet lists, IXLWorksheet schedule,
        Lookup lookup, IReadOnlyList<FlightScheduleImportOption> options)
    {
        var column = lookup.LookupColumn;
        lists.Cell(1, column).SetValue(lookup.Header);
        lists.Cell(1, column + 1).SetValue("ID");
        for (var index = 0; index < options.Count; index++)
        {
            var row = FirstDataRow + index;
            var option = options[index];
            // ClosedXML interprets an initial apostrophe as the Excel quote prefix.
            lists.Cell(row, column).SetValue(option.Label.StartsWith('\'') ? $"'{option.Label}" : option.Label);
            lists.Cell(row, column + 1).SetValue(option.Id.ToString("D"));
        }

        var lastOptionRow = Math.Max(FirstDataRow, FirstDataRow + options.Count - 1);
        workbook.DefinedNames.Add(lookup.RangeName, lists.Range(FirstDataRow, column, lastOptionRow, column));
        var values = DataColumn(schedule, lookup.InputColumn);
        values.Style.NumberFormat.Format = "@";
        var validation = values.CreateDataValidation();
        validation.List(lookup.RangeName, inCellDropdown: true);
        SetRuleMessage(validation, lookup.Header, lookup.IsServiceList
            ? "Choose one service, or type multiple service names separated by commas. Keep quotes around names containing commas."
            : "Choose a value from the drop-down list.");

        if (lookup.IsServiceList)
            validation.ShowErrorMessage = false;
    }

    private static List<FlightScheduleImportOption>? ReadLookup(IXLWorksheet lists, Lookup lookup)
    {
        var column = lookup.LookupColumn;
        if (ReadText(lists.Cell(1, column)) != lookup.Header || ReadText(lists.Cell(1, column + 1)) != "ID")
            return null;

        var lastRow = Math.Max(
            lists.Column(column).LastCellUsed(XLCellsUsedOptions.Contents)?.Address.RowNumber ?? 1,
            lists.Column(column + 1).LastCellUsed(XLCellsUsedOptions.Contents)?.Address.RowNumber ?? 1);
        var options = new List<FlightScheduleImportOption>();
        for (var row = FirstDataRow; row <= lastRow; row++)
        {
            var label = ReadText(lists.Cell(row, column));
            var id = ReadText(lists.Cell(row, column + 1));
            if (string.IsNullOrWhiteSpace(label) || !Guid.TryParseExact(id, "D", out var parsedId))
                return null;
            options.Add(new FlightScheduleImportOption(parsedId, label));
        }

        return options;
    }

    private static string DescribeIssuance(IReadOnlyList<IReadOnlyList<FlightScheduleImportOption>> issuedLookups)
    {
        var digest = SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(issuedLookups));
        return $"{TemplateVersion}:{Convert.ToHexString(digest)}";
    }

    private static string? ReadText(IXLCell cell) => !cell.HasFormula && cell.Value.TryGetText(out var text) ? text : null;

    private static IXLRange DataColumn(IXLWorksheet sheet, int column) => sheet.Range(FirstDataRow, column, LastDataRow, column);

    private static void SetDateRule(IXLRange range, string heading)
    {
        range.Style.NumberFormat.Format = "dd mmm yyyy";
        var validation = range.CreateDataValidation();
        validation.AllowedValues = XLAllowedValues.Date;
        validation.Operator = XLOperator.Between;
        validation.MinValue = "1";
        validation.MaxValue = "2958465";
        SetRuleMessage(validation, heading, "Enter the calendar date in the selected station's local time. Use YYYY-MM-DD when entering text.");
    }

    private static void SetTimeRule(IXLRange range, string heading)
    {
        range.Style.NumberFormat.Format = "hh:mm";
        var validation = range.CreateDataValidation();
        validation.AllowedValues = XLAllowedValues.Time;
        validation.Operator = XLOperator.Between;
        validation.MinValue = "0";
        validation.MaxValue = "TIME(23,59,0)";
        SetRuleMessage(validation, heading, "Enter the selected station's local time in 24-hour HH:mm format, for example 17:30.");
    }

    private static void SetRuleMessage(IXLDataValidation rule, string heading, string instruction)
    {
        rule.InputTitle = heading;
        rule.InputMessage = instruction;
        rule.ShowInputMessage = true;
        rule.ErrorTitle = "Check this value";
        rule.ErrorMessage = instruction;
        rule.ShowErrorMessage = true;
    }

    private sealed record Lookup(int InputColumn, int LookupColumn, string Header, string RangeName,
        Func<FlightScheduleImportCatalog, IReadOnlyList<FlightScheduleImportOption>> GetOptions,
        bool IsServiceList = false);
}
