namespace Operations.Infrastructure.BackgroundJobs;

/// <summary>One checkpoint per station, saved with its report emails in the Operations outbox.</summary>
internal sealed class StationFlightReportDispatch(Guid stationId)
{
    public Guid StationId { get; } = stationId;
    public DateTimeOffset LastReportAtUtc { get; set; }
}
