using MasterData.Contracts.Resources;

namespace MasterData.Contracts.Readers;

// Lightweight, point-in-time read projections MasterData exposes to other modules (e.g. Operations)
// so they can validate references and capture immutable snapshots without referencing MasterData
// Domain/Infrastructure. These are read DTOs, not the consuming module's stored snapshot value objects.

public sealed record CustomerReadSnapshot(Guid Id, string? IataCode, string? IcaoCode, string Name, bool IsActive);

public sealed record StationReadSnapshot(Guid Id, string IataCode, string? IcaoCode, string Name, bool IsActive, string TimeZoneId, string? City = null);

public sealed record AtaChapterReadSnapshot(Guid Id, Guid CategoryId, string CategoryName, string Code, string Title, bool IsActive, bool CategoryIsActive);

public sealed record OperationTypeReadSnapshot(Guid Id, string Name, bool IsActive);

public sealed record AircraftTypeReadSnapshot(Guid Id, string Manufacturer, string Model, bool IsActive);

public sealed record ServiceReadSnapshot(Guid Id, string Name, bool IsActive);

public sealed record StaffMemberReadSnapshot(Guid Id, string FullName, string EmployeeId, Guid StationId, Guid ManpowerTypeId, bool IsActive);

public sealed record ToolReadSnapshot(
    Guid Id,
    string Name,
    bool IsActive,
    ResourceCalculationType CalculationType = ResourceCalculationType.Duration);

public sealed record MaterialReadSnapshot(
    Guid Id,
    string Name,
    bool IsActive,
    ResourceCalculationType CalculationType = ResourceCalculationType.Quantity);

public sealed record GeneralSupportReadSnapshot(
    Guid Id,
    string Name,
    bool IsActive,
    ResourceCalculationType CalculationType = ResourceCalculationType.Quantity);

public sealed record ManpowerTypeReadSnapshot(Guid Id, string Name, bool IsActive);

/// <summary>
/// Cross-module read seam over MasterData catalogs. Implemented in MasterData.Infrastructure and
/// registered by the MasterData module. Consuming modules depend only on this contract.
/// </summary>
public interface IMasterDataReader
{
    public Task<AtaChapterReadSnapshot?> GetAtaChapterAsync(Guid id, CancellationToken cancellationToken);

    public Task<IReadOnlyList<AtaChapterReadSnapshot>> GetActiveAtaChaptersAsync(CancellationToken cancellationToken);

    public Task<CustomerReadSnapshot?> GetCustomerAsync(Guid id, CancellationToken cancellationToken);

    public Task<StationReadSnapshot?> GetStationAsync(Guid id, CancellationToken cancellationToken);

    // Default implementation keeps existing adapters compatible; the EF reader uses one query.
    public async Task<IReadOnlyList<StationReadSnapshot>> GetStationsAsync(IReadOnlyCollection<Guid> ids, CancellationToken cancellationToken)
    {
        var stations = new List<StationReadSnapshot>();
        foreach (var id in ids.Distinct())
        {
            if (await GetStationAsync(id, cancellationToken) is { } station)
                stations.Add(station);
        }
        return stations;
    }

    public Task<OperationTypeReadSnapshot?> GetOperationTypeAsync(Guid id, CancellationToken cancellationToken);

    public Task<AircraftTypeReadSnapshot?> GetAircraftTypeAsync(Guid id, CancellationToken cancellationToken);

    public Task<ServiceReadSnapshot?> GetServiceAsync(Guid id, CancellationToken cancellationToken);

    public Task<IReadOnlyList<ServiceReadSnapshot>> GetServicesAsync(IReadOnlyCollection<Guid> ids, CancellationToken cancellationToken);

    public Task<StaffMemberReadSnapshot?> GetStaffMemberAsync(Guid id, CancellationToken cancellationToken);

    public async Task<StationReadSnapshot?> GetActiveStaffStationAsync(Guid staffId, CancellationToken cancellationToken)
    {
        var staff = await GetStaffMemberAsync(staffId, cancellationToken);
        if (staff is null || !staff.IsActive)
            return null;

        var station = await GetStationAsync(staff.StationId, cancellationToken);
        return station is { IsActive: true } ? station : null;
    }

    public Task<IReadOnlyList<StaffMemberReadSnapshot>> GetStaffMembersAsync(IReadOnlyCollection<Guid> ids, CancellationToken cancellationToken);

    public Task<IReadOnlyList<StaffMemberReadSnapshot>> GetActiveStaffMembersForStationAsync(Guid stationId, CancellationToken cancellationToken);

    public Task<ToolReadSnapshot?> GetToolAsync(Guid id, CancellationToken cancellationToken);

    public Task<MaterialReadSnapshot?> GetMaterialAsync(Guid id, CancellationToken cancellationToken);

    public Task<GeneralSupportReadSnapshot?> GetGeneralSupportAsync(Guid id, CancellationToken cancellationToken);

    public Task<ManpowerTypeReadSnapshot?> GetManpowerTypeAsync(Guid id, CancellationToken cancellationToken);

    public Task<IReadOnlyList<ManpowerTypeReadSnapshot>> GetManpowerTypesAsync(IReadOnlyCollection<Guid> ids, CancellationToken cancellationToken);

    /// <summary>
    /// Returns active performed-service ids explicitly allowed for an active manpower type.
    /// An unknown or inactive manpower type returns an empty set.
    /// </summary>
    public Task<IReadOnlySet<Guid>> GetAllowedActiveServiceIdsAsync(Guid manpowerTypeId, CancellationToken cancellationToken);

    /// <summary>Services visible in flight details. Missing, inactive or out-of-station staff have none.</summary>
    public async Task<IReadOnlySet<Guid>> GetAllowedActiveServiceIdsForStaffAsync(
        Guid staffId, Guid stationId, CancellationToken cancellationToken)
    {
        var staff = await GetStaffMemberAsync(staffId, cancellationToken);
        if (staff is null || !staff.IsActive || staff.StationId != stationId)
            return new HashSet<Guid>();

        return await GetAllowedActiveServiceIdsAsync(staff.ManpowerTypeId, cancellationToken);
    }

    // Active catalog listings for the mobile offline cache (small, low-volatility lists that the
    // mobile client mirrors into its local database on each catalog refresh).

    public Task<IReadOnlyList<ServiceReadSnapshot>> GetActiveServicesAsync(CancellationToken cancellationToken);

    public Task<IReadOnlyList<ToolReadSnapshot>> GetActiveToolsAsync(CancellationToken cancellationToken);

    public Task<IReadOnlyList<MaterialReadSnapshot>> GetActiveMaterialsAsync(CancellationToken cancellationToken);

    public Task<IReadOnlyList<GeneralSupportReadSnapshot>> GetActiveGeneralSupportsAsync(CancellationToken cancellationToken);

    public Task<IReadOnlyList<CustomerReadSnapshot>> GetActiveCustomersAsync(CancellationToken cancellationToken);

    public Task<IReadOnlyList<AircraftTypeReadSnapshot>> GetActiveAircraftTypesAsync(CancellationToken cancellationToken);
}
