using BuildingBlocks.Domain.Aggregates;
using MasterData.Contracts.Readers;
using MasterData.Domain.LegacySystem;
using MasterData.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;

namespace MasterData.Infrastructure.Readers;

public sealed class LegacySystemIdReader(MasterDataDbContext db) : ILegacySystemIdReader
{
    public async Task<LegacySystemIdLookup> GetAsync(LegacySystemIdRequest request, CancellationToken cancellationToken)
    {
        var staffIds = request.StaffMembers?.Distinct().ToArray() ?? [];
        var staffRows = staffIds.Length == 0
            ? []
            : await db.StaffMembers.AsNoTracking()
                .Where(x => EF.Parameter(staffIds).Contains(x.Id))
                .Select(x => new { x.Id, x.LegacySystemId, x.ManpowerTypeId })
                .ToListAsync(cancellationToken);
        var staffMembers = staffRows.ToDictionary(x => x.Id, x => x.LegacySystemId);
        var staffMemberManpowerTypeIds = staffRows.ToDictionary(x => x.Id, x => x.ManpowerTypeId);
        var manpowerTypeIds = (request.ManpowerTypes ?? []).Concat(staffMemberManpowerTypeIds.Values);

        // Send one UNION ALL for the requested catalogs. The same ID can occur in multiple
        // catalogs, so each branch carries its own destination in the lookup.
        var catalogs = new List<Dictionary<Guid, string?>>();
        IQueryable<Mapping>? mappings = null;
        Dictionary<Guid, string?> AddCatalog<TEntity>(DbSet<TEntity> entities, IEnumerable<Guid>? requestedIds)
            where TEntity : AggregateRoot<Guid>, ILegacySystemIdentified
        {
            var ids = requestedIds?.Distinct().ToArray() ?? [];
            if (ids.Length == 0)
                return [];

            var catalog = catalogs.Count;
            var result = new Dictionary<Guid, string?>();
            catalogs.Add(result);
            var rows = entities.AsNoTracking()
                .Where(x => EF.Parameter(ids).Contains(x.Id))
                .Select(x => new Mapping { Catalog = catalog, Id = x.Id, LegacySystemId = x.LegacySystemId });
            mappings = mappings is null ? rows : mappings.Concat(rows);
            return result;
        }

        var lookup = new LegacySystemIdLookup(
            AddCatalog(db.Services, request.Services),
            AddCatalog(db.Tools, request.Tools),
            AddCatalog(db.Materials, request.Materials),
            AddCatalog(db.GeneralSupports, request.GeneralSupports),
            AddCatalog(db.Customers, request.Customers),
            AddCatalog(db.Stations, request.Stations),
            AddCatalog(db.ManpowerTypes, manpowerTypeIds),
            AddCatalog(db.OperationTypes, request.OperationTypes),
            AddCatalog(db.AircraftTypes, request.AircraftTypes),
            staffMembers, staffMemberManpowerTypeIds);

        if (mappings is not null)
        {
            await foreach (var row in mappings.AsAsyncEnumerable().WithCancellation(cancellationToken))
                catalogs[row.Catalog].Add(row.Id, row.LegacySystemId);
        }
        return lookup;
    }

    private sealed class Mapping
    {
        public int Catalog { get; init; }
        public Guid Id { get; init; }
        public string? LegacySystemId { get; init; }
    }
}
