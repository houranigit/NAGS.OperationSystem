using System.Globalization;
using ClosedXML.Excel;
using Operations.Application.Features.Flights;
using static Operations.Application.Features.Flights.FlightScheduleImportColumns;

namespace Operations.Api.Imports;

internal static class FlightScheduleImportRows
{
    private const string ErrorPrefix = "Operations.FlightScheduleImport.";
    private static readonly CultureInfo WorkbookCulture = CultureInfo.InvariantCulture;

    public static ImportFlightScheduleCommand Read(IXLWorksheet schedule,
        IReadOnlyList<string> additionalServiceColumns,
        IReadOnlyList<IReadOnlyList<FlightScheduleImportOption>> issuedLookups, CancellationToken cancellationToken)
    {
        var stations = ByLabel(issuedLookups[0]);
        var customers = ByLabel(issuedLookups[1]);
        var services = ByLabel(issuedLookups[2]);
        var operationTypes = ByLabel(issuedLookups[3]);
        var aircraftTypes = ByLabel(issuedLookups[4]);
        var rows = new List<FlightScheduleImportRow>();
        var issues = new List<FlightScheduleImportIssue>();

        foreach (var row in schedule.RowsUsed(XLCellsUsedOptions.Contents))
        {
            cancellationToken.ThrowIfCancellationRequested();
            var rowNumber = row.RowNumber();
            if (rowNumber == 1)
                continue;

            var hasValue = false;
            var values = new XLCellValue[Headers.Count - 1];
            var selectedServices = new List<FlightScheduleImportService>();
            foreach (var cell in row.CellsUsed(XLCellsUsedOptions.Contents))
            {
                var index = cell.Address.ColumnNumber - 1;
                var column = index < Headers.Count ? Headers[index] : additionalServiceColumns[index - Headers.Count];
                if (cell.HasFormula)
                {
                    hasValue = true;
                    issues.Add(new(rowNumber, column, ErrorPrefix + "FormulaNotAllowed",
                        "Enter a value or paste values only. Formulas are not allowed."));
                    continue;
                }

                var value = cell.Value;
                if (value.IsBlank || (value.IsText && string.IsNullOrWhiteSpace(value.GetText())))
                    continue;

                hasValue = true;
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
                ReadFlightNumber(values[2], rowNumber, issues),
                ReadDate(values[5], rowNumber, ArrivalDate, issues),
                ReadTime(values[6], rowNumber, ArrivalTime, issues),
                ReadDate(values[7], rowNumber, DepartureDate, issues),
                ReadTime(values[8], rowNumber, DepartureTime, issues),
                selectedServices,
                ResolveOption(values[3], operationTypes, rowNumber, OperationType, issues),
                ResolveOption(values[4], aircraftTypes, rowNumber, AircraftType, issues)));
        }

        return new ImportFlightScheduleCommand(rows, issues, additionalServiceColumns);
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

    private static string? ReadFlightNumber(XLCellValue value, int row, List<FlightScheduleImportIssue> issues)
    {
        if (value.IsBlank)
            return null;
        if (value.TryGetText(out var text))
            return text;
        if (value.IsNumber && double.IsInteger(value.GetNumber()))
            return value.GetNumber().ToString("0", WorkbookCulture);

        issues.Add(new(row, FlightNumber, ErrorPrefix + "FlightNumberInvalid", "Enter the flight number as text."));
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
        if ((value.IsDateTime || value.IsNumber) && value.GetUnifiedNumber() >= 1 &&
            value.TryConvert(out DateTime excelDate) && excelDate.TimeOfDay == TimeSpan.Zero)
        {
            return DateOnly.FromDateTime(excelDate);
        }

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
        if (value.IsUnifiedNumber && value.GetUnifiedNumber() is >= 0 and < 1)
        {
            const int minutesPerDay = 24 * 60;
            var minutes = value.GetUnifiedNumber() * minutesPerDay;
            var roundedMinutes = (int)Math.Round(minutes);
            // Excel stores a time of day as a floating-point fraction of a day.
            if (roundedMinutes < minutesPerDay && Math.Abs(minutes - roundedMinutes) < 0.000001)
                return new TimeOnly(roundedMinutes / 60, roundedMinutes % 60);
        }

        issues.Add(new(row, column, ErrorPrefix + "TimeInvalid", "Enter a 24-hour time in HH:mm format."));
        return null;
    }
}
