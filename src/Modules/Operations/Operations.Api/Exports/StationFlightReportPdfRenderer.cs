using System.Globalization;
using MasterData.Contracts.Readers;
using MigraDoc.DocumentObjectModel;
using Operations.Application.Contracts;
using Operations.Application.Features.Flights;
using static Operations.Api.Exports.FlightExportDocumentFactory;

namespace Operations.Api.Exports;

internal sealed class StationFlightReportPdfRenderer : IStationFlightReportPdfRenderer
{
    // The portal's light status backgrounds, with separate slate shades for departure and automatic closure.
    private static readonly Dictionary<FlightReportStatus, string> RowColors = new()
    {
        [FlightReportStatus.Scheduled] = "#F2F2F2",
        [FlightReportStatus.DueSoon] = "#FEF3C7",
        [FlightReportStatus.ArrivalNotRecorded] = "#FFEDD9",
        [FlightReportStatus.OnGround] = "#E0ECFF",
        [FlightReportStatus.ReturnedToRamp] = "#F1E9FC",
        [FlightReportStatus.Departed] = "#E8EDF4",
        [FlightReportStatus.AutoClosed] = "#D1DBE7",
        [FlightReportStatus.Canceled] = "#FEE2E2",
        [FlightReportStatus.Conflict] = "#F2C7D0"
    };

    public byte[] Render(StationFlightReportSchedule station, DateTimeOffset reportAtUtc, IReadOnlyList<StationFlightReportRow> rows) =>
        RenderPdf(BuildDocument(station, reportAtUtc, rows));

    internal static Document BuildDocument(
        StationFlightReportSchedule station, DateTimeOffset reportAtUtc, IReadOnlyList<StationFlightReportRow> rows)
    {
        var zone = TimeZoneInfo.FindSystemTimeZoneById(station.TimeZoneId);
        var title = $"Flight Report - {station.IataCode} - {station.Name}";
        var document = CreatePdfDocument(title);
        var section = document.LastSection;
        var legend = RowColors.Where(entry => station.Statuses.Contains(entry.Key.ToString()))
            .Select(entry => (entry.Value, StatusLabel(entry.Key.ToString()))).ToArray();
        AddPdfFooter(section, $"Report time {FormatReportTimestamp(reportAtUtc, zone)}", legend, labelWidth: 2.4, fontSize: 7);
        AddPdfFirstPageHeader(section, title, $"{LocalTime(reportAtUtc, zone)}\n{station.IntervalHours}-hour interval", []);
        PdfColumnSpec<StationFlightReportRow>[] columns =
        [
            new("#", 0.9, ParagraphAlignment.Center, (_, sequence) => sequence.ToString(CultureInfo.InvariantCulture)),
            new("Flight#", 2.1, ParagraphAlignment.Left, (row, _) =>
                DisplayFlightNumber(row.Flight, row.Flight.ApprovedWorkOrder?.ActualFlightNumber ?? row.Flight.FlightNumber)),
            new("Status", 3.9, ParagraphAlignment.Left, (row, _) => StatusText(row, zone)),
            new("Customer", 4.4, ParagraphAlignment.Left, (row, _) => row.Flight.CustomerName),
            new("Aircraft", 2.4, ParagraphAlignment.Left, (row, _) =>
                row.Flight.ApprovedWorkOrder?.AircraftModel ?? row.ScheduledAircraftModel ?? string.Empty),
            new("Services", 5.5, ParagraphAlignment.Left, (row, _) => Services(row.Flight)),
            new("Remarks", 6.2, ParagraphAlignment.Left, (row, _) => row.Flight.ApprovedWorkOrder?.Remarks ?? string.Empty)
        ];
        AddPdfTable(section, rows, columns, (row, _) => RowColors[row.Status]);
        return document;
    }

    private static string Services(FlightExportRowDto flight) =>
        flight.ApprovedWorkOrder?.ServiceNames is { Count: > 0 } performed
            ? string.Join(", ", performed)
            : flight.IsPerLanding ? "Per Landing" : string.Join(", ", flight.PlannedServiceNames);

    private static string StatusText(StationFlightReportRow row, TimeZoneInfo zone)
    {
        if (row.Status == FlightReportStatus.Conflict || row.StatusTimeUtc is not { } time)
            return "-";

        var timestamp = LocalTime(time, zone);
        return row.Status switch
        {
            FlightReportStatus.ReturnedToRamp => $"RTR {timestamp}",
            FlightReportStatus.Departed => row.IsRtrDeparture ? $"RTRD {timestamp}" : $"ATD {timestamp}",
            FlightReportStatus.AutoClosed or FlightReportStatus.Canceled => timestamp,
            _ => $"STA {timestamp}"
        };
    }

    private static string LocalTime(DateTimeOffset time, TimeZoneInfo zone) =>
        TimeZoneInfo.ConvertTime(time, zone).ToString("dd MMM yyyy HH:mm", CultureInfo.InvariantCulture);
}
