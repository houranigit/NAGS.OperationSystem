using System.Text.Json.Serialization;
using MasterData.Contracts.Readers;

namespace MasterData.Contracts;

public sealed record StationFlightReportSettings(
    [property: JsonRequired] bool Enabled,
    [property: JsonRequired] TimeOnly StartTime,
    int IntervalHours,
    IReadOnlyList<StationFlightReportRecipient> Recipients,
    IReadOnlyList<string> Statuses)
{
    // The station audit captures a summary without copying recipient addresses into the outbox.
    public override string ToString() =>
        $"{(Enabled ? "Enabled" : "Disabled")}, {StartTime:HH:mm} every {IntervalHours}h, {Recipients.Count} recipients, {string.Join(", ", Statuses)}";
}
