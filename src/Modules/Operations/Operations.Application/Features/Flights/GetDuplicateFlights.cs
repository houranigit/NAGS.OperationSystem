using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Application.Pagination;
using BuildingBlocks.Application.Persistence;
using BuildingBlocks.Domain.Results;
using Identity.Contracts;
using MasterData.Contracts.Readers;
using Microsoft.EntityFrameworkCore;
using Operations.Application.Abstractions;
using Operations.Application.Authorization;
using Operations.Application.Contracts;
using Operations.Domain.Authorization;

namespace Operations.Application.Features.Flights;

public sealed record GetDuplicateFlightsQuery(int Page, int PageSize, string? Search = null, Guid? StationId = null,
    bool ExactSta = false, bool NearbySta = false) : IQuery<PagedResult<DuplicateFlightGroupDto>>;

public sealed record GetDuplicateFlightStationsQuery : IQuery<IReadOnlyList<DuplicateFlightStationDto>>;

public sealed class GetDuplicateFlightsQueryHandler(IOperationsDbContext db, IOperationsScope scope, IUserContext user,
    IDuplicateFlightReader duplicates, ICustomerLogoReader logos, IMasterDataReader masterData,
    IUserDisplayNameReader userNames, TimeProvider clock)
    : IQueryHandler<GetDuplicateFlightsQuery, PagedResult<DuplicateFlightGroupDto>>,
      IQueryHandler<GetDuplicateFlightStationsQuery, IReadOnlyList<DuplicateFlightStationDto>>
{
    private async Task<Result<OperationsScopeContext>> ResolveAdministratorAsync(CancellationToken ct)
    {
        var resolved = await scope.ResolveAsync(ct);
        if (resolved.IsFailure)
            return resolved.Error;
        if (!resolved.Value.IsAdministrator || !user.HasPermission(OperationsPermissions.Flights.View))
            return Error.Forbidden("Only system administrators can review possible duplicates.", "Operations.Flight.DuplicateReviewForbidden");
        return resolved;
    }

    public async Task<Result<IReadOnlyList<DuplicateFlightStationDto>>> Handle(GetDuplicateFlightStationsQuery request, CancellationToken ct)
    {
        var resolved = await ResolveAdministratorAsync(ct);
        if (resolved.IsFailure)
            return resolved.Error;

        var stations = await db.Flights.AsNoTracking().Where(f => f.IsFlight)
            .Select(f => new { f.Station.StationId, f.Station.IataCode, f.Station.Name, f.CreatedAtUtc, f.Id })
            .GroupBy(f => f.StationId)
            .Select(group => group.OrderByDescending(f => f.CreatedAtUtc).ThenBy(f => f.Id).First())
            .ToArrayAsync(ct);
        return stations.OrderBy(s => s.IataCode, StringComparer.OrdinalIgnoreCase).ThenBy(s => s.StationId)
            .Select(s => new DuplicateFlightStationDto(s.StationId, s.IataCode, s.Name)).ToArray();
    }

    public async Task<Result<PagedResult<DuplicateFlightGroupDto>>> Handle(GetDuplicateFlightsQuery request, CancellationToken ct)
    {
        var resolved = await ResolveAdministratorAsync(ct);
        if (resolved.IsFailure)
            return resolved.Error;

        if (request.ExactSta && request.NearbySta)
            return Error.Validation("Choose either exact or nearby arrivals.", "Operations.Flight.DuplicateFilterInvalid");

        var paging = PageRequest.From(request.Page, request.PageSize);
        var term = SearchFilter.Term(request.Search);
        var filter = new DuplicateFlightFilter(request.StationId, request.ExactSta, request.NearbySta, term,
            term is null ? null : FlightListQuery.CompactFlightSearchTerm(term),
            term is null ? null : FlightListQuery.ParseFlightIdSearchTerm(term));
        var page = await duplicates.ReadAsync(paging, filter, ct);
        if (page.Items.Count == 0)
            return paging.Empty<DuplicateFlightGroupDto>(page.TotalCount);

        var ids = page.Items.SelectMany(group => group).Select(key => key.Id).ToArray();
        var flights = db.Flights.AsNoTracking();
        var matches = FlightListQuery.MatchReportFilters(flights.Where(f => EF.Parameter(ids).Contains(f.Id)),
            FlightListType.All, null, clock.GetUtcNow(), null, null);
        var rows = await new FlightListRows(logos, masterData, user, userNames)
            .ReadAsync(flights, matches, resolved.Value, workOrdersOnly: false, ct);
        if (rows.IsFailure)
            return rows.Error;

        // A change between grouping and loading the register rows could otherwise
        // present a new schedule and deletion version under an obsolete match.
        var byId = rows.Value.ToDictionary(row => row.Id);
        var groups = new List<DuplicateFlightGroupDto>();
        foreach (var group in page.Items)
        {
            var members = new List<FlightListItemDto>(group.Length);
            foreach (var key in group)
            {
                if (!byId.TryGetValue(key.Id, out var row) || row.RowVersion != Convert.ToBase64String(key.RowVersion))
                    return ConcurrencyErrors.Stale;
                members.Add(row);
            }
            groups.Add(new DuplicateFlightGroupDto(members));
        }
        return paging.ToResult(groups, page.TotalCount);
    }
}
