using MasterData.Contracts.Readers;
using MasterData.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;

namespace MasterData.Infrastructure.Readers;

public sealed class StationFlightReportReader(MasterDataDbContext db) : IStationFlightReportReader
{
    public async Task<IReadOnlyList<StationFlightReportSchedule>> GetEnabledAsync(CancellationToken cancellationToken)
    {
        var stations = await db.Stations.AsNoTracking()
            .Where(s => s.IsActive && s.FirstFlightReportUtc != null && s.FlightReport != null)
            .Select(s => new { s.Id, s.IataCode, s.Name, s.TimeZoneId, FirstSendUtc = s.FirstFlightReportUtc!.Value, Report = s.FlightReport! })
            .ToListAsync(cancellationToken);

        return stations.Where(s => s.Report.Enabled)
            .Select(s => new StationFlightReportSchedule(s.Id, s.IataCode, s.Name, s.TimeZoneId, s.FirstSendUtc,
                s.Report.IntervalHours, s.Report.Recipients, s.Report.Statuses))
            .ToList();
    }
}
