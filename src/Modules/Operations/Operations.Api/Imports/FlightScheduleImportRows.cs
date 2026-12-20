using System.Globalization;
using ClosedXML.Excel;
using Operations.Application.Features.Flights;
using static Operations.Application.Features.Flights.FlightScheduleImportColumns;

namespace Operations.Api.Imports;

internal sealed record FlightScheduleImportReadResult(
    ImportFlightScheduleCommand Command,
    IReadOnlyList<FlightScheduleImportPreviewRow> PreviewRows);

internal sealed record FlightScheduleImportPreviewRow(
    int Row,
    string Station,
    string Customer,
    string CustomerCode,
    string ArrivalFlightNumber,
    string DepartureFlightNumber,
    string OperationType,
    string AircraftType,
    string ArrivalDate,
    string ArrivalTime,
    string DepartureDate,
    string DepartureTime,
    IReadOnlyList<string> Services)
{
    public IReadOnlyList<FlightScheduleImportIssue> Issues { get; init; } = [];
}

internal static class FlightScheduleImportRows
{
    private const string ErrorPrefix = "Operations.FlightScheduleImport.";
    private const int MaxDisplayCellLength = 256;
    private static readonly CultureInfo WorkbookCulture = CultureInfo.InvariantCulture;

    public static FlightScheduleImportReadResult Read(IXLWorksheet schedule,
        IReadOnlyList<string> additionalServiceColumns,
        IReadOnlyList<IReadOnlyList<FlightScheduleImportOption>> issuedLookups, bool includePreview, CancellationToken cancellationToken)
    {
        var stations = ByLabel(issuedLookups[0]);
        var customers = ByLabel(issuedLookups[1]);
        var services = ByLabel(issuedLookups[2]);
        var operationTypes = ByLabel(issuedLookups[3]);
        var aircraftTypes = ByLabel(issuedLookups[4]);
        var rows = new List<FlightScheduleImportRow>();
        var issues = new List<FlightScheduleImportIssue>();
        var previewRows = new List<FlightScheduleImportPreviewRow>();

        foreach (var row in schedule.RowsUsed(XLCellsUsedOptions.Contents))
        {
            cancellationToken.ThrowIfCancellationRequested();
            var rowNumber = row.RowNumber();
            if (rowNumber == 1)
                continue;

            var hasValue = false;
            var values = new XLCellValue[Headers.Count - 1];
            var selectedServices = new List<FlightScheduleImportService>();
            var previewValues = includePreview ? new string?[values.Length] : null;
            var previewServices = includePreview ? new List<string>() : null;
            foreach (var cell in row.CellsUsed(XLCellsUsedOptions.Contents))
            {
                var index = cell.Address.ColumnNumber - 1;
                var column = index < Headers.Count ? Headers[index] : additionalServiceColumns[index - Headers.Count];
                if (cell.HasFormula)
                {
                    hasValue = true;
                    issues.Add(new(rowNumber, column, ErrorPrefix + "FormulaNotAllowed",
                        "Enter a value or paste values only. Formulas are not allowed."));
                    if (includePreview)
                        AddPreviewValue(index, "=" + cell.FormulaA1);
                    continue;
                }

                var value = cell.Value;
                if (value.IsBlank || (value.IsText && string.IsNullOrWhiteSpace(value.GetText())))
                    continue;

                hasValue = true;
                if (includePreview)
                    AddPreviewValue(index, FormatPreviewValue(value, column));

                if (index < values.Length)
                    values[index] = value;
                else if (ResolveOption(value, services, rowNumber, column, issues) is { } serviceId)
                    selectedServices.Add(new FlightScheduleImportService(serviceId, column));
            }

            if (!hasValue)
                continue;

            rows.Add(new FlightScheduleImportRow(
                rowNumber,
                ResolveOption(values[0], stations, rowNumber, Station, issues),
                ResolveOption(values[1], customers, rowNumber, Customer, issues),
                ReadIdentifier(values[2], rowNumber, CustomerCode, issues),
                ReadIdentifier(values[3], rowNumber, ArrivalFlightNumber, issues),
                ReadIdentifier(values[4], rowNumber, DepartureFlightNumber, issues),
                ReadDate(values[7], rowNumber, ArrivalDate, issues),
                ReadTime(values[8], rowNumber, ArrivalTime, issues),
                ReadDate(values[9], rowNumber, DepartureDate, issues),
                ReadTime(values[10], rowNumber, DepartureTime, issues),
                selectedServices,
                ResolveOption(values[5], operationTypes, rowNumber, OperationType, issues),
                ResolveOption(values[6], aircraftTypes, rowNumber, AircraftType, issues)));

            if (previewValues is not null && previewServices is not null)
            {
                previewRows.Add(new(rowNumber, previewValues[0] ?? "", previewValues[1] ?? "", previewValues[2] ?? "",
                    previewValues[3] ?? "", previewValues[4] ?? "", previewValues[5] ?? "", previewValues[6] ?? "",
                    previewValues[7] ?? "", previewValues[8] ?? "", previewValues[9] ?? "", previewValues[10] ?? "", previewServices));
            }

            void AddPreviewValue(int index, string text)
            {
                var display = LimitPreviewText(text);
                if (index < previewValues!.Length)
                    previewValues[index] = display;
                else
                    previewServices!.Add(display);
            }
        }

        return new(new ImportFlightScheduleCommand(rows, issues, additionalServiceColumns), previewRows);
    }

    private static Dictionary<string, Guid> ByLabel(IReadOnlyList<FlightScheduleImportOption> options) =>
        options.ToDictionary(option => option.Label, option => option.Id, StringComparer.OrdinalIgnoreCase);

    private static Guid? ResolveOption(XLCellValue value, Dictionary<string, Guid> options,
        int row, string column, List<FlightScheduleImportIssue> issues)
    {
        if (value.IsBlank)
            return null;
        if (value.TryGetText(out var text) && options.TryGetValue(text.Trim(), out var matched))
            return matched;

        issues.Add(new(row, column, ErrorPrefix + "UnknownOption", "Choose a value from this template's drop-down list."));
        return null;
    }

    private static string? ReadIdentifier(XLCellValue value, int row, string column, List<FlightScheduleImportIssue> issues)
    {
        if (value.IsBlank)
            return null;
        if (value.TryGetText(out var text))
            return text;
        if (value.IsNumber && double.IsInteger(value.GetNumber()))
            return value.GetNumber().ToString("0", WorkbookCulture);

        issues.Add(new(row, column, ErrorPrefix + "IdentifierInvalid",
            column == CustomerCode ? "Enter the customer code as text." : "Enter 1–4 digits without a customer code."));
        return null;
    }

    private static DateOnly? ReadDate(XLCellValue value, int row, string column, List<FlightScheduleImportIssue> issues)
    {
        if (value.IsBlank)
            return null;
        if (value.TryGetText(out var text) &&
            DateOnly.TryParseExact(text.Trim(), "yyyy-MM-dd", WorkbookCulture, DateTimeStyles.None, out var date))
        {
            return date;
        }
        if (ReadNativeDate(value) is { } nativeDate)
            return nativeDate;

        issues.Add(new(row, column, ErrorPrefix + "DateInvalid", "Enter an Excel date or use YYYY-MM-DD."));
        return null;
    }

    private static TimeOnly? ReadTime(XLCellValue value, int row, string column, List<FlightScheduleImportIssue> issues)
    {
        if (value.IsBlank)
            return null;
        if (value.TryGetText(out var text) &&
            TimeOnly.TryParseExact(text.Trim(), "HH:mm", WorkbookCulture, DateTimeStyles.None, out var time))
        {
            return time;
        }
        if (ReadNativeTime(value) is { } nativeTime)
            return nativeTime;

        issues.Add(new(row, column, ErrorPrefix + "TimeInvalid", "Enter a 24-hour time in HH:mm format."));
        return null;
    }

    private static DateOnly? ReadNativeDate(XLCellValue value) =>
        (value.IsDateTime || value.IsNumber) && value.GetUnifiedNumber() >= 1 &&
        value.TryConvert(out DateTime excelDate) && excelDate.TimeOfDay == TimeSpan.Zero
            ? DateOnly.FromDateTime(excelDate)
            : null;

    private static TimeOnly? ReadNativeTime(XLCellValue value)
    {
        if (value.IsUnifiedNumber && value.GetUnifiedNumber() is >= 0 and < 1)
        {
            const int minutesPerDay = 24 * 60;
            var minutes = value.GetUnifiedNumber() * minutesPerDay;
            var roundedMinutes = (int)Math.Round(minutes);
            // Excel stores a time of day as a floating-point fraction of a day.
            if (roundedMinutes < minutesPerDay && Math.Abs(minutes - roundedMinutes) < 0.000001)
                return new TimeOnly(roundedMinutes / 60, roundedMinutes % 60);
        }

        return null;
    }

    private static string FormatPreviewValue(XLCellValue value, string column) => column switch
    {
        ArrivalDate or DepartureDate when ReadNativeDate(value) is { } date => date.ToString("yyyy-MM-dd", WorkbookCulture),
        ArrivalTime or DepartureTime when ReadNativeTime(value) is { } time => time.ToString("HH:mm", WorkbookCulture),
        _ => value.ToString(WorkbookCulture)
    };

    private static string LimitPreviewText(string text)
    {
        if (text.Length <= MaxDisplayCellLength)
            return text;

        var length = MaxDisplayCellLength - 1;
        if (char.IsHighSurrogate(text[length - 1]))
            length--;
        return text[..length] + "…";
    }
}
