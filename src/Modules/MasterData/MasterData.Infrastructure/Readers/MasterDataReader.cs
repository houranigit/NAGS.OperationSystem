using MasterData.Contracts.Readers;
using MasterData.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;

namespace MasterData.Infrastructure.Readers;

/// <summary>
/// EF-backed implementation of the cross-module MasterData read seam. All reads are no-tracking
/// projections against the MasterData store; callers snapshot the results into their own aggregates.
/// </summary>
public sealed class MasterDataReader(MasterDataDbContext db) : IMasterDataReader
{
    public Task<AtaChapterReadSnapshot?> GetAtaChapterAsync(Guid id, CancellationToken cancellationToken) =>
        db.AtaChapters.AsNoTracking().Where(x => x.Id == id)
            .Select(x => new AtaChapterReadSnapshot(x.Id, x.CategoryId, x.Category.Name, x.Code, x.Title, x.IsActive, x.Category.IsActive))
            .FirstOrDefaultAsync(cancellationToken);

    public async Task<IReadOnlyList<AtaChapterReadSnapshot>> GetActiveAtaChaptersAsync(CancellationToken cancellationToken) =>
        await db.AtaChapters.AsNoTracking().Where(x => x.IsActive && x.Category.IsActive)
            .OrderBy(x => x.Code).ThenBy(x => x.Id)
            .Select(x => new AtaChapterReadSnapshot(x.Id, x.CategoryId, x.Category.Name, x.Code, x.Title, x.IsActive, x.Category.IsActive))
            .ToListAsync(cancellationToken);

    public Task<CustomerReadSnapshot?> GetCustomerAsync(Guid id, CancellationToken cancellationToken) =>
        db.Customers.AsNoTracking()
            .Where(c => c.Id == id)
            .Select(c => new CustomerReadSnapshot(c.Id, c.IataCode, c.IcaoCode, c.Name, c.IsActive))
            .FirstOrDefaultAsync(cancellationToken);

    public Task<StationReadSnapshot?> GetStationAsync(Guid id, CancellationToken cancellationToken) =>
        db.Stations.AsNoTracking()
            .Where(s => s.Id == id)
            .Select(s => new StationReadSnapshot(s.Id, s.IataCode, s.IcaoCode, s.Name, s.IsActive, s.TimeZoneId, s.City))
            .FirstOrDefaultAsync(cancellationToken);

    public async Task<IReadOnlyList<StationReadSnapshot>> GetStationsAsync(IReadOnlyCollection<Guid> ids, CancellationToken cancellationToken) =>
        await db.Stations.AsNoTracking()
            .Where(s => ids.Contains(s.Id))
            .Select(s => new StationReadSnapshot(s.Id, s.IataCode, s.IcaoCode, s.Name, s.IsActive, s.TimeZoneId, s.City))
            .ToListAsync(cancellationToken);

    public Task<OperationTypeReadSnapshot?> GetOperationTypeAsync(Guid id, CancellationToken cancellationToken) =>
        db.OperationTypes.AsNoTracking()
            .Where(o => o.Id == id)
            .Select(o => new OperationTypeReadSnapshot(o.Id, o.Name, o.IsActive))
            .FirstOrDefaultAsync(cancellationToken);

    public Task<AircraftTypeReadSnapshot?> GetAircraftTypeAsync(Guid id, CancellationToken cancellationToken) =>
        db.AircraftTypes.AsNoTracking()
            .Where(a => a.Id == id)
            .Select(a => new AircraftTypeReadSnapshot(a.Id, a.Manufacturer.ToString(), a.Model, a.IsActive))
            .FirstOrDefaultAsync(cancellationToken);

    public Task<ServiceReadSnapshot?> GetServiceAsync(Guid id, CancellationToken cancellationToken) =>
        db.Services.AsNoTracking()
            .Where(s => s.Id == id)
            .Select(s => new ServiceReadSnapshot(s.Id, s.Name, s.IsActive))
            .FirstOrDefaultAsync(cancellationToken);

    public async Task<IReadOnlyList<ServiceReadSnapshot>> GetServicesAsync(IReadOnlyCollection<Guid> ids, CancellationToken cancellationToken)
    {
        if (ids.Count == 0)
            return [];

        return await db.Services.AsNoTracking()
            .Where(s => ids.Contains(s.Id))
            .Select(s => new ServiceReadSnapshot(s.Id, s.Name, s.IsActive))
            .ToListAsync(cancellationToken);
    }

    public Task<StaffMemberReadSnapshot?> GetStaffMemberAsync(Guid id, CancellationToken cancellationToken) =>
        db.StaffMembers.AsNoTracking()
            .Where(s => s.Id == id)
            .Select(s => new StaffMemberReadSnapshot(s.Id, s.FullName, s.EmployeeId, s.StationId, s.ManpowerTypeId, s.IsActive))
            .FirstOrDefaultAsync(cancellationToken);

    public Task<StationReadSnapshot?> GetActiveStaffStationAsync(Guid staffId, CancellationToken cancellationToken) =>
        (from staff in db.StaffMembers.AsNoTracking()
         join station in db.Stations.AsNoTracking() on staff.StationId equals station.Id
         where staff.Id == staffId && staff.IsActive && station.IsActive
         select new StationReadSnapshot(
             station.Id, station.IataCode, station.IcaoCode, station.Name, station.IsActive, station.TimeZoneId, station.City))
        .FirstOrDefaultAsync(cancellationToken);

    public async Task<IReadOnlyList<StaffMemberReadSnapshot>> GetStaffMembersAsync(IReadOnlyCollection<Guid> ids, CancellationToken cancellationToken)
    {
        if (ids.Count == 0)
            return [];

        return await db.StaffMembers.AsNoTracking()
            .Where(s => ids.Contains(s.Id))
            .Select(s => new StaffMemberReadSnapshot(s.Id, s.FullName, s.EmployeeId, s.StationId, s.ManpowerTypeId, s.IsActive))
            .ToListAsync(cancellationToken);
    }

    public async Task<IReadOnlyList<StaffMemberReadSnapshot>> GetActiveStaffMembersForStationAsync(Guid stationId, CancellationToken cancellationToken)
    {
        return await db.StaffMembers.AsNoTracking()
            .Where(s => s.StationId == stationId && s.IsActive)
            .OrderBy(s => s.FullName)
            .ThenBy(s => s.EmployeeId)
            .Select(s => new StaffMemberReadSnapshot(s.Id, s.FullName, s.EmployeeId, s.StationId, s.ManpowerTypeId, s.IsActive))
            .ToListAsync(cancellationToken);
    }

    public Task<ToolReadSnapshot?> GetToolAsync(Guid id, CancellationToken cancellationToken) =>
        db.Tools.AsNoTracking()
            .Where(t => t.Id == id)
            .Select(t => new ToolReadSnapshot(t.Id, t.Name, t.IsActive, t.CalculationType))
            .FirstOrDefaultAsync(cancellationToken);

    public Task<MaterialReadSnapshot?> GetMaterialAsync(Guid id, CancellationToken cancellationToken) =>
        db.Materials.AsNoTracking()
            .Where(m => m.Id == id)
            .Select(m => new MaterialReadSnapshot(m.Id, m.Name, m.IsActive, m.CalculationType))
            .FirstOrDefaultAsync(cancellationToken);

    public Task<GeneralSupportReadSnapshot?> GetGeneralSupportAsync(Guid id, CancellationToken cancellationToken) =>
        db.GeneralSupports.AsNoTracking()
            .Where(g => g.Id == id)
            .Select(g => new GeneralSupportReadSnapshot(g.Id, g.Name, g.IsActive, g.CalculationType))
            .FirstOrDefaultAsync(cancellationToken);

    public Task<ManpowerTypeReadSnapshot?> GetManpowerTypeAsync(Guid id, CancellationToken cancellationToken) =>
        db.ManpowerTypes.AsNoTracking()
            .Where(m => m.Id == id)
            .Select(m => new ManpowerTypeReadSnapshot(m.Id, m.Name, m.IsActive))
            .FirstOrDefaultAsync(cancellationToken);

    public async Task<IReadOnlyList<ManpowerTypeReadSnapshot>> GetManpowerTypesAsync(IReadOnlyCollection<Guid> ids, CancellationToken cancellationToken)
    {
        if (ids.Count == 0)
            return [];

        return await db.ManpowerTypes.AsNoTracking()
            .Where(m => ids.Contains(m.Id))
            .Select(m => new ManpowerTypeReadSnapshot(m.Id, m.Name, m.IsActive))
            .ToListAsync(cancellationToken);
    }

    public Task<IReadOnlySet<Guid>> GetAllowedActiveServiceIdsAsync(
        Guid manpowerTypeId, CancellationToken cancellationToken) =>
        AllowedServiceIdsAsync(db.ManpowerTypes.Where(type => type.Id == manpowerTypeId && type.IsActive)
            .Select(type => type.Id), cancellationToken);

    public Task<IReadOnlySet<Guid>> GetAllowedActiveServiceIdsForStaffAsync(
        Guid staffId, Guid stationId, CancellationToken cancellationToken) =>
        AllowedServiceIdsAsync(
            from staff in db.StaffMembers
            join type in db.ManpowerTypes on staff.ManpowerTypeId equals type.Id
            where staff.Id == staffId && staff.IsActive && staff.StationId == stationId && type.IsActive
            select type.Id, cancellationToken);

    private async Task<IReadOnlySet<Guid>> AllowedServiceIdsAsync(
        IQueryable<Guid> activeTypeIds, CancellationToken cancellationToken)
    {
        var serviceIds = await (
            from typeId in activeTypeIds
            from service in db.Services.AsNoTracking()
            where service.IsActive &&
                service.Id != MasterData.Contracts.Seeding.WellKnownMasterDataIds.AircraftPerLandingService &&
                (service.Id == MasterData.Contracts.Seeding.WellKnownMasterDataIds.UnknownService ||
                 db.ManpowerTypeAllowedServices.Any(allowance => allowance.ServiceId == service.Id && allowance.ManpowerTypeId == typeId))
            select service.Id).ToListAsync(cancellationToken);

        return serviceIds.ToHashSet();
    }

    public async Task<IReadOnlyList<ServiceReadSnapshot>> GetActiveServicesAsync(CancellationToken cancellationToken) =>
        await db.Services.AsNoTracking()
            .Where(s => s.IsActive)
            .OrderBy(s => s.Name)
            .Select(s => new ServiceReadSnapshot(s.Id, s.Name, s.IsActive))
            .ToListAsync(cancellationToken);

    public async Task<IReadOnlyList<ToolReadSnapshot>> GetActiveToolsAsync(CancellationToken cancellationToken) =>
        await db.Tools.AsNoTracking()
            .Where(t => t.IsActive)
            .OrderBy(t => t.Name)
            .Select(t => new ToolReadSnapshot(t.Id, t.Name, t.IsActive, t.CalculationType))
            .ToListAsync(cancellationToken);

    public async Task<IReadOnlyList<MaterialReadSnapshot>> GetActiveMaterialsAsync(CancellationToken cancellationToken) =>
        await db.Materials.AsNoTracking()
            .Where(m => m.IsActive)
            .OrderBy(m => m.Name)
            .Select(m => new MaterialReadSnapshot(m.Id, m.Name, m.IsActive, m.CalculationType))
            .ToListAsync(cancellationToken);

    public async Task<IReadOnlyList<GeneralSupportReadSnapshot>> GetActiveGeneralSupportsAsync(CancellationToken cancellationToken) =>
        await db.GeneralSupports.AsNoTracking()
            .Where(g => g.IsActive)
            .OrderBy(g => g.Name)
            .Select(g => new GeneralSupportReadSnapshot(g.Id, g.Name, g.IsActive, g.CalculationType))
            .ToListAsync(cancellationToken);

    public async Task<IReadOnlyList<CustomerReadSnapshot>> GetActiveCustomersAsync(CancellationToken cancellationToken) =>
        await db.Customers.AsNoTracking()
            .Where(c => c.IsActive)
            .OrderBy(c => c.Name)
            .Select(c => new CustomerReadSnapshot(c.Id, c.IataCode, c.IcaoCode, c.Name, c.IsActive))
            .ToListAsync(cancellationToken);

    public async Task<IReadOnlyList<AircraftTypeReadSnapshot>> GetActiveAircraftTypesAsync(CancellationToken cancellationToken) =>
        await db.AircraftTypes.AsNoTracking()
            .Where(a => a.IsActive)
            .OrderBy(a => a.Model)
            .Select(a => new AircraftTypeReadSnapshot(a.Id, a.Manufacturer.ToString(), a.Model, a.IsActive))
            .ToListAsync(cancellationToken);
}
