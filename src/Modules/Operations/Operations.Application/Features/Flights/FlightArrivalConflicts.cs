using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Domain.Results;
using MasterData.Contracts.Seeding;
using Microsoft.EntityFrameworkCore;
using Operations.Application.Abstractions;
using Operations.Application.Authorization;
using Operations.Domain.Authorization;
using Operations.Domain.Flights;

namespace Operations.Application.Features.Flights;

internal static class FlightArrivalConflicts
{
    internal const string Message = "A flight already exists for this customer, station and scheduled arrival time.";
    internal sealed record Link(Guid Id, string Number, bool DiscoveryOnly, string Category);

    internal static async Task<Error?> CheckAsync(IOperationsDbContext db, Guid stationId, Guid customerId,
        DateTimeOffset[] arrivals, Guid? excludeId, OperationsScopeContext? scope, IUserContext? user,
        DateTimeOffset now, bool mobile, CancellationToken ct)
    {
        var matches = await db.Flights.AsNoTracking()
            .Where(f => f.IsFlight && f.Id != excludeId && f.Station.StationId == stationId &&
                f.Customer.CustomerId == customerId && f.Schedule.Sta.HasValue && arrivals.Contains(f.Schedule.Sta.Value))
            .OrderBy(f => f.Schedule.Sta).ThenBy(f => f.CreatedAtUtc).ThenBy(f => f.Id)
            .Select(f => f.Id).ToArrayAsync(ct);
        if (matches.Length == 0)
            return null;

        var links = await VisibleLinksAsync(db, matches, scope, user, now, mobile, ct);
        var link = matches.Select(id => links.GetValueOrDefault(id)).FirstOrDefault(item => item is not null);
        return Error.Conflict(Message, "Operations.Flight.DuplicateArrival", link is null ? null :
            new Dictionary<string, object?>
            {
                ["existingFlightId"] = link.Id,
                ["existingFlightNumber"] = link.Number,
                ["existingFlightIsDiscoveryOnly"] = link.DiscoveryOnly,
                ["existingFlightCategory"] = link.Category
            });
    }

    // Check all persisted flights for collisions, but only return a link within the user's read scope.
    internal static async Task<Dictionary<Guid, Link>> VisibleLinksAsync(IOperationsDbContext db, Guid[] ids,
        OperationsScopeContext? scope, IUserContext? user, DateTimeOffset now, bool mobile, CancellationToken ct)
    {
        if (ids.Length == 0 || scope is null || user?.HasPermission(OperationsPermissions.Flights.View) != true)
            return [];

        var flights = db.Flights.AsNoTracking().Where(f => ids.Contains(f.Id));
        var visible = mobile && scope.StationId is { } stationId
            ? MobileFlightQuery.ApplyStationVisibility(flights, stationId, now)
            : FlightSearchPolicy.ApplyPortalScope(flights, scope, now);
        var planningIds = FlightListQuery.ApplyPortalVisibility(flights, scope).Select(f => f.Id);
        return await visible.Select(f => new Link(f.Id, f.FlightNumber!.Value, !planningIds.Contains(f.Id),
            f.OperationType!.OperationTypeId == WellKnownMasterDataIds.AdHocOperationType ? "AdHoc" :
            f.PlannedServices.Any(s => s.Service.ServiceId == WellKnownMasterDataIds.AircraftPerLandingService) ? "PerLanding" :
            f.AssignedEmployees.Any(e => e.Employee.StaffMemberId == scope.StaffMemberId) ? "MyFlights" : "Search"))
            .ToDictionaryAsync(item => item.Id, ct);
    }
}
