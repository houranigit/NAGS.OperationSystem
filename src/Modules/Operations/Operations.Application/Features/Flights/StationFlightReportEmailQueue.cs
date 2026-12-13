using System.Globalization;
using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Email;
using MasterData.Contracts.Readers;
using Microsoft.EntityFrameworkCore;
using Operations.Application.Abstractions;
using Operations.Application.Contracts;

namespace Operations.Application.Features.Flights;

public sealed class StationFlightReportEmailQueue(
    IOperationsDbContext db, IStationFlightReportPdfRenderer renderer, IEmailContentProtector protector)
{
    public async Task EnqueueAsync(StationFlightReportSchedule station, DateTimeOffset reportAtUtc, CancellationToken ct)
    {
        var rows = await LoadRowsAsync(station, reportAtUtc, ct);
        var content = renderer.Render(station, reportAtUtc, rows);
        var local = TimeZoneInfo.ConvertTime(reportAtUtc, TimeZoneInfo.FindSystemTimeZoneById(station.TimeZoneId));
        var time = local.ToString("dd MMM yyyy HH:mm", CultureInfo.InvariantCulture);
        var subject = $"{station.IataCode} flight report - {time}";
        var summary = rows.Count switch
        {
            0 => "No flights matched the selected statuses and time windows.",
            1 => "The attached PDF includes one flight.",
            _ => $"The attached PDF includes {rows.Count} flights."
        };
        var description = $"{station.Name} ({station.IataCode}) at {time} station time. {summary}";
        var fileName = FormattableString.Invariant($"{station.IataCode}-flights-{local:yyyyMMdd-HHmm}.pdf");
        var attachment = new EmailAttachment(fileName, "application/pdf", content);
        foreach (var recipient in station.Recipients)
        {
            var email = NagsOperationsEmailTemplate.FlightReport(recipient.Email, recipient.Name, subject, description, attachment);
            db.EnqueueEmail(protector, email, kind: "station-flight-report");
        }
    }

    private async Task<IReadOnlyList<StationFlightReportRow>> LoadRowsAsync(
        StationFlightReportSchedule station, DateTimeOffset reportAtUtc, CancellationToken ct)
    {
        var statuses = station.Statuses.Select(Enum.Parse<FlightReportStatus>).ToArray();
        if (statuses.Length == 0)
            return [];

        var previous = reportAtUtc.AddHours(-station.IntervalHours);
        var next = reportAtUtc.AddHours(station.IntervalHours);
        var flights = db.Flights.AsNoTracking().Where(f => f.IsFlight && f.Station.StationId == station.StationId);
        var matches = FlightListQuery.MatchReportFilters(flights, FlightListType.All, statuses, reportAtUtc, null, null);

        // Terminal events belong to (previous, report]. The register's ATD controls membership
        // even when a later RTR departure is displayed on the report.
        var selected = await (
            from match in matches
            let flight = match.Flight
            let canceledAt = flight.CancellationSubmissions.OrderByDescending(c => c.IsAccepted)
                .ThenBy(c => c.CreatedAtUtc).ThenBy(c => c.Id)
                .Select(c => (DateTimeOffset?)c.Details.CanceledAtUtc).FirstOrDefault()
            where match.Status != FlightReportStatus.Scheduled || flight.Schedule.Sta <= next
            where match.Status != FlightReportStatus.Departed || match.ActualDepartureUtc > previous && match.ActualDepartureUtc <= reportAtUtc
            where match.Status != FlightReportStatus.AutoClosed || flight.ApprovedAtUtc > previous && flight.ApprovedAtUtc <= reportAtUtc
            where match.Status != FlightReportStatus.Canceled || canceledAt > previous && canceledAt <= reportAtUtc
            orderby flight.Schedule.Sta, flight.Id
            select new { flight.Id, match.Status, CanceledAt = canceledAt })
            .ToListAsync(ct);
        if (selected.Count == 0)
            return [];

        // Only hydrate the records needed by the PDF, retaining the station boundary on both reads.
        var ids = selected.Select(item => item.Id).ToArray();
        var byId = await flights.Where(f => ids.Contains(f.Id)).AsSplitQuery()
            .Include(f => f.PlannedServices)
            .Include(f => f.ArrivalSubmissions)
            .Include(f => f.DepartureSubmissions)
            .Include(f => f.CancellationSubmissions)
            .Include(f => f.ReturnToRamps)
            .Include(f => f.ServiceRecords)
            .ToDictionaryAsync(f => f.Id, ct);

        return selected.Where(item => byId.ContainsKey(item.Id)).Select(item =>
        {
            var flight = byId[item.Id];
            var row = FlightExportRows.MapRow(flight, station.TimeZoneId, item.Status, flight.IsPerLanding, null);
            var ramp = flight.ReturnToRamps.MaxBy(r => r.Sequence);
            var rtrDeparture = ramp?.DepartureDetails?.DepartedAtUtc;
            var time = item.Status switch
            {
                FlightReportStatus.ReturnedToRamp => ramp?.ArrivalDetails.ArrivedAtUtc,
                FlightReportStatus.Departed => rtrDeparture ?? row.ApprovedWorkOrder?.ActualDepartureUtc,
                FlightReportStatus.AutoClosed => flight.ApprovedAtUtc,
                FlightReportStatus.Canceled => item.CanceledAt,
                FlightReportStatus.Conflict => null,
                _ => flight.Schedule.Sta
            };
            return new StationFlightReportRow(row, item.Status, time,
                item.Status == FlightReportStatus.Departed && rtrDeparture.HasValue, flight.AircraftType?.Model);
        }).ToArray();
    }
}
