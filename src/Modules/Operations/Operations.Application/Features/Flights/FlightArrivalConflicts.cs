using System.Security.Cryptography;
using System.Text.Json;
using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Domain.Results;
using MasterData.Contracts.Seeding;
using Microsoft.EntityFrameworkCore;
using Operations.Application.Abstractions;
using Operations.Application.Authorization;
using Operations.Domain.Authorization;
using Operations.Domain.Flights;
using Operations.Domain.ValueObjects;

namespace Operations.Application.Features.Flights;

public static class FlightArrivalWarning
{
    public const int WindowMinutes = 30;
    public const string Code = "Operations.Flight.NearbyArrival";
    public const string Message = "Another flight for this customer at this station is scheduled to arrive within 30 minutes of this arrival.";
}

internal static class FlightArrivalConflicts
{
    private const long WindowTicks = FlightArrivalWarning.WindowMinutes * TimeSpan.TicksPerMinute;
    internal const string Message = "A flight already exists for this customer, station and scheduled arrival time.";
    internal sealed record Link(Guid Id, string Number, bool DiscoveryOnly, string Category);

    internal static async Task<Error?> CheckAsync(IOperationsDbContext db, Guid stationId, Guid customerId,
        DateTimeOffset[] arrivals, Guid? excludeId, OperationsScopeContext? scope, IUserContext? user,
        DateTimeOffset now, bool mobile, string? arrivalWarningConfirmation, CancellationToken ct)
    {
        var times = arrivals.Select(a => a.UtcTicks).Order().ToArray();
        var start = new DateTimeOffset(Math.Max(DateTimeOffset.MinValue.Ticks, times[0] - WindowTicks), TimeSpan.Zero);
        var end = new DateTimeOffset(Math.Min(DateTimeOffset.MaxValue.Ticks, times[^1] + WindowTicks), TimeSpan.Zero);
        var candidates = await db.Flights.AsNoTracking()
            .Where(f => f.IsFlight && f.Id != excludeId && f.Station.StationId == stationId &&
                f.Customer.CustomerId == customerId && f.Schedule.Sta >= start && f.Schedule.Sta <= end)
            .OrderBy(f => f.Schedule.Sta).ThenBy(f => f.CreatedAtUtc).ThenBy(f => f.Id)
            .Select(f => new { f.Id, Arrival = f.Schedule.Sta!.Value }).ToArrayAsync(ct);

        // Recurring schedules can skip dates. Compare each candidate with the closest requested instant.
        var matches = candidates
            .Select(f => new { f.Id, f.Arrival.UtcTicks, Distance = NearestDistance(times, f.Arrival.UtcTicks) })
            .Where(f => f.Distance <= WindowTicks)
            .OrderBy(f => f.Distance).ToArray();
        if (matches.Length == 0)
            return null;

        var exact = matches[0].Distance == 0;
        var extensions = new Dictionary<string, object?>();
        if (!exact)
        {
            // Recheck on every write. A changed arrival or a newly added neighbour needs a new decision.
            var confirmation = Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(
                new { stationId, customerId, times, matches })));
            if (arrivalWarningConfirmation == confirmation)
                return null;
            extensions["arrivalWarningConfirmation"] = confirmation;
        }

        var ids = matches.Where(m => !exact || m.Distance == 0).Select(m => m.Id).ToArray();
        var links = await VisibleLinksAsync(db, ids, scope, user, now, mobile, ct);
        var link = ids.Select(id => links.GetValueOrDefault(id)).FirstOrDefault(item => item is not null);
        if (link is not null)
        {
            extensions["existingFlightId"] = link.Id;
            extensions["existingFlightNumber"] = link.Number;
            extensions["existingFlightIsDiscoveryOnly"] = link.DiscoveryOnly;
            extensions["existingFlightCategory"] = link.Category;
        }
        if (exact)
            return Error.Conflict(Message, "Operations.Flight.DuplicateArrival", extensions);

        var warning = matches.Length == 1 ? FlightArrivalWarning.Message :
            "Several flights for this customer at this station are scheduled within 30 minutes of the proposed arrival times.";
        return Error.Conflict(warning, FlightArrivalWarning.Code, extensions);
    }

    private static long NearestDistance(long[] times, long arrival)
    {
        var index = Array.BinarySearch(times, arrival);
        if (index >= 0) return 0;
        var next = ~index;
        if (next == 0) return times[0] - arrival;
        if (next == times.Length) return arrival - times[^1];
        return Math.Min(times[next] - arrival, arrival - times[next - 1]);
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
        return await visible.Select(f => new Link(f.Id,
            f.FlightNumber == null ? string.Empty : FlightNumber.Format(f.FlightNumber.CustomerCode,
                f.FlightNumber.ArrivalFlightNumber, f.FlightNumber.DepartureFlightNumber),
            !planningIds.Contains(f.Id),
            f.OperationType!.OperationTypeId == WellKnownMasterDataIds.AdHocOperationType ? "AdHoc" :
            f.PlannedServices.Any(s => s.Service.ServiceId == WellKnownMasterDataIds.AircraftPerLandingService) ? "PerLanding" :
            f.AssignedEmployees.Any(e => e.Employee.StaffMemberId == scope.StaffMemberId) ? "MyFlights" : "Search"))
            .ToDictionaryAsync(item => item.Id, ct);
    }
}
