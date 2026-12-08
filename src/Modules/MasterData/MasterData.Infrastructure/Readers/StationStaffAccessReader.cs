using MasterData.Contracts.Readers;
using MasterData.Domain.PortalAccess;
using MasterData.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;

namespace MasterData.Infrastructure.Readers;

public sealed class StationStaffAccessReader(MasterDataDbContext db) : IStationStaffAccessReader
{
    public async Task<IReadOnlyList<StationStaffAccessOption>> GetEligibleStaffAsync(string loginEmail, CancellationToken cancellationToken) =>
        await (from staff in db.StaffMembers.AsNoTracking()
               join station in db.Stations.AsNoTracking() on staff.StationId equals station.Id
               where staff.Email == loginEmail && staff.IsActive && station.IsActive && staff.LinkedUserId == null
                   && staff.PortalConversionId == null && staff.PortalState != PortalAccessState.Provisioning
               select new StationStaffAccessOption(staff.Id, staff.FullName, station.Name, staff.RowVersion))
            .ToListAsync(cancellationToken);
}
