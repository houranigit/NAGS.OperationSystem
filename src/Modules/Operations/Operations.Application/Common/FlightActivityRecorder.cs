using MasterData.Contracts.Seeding;
using Microsoft.EntityFrameworkCore;
using Operations.Application.Abstractions;
using Operations.Application.Authorization;
using Operations.Domain.Flights;

namespace Operations.Application.Common;

/// <summary>Stages account history with the work mutation; the caller owns its single SaveChanges.</summary>
public static class FlightActivityRecorder
{
    public static Task TouchAsync(IOperationsDbContext db, Flight flight, MobileFlightScopeContext actor,
        DateTimeOffset occurredAtUtc, CancellationToken cancellationToken, bool recordSearch = true)
    {
        var usedSearch = recordSearch && flight.OperationType.OperationTypeId != WellKnownMasterDataIds.AdHocOperationType &&
            !flight.IsPerLanding && !flight.AssignedEmployees.Any(item => item.Employee.StaffMemberId == actor.StaffMemberId);
        return TouchAsync(db, actor.UserId, flight.Id, occurredAtUtc, cancellationToken, usedSearch);
    }

    internal static async Task TouchAsync(IOperationsDbContext db, Guid userId, Guid flightId,
        DateTimeOffset occurredAtUtc, CancellationToken cancellationToken, bool usedSearch = false)
    {
        var activity = db.FlightUserActivities.Local.SingleOrDefault(item => item.UserId == userId && item.FlightId == flightId)
            ?? await db.FlightUserActivities.SingleOrDefaultAsync(item => item.UserId == userId && item.FlightId == flightId, cancellationToken);
        if (activity is null)
            db.FlightUserActivities.Add(FlightUserActivity.Create(userId, flightId, occurredAtUtc, usedSearch));
        else activity.Touch(occurredAtUtc, usedSearch);
    }
}
