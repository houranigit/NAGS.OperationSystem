namespace MasterData.Contracts.Readers;

public sealed record StationFlightReportRecipient(string Name, string Email);

public sealed record StationFlightReportSchedule(
    Guid StationId,
    string IataCode,
    string Name,
    string TimeZoneId,
    DateTimeOffset FirstSendUtc,
    int IntervalHours,
    IReadOnlyList<StationFlightReportRecipient> Recipients,
    IReadOnlyList<string> Statuses);

/// <summary>Active stations with reporting enabled, for scheduled delivery by Operations.</summary>
public interface IStationFlightReportReader
{
    public Task<IReadOnlyList<StationFlightReportSchedule>> GetEnabledAsync(CancellationToken cancellationToken);
}

/// <summary>Operations verifies that this caller can export all flights in their station scope.</summary>
public interface IStationFlightReportAccess
{
    public bool CanManage { get; }
}
