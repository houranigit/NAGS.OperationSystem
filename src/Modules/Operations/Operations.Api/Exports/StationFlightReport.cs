using MasterData.Contracts.Readers;
using Operations.Application.Contracts;
using Operations.Application.Features.Flights;
using static Operations.Application.Contracts.FlightReportStatus;

namespace Operations.Api.Exports;

/// <summary>The dashboard and detail pages share the same filtered, station-local flight list.</summary>
internal sealed class StationFlightReport
{
    internal sealed record Flight(int Sequence, string Number, FlightReportStatus Status, DateTimeOffset? Time,
        string TimeLabel, Guid CustomerId, string Customer, string Aircraft, string Services, string Remarks);

    internal sealed record Metric(string Label, int Value, string Caption);

    public StationFlightReportSchedule Station { get; }
    public DateTimeOffset LocalTime { get; }
    public IReadOnlyList<Flight> Rows { get; }
    public IReadOnlyDictionary<FlightReportStatus, int> Counts { get; }
    public IReadOnlyList<Metric> Metrics { get; }
    public IReadOnlyList<Flight> Arrivals { get; }
    public IReadOnlyList<Flight> Review { get; }
    public string Window { get; }

    public StationFlightReport(StationFlightReportSchedule station, DateTimeOffset reportAtUtc,
        IReadOnlyList<StationFlightReportRow> rows)
    {
        Station = station;
        var zone = TimeZoneInfo.FindSystemTimeZoneById(station.TimeZoneId);
        LocalTime = TimeZoneInfo.ConvertTime(reportAtUtc, zone);
        var counts = station.Statuses.Select(Enum.Parse<FlightReportStatus>).Distinct().ToDictionary(status => status, _ => 0);
        Rows = rows.Where(row => counts.ContainsKey(row.Status))
            .Select((row, index) => Project(row, index + 1, zone)).ToArray();
        foreach (var flight in Rows)
            counts[flight.Status]++;
        Counts = counts;
        Arrivals = Rows.Where(f => (f.Status is DueSoon or Scheduled) && f.Time.HasValue)
            .OrderBy(f => f.Time).Take(5).ToArray();
        Review = Rows.Where(f => f.Status is ArrivalNotRecorded or ReturnedToRamp or Conflict).ToArray();
        Metrics = Summary(zone).Take(4).ToArray();
        Window = ReportWindow(TimeZoneInfo.ConvertTime(reportAtUtc.AddHours(station.IntervalHours), zone));
    }

    private static Flight Project(StationFlightReportRow row, int sequence, TimeZoneInfo zone)
    {
        var flight = row.Flight;
        var work = flight.ApprovedWorkOrder;
        var services = work?.ServiceNames is { Count: > 0 } performed
            ? string.Join(", ", performed)
            : flight.IsPerLanding ? "Per Landing" : string.Join(", ", flight.PlannedServiceNames);
        var label = row.Status switch
        {
            ReturnedToRamp => "RTR",
            Departed => row.IsRtrDeparture ? "RTRD" : "ATD",
            AutoClosed or Canceled or Conflict => "",
            _ => "STA"
        };
        return new Flight(sequence, work?.ActualFlightNumber ?? flight.FlightNumber, row.Status,
            row.Status != Conflict && row.StatusTimeUtc is { } time ? TimeZoneInfo.ConvertTime(time, zone) : null,
            label, flight.CustomerId, flight.CustomerName, work?.AircraftModel ?? row.ScheduledAircraftModel ?? "",
            services, work?.Remarks ?? "");
    }

    private IEnumerable<Metric> Summary(TimeZoneInfo zone)
    {
        var customers = Rows.Select(f => f.CustomerId).Distinct().Count();
        yield return new("Flights in report", Rows.Count, customers == 1 ? "1 airline customer" : $"{customers} airline customers");

        var ground = Counts.TryGetValue(OnGround, out var onGround);
        var returns = Counts.TryGetValue(ReturnedToRamp, out var returned);
        if (ground && returns)
            yield return new("At the station", onGround + returned, $"{onGround} on ground, {returned} RTR");
        else if (ground)
            yield return new("On ground", onGround, "Arrival recorded");
        else if (returns)
            yield return new("Return to ramp", returned, "Open returns");

        if (Counts.TryGetValue(DueSoon, out var due))
        {
            var until = TimeZoneInfo.ConvertTime(LocalTime.AddMinutes(30), zone);
            yield return new("Due within 30 min", due, $"By {until:HH:mm} local time");
        }
        if (Counts.TryGetValue(Departed, out var departed))
        {
            var afterReturn = Rows.Count(f => f.TimeLabel == "RTRD");
            yield return new("Departed", departed, afterReturn > 0 ? $"{afterReturn} after a return to ramp" : PastInterval);
        }
        if (Counts.TryGetValue(ArrivalNotRecorded, out var awaiting))
            yield return new("Awaiting ATA", awaiting, "Arrival not recorded");
        if (Counts.TryGetValue(Conflict, out var conflicts))
            yield return new("Conflict", conflicts, "Reports disagree");
        if (Counts.TryGetValue(Scheduled, out var scheduled))
            yield return new("Scheduled", scheduled, "Through the next report");
        if (Counts.TryGetValue(AutoClosed, out var closed))
            yield return new("Auto closed", closed, PastInterval);
        if (Counts.TryGetValue(Canceled, out var canceled))
            yield return new("Canceled", canceled, PastInterval);
    }

    private string PastInterval => Station.IntervalHours == 1 ? "Past hour" : $"Past {Station.IntervalHours} hours";

    private string ReportWindow(DateTimeOffset next)
    {
        var events = new List<string>();
        if (Counts.ContainsKey(Departed)) events.Add("departures");
        if (Counts.ContainsKey(AutoClosed)) events.Add("automatic closures");
        if (Counts.ContainsKey(Canceled)) events.Add("cancellations");
        var notes = new List<string>();
        if (events.Count > 0)
        {
            var subject = events.Count == 1 ? events[0] : $"{string.Join(", ", events.SkipLast(1))} and {events[^1]}";
            notes.Add($"{char.ToUpperInvariant(subject[0])}{subject[1..]} cover the {PastInterval.ToLowerInvariant()}.");
        }
        if (Counts.ContainsKey(Scheduled))
            notes.Add(FormattableString.Invariant($"Scheduled arrivals run through {next:dd MMM} at {next:HH:mm}."));
        if (notes.Count == 0)
            notes.Add(FormattableString.Invariant($"Flight statuses as of {LocalTime:dd MMM yyyy HH:mm} station time. Next report at {next:dd MMM yyyy HH:mm}."));
        return string.Join(" ", notes);
    }
}
