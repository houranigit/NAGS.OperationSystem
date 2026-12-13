using MasterData.Contracts.Readers;
using Operations.Application.Contracts;

namespace Operations.Application.Features.Flights;

public sealed record StationFlightReportRow(
    FlightExportRowDto Flight,
    FlightReportStatus Status,
    DateTimeOffset? StatusTimeUtc,
    bool IsRtrDeparture,
    string? ScheduledAircraftModel = null);

public interface IStationFlightReportPdfRenderer
{
    public byte[] Render(StationFlightReportSchedule station, DateTimeOffset reportAtUtc, IReadOnlyList<StationFlightReportRow> rows);
}
