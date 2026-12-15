using System.Globalization;
using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Auditing;
using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Application.Mobile;
using BuildingBlocks.Application.Persistence;
using BuildingBlocks.Contracts.Auditing;
using BuildingBlocks.Contracts.Authorization;
using BuildingBlocks.Domain.Results;
using Microsoft.EntityFrameworkCore;
using Operations.Application.Abstractions;
using Operations.Application.Authorization;
using Operations.Domain.Authorization;
using Operations.Domain.Flights;

namespace Operations.Application.Features.Flights;

public sealed record DeleteFlightCommand(Guid FlightId, byte[] RowVersion) : ICommand;

internal static class FlightDeletionAccess
{
    // Mobile and Work Orders can show flights outside the caller's planning scope.
    internal static bool CanDelete(OperationsScopeContext? scope, IUserContext? user, Flight flight) =>
        scope is not null && user is not null && scope.CanAccessFlight(flight) &&
        CanDelete(scope, user, flight.CreatedByUserId, flight.HasBeenEditedByAnotherUser, flight.HasOperationalRecords());

    internal static bool CanDelete(OperationsScopeContext scope, IUserContext user, Guid createdByUserId,
        bool? hasBeenEditedByAnotherUser, bool hasOperationalRecords) =>
        user.IsAuthenticated && user.UserId is { } userId && userId != Guid.Empty &&
        user.HasPermission(OperationsPermissions.Flights.View) &&
        (scope.IsAdministrator || (scope.UserType == UserType.StationStaff &&
            (user.HasPermission(OperationsPermissions.Flights.Delete) ||
                (userId == createdByUserId && hasBeenEditedByAnotherUser == false && !hasOperationalRecords))));
}

public sealed class DeleteFlightCommandHandler(IOperationsDbContext db, IOperationsScope scope, IUserContext user,
    IAuditContext audit, IFileStorage storage, IMobileSyncBroadcaster mobileSync, TimeProvider clock)
    : ICommandHandler<DeleteFlightCommand>
{
    public async Task<Result> Handle(DeleteFlightCommand request, CancellationToken cancellationToken)
    {
        if (request.RowVersion is not { Length: 8 })
            return ConcurrencyErrors.PreconditionRequired;
        if (!user.HasPermission(OperationsPermissions.Flights.View))
            return Forbidden();

        var access = await scope.ResolveForWriteAsync(cancellationToken);
        if (access.IsFailure)
            return access.Error;

        var visibleFlights = FlightListQuery.ApplyPortalVisibility(db.Flights, access.Value);
        var flight = await FlightServiceWrites.Load(visibleFlights)
            .SingleOrDefaultAsync(item => item.Id == request.FlightId, cancellationToken);
        if (flight is null)
            return Error.NotFound("Flight not found.", "Operations.Flight.NotFound");
        if (!FlightDeletionAccess.CanDelete(access.Value, user, flight.CreatedByUserId,
                flight.HasBeenEditedByAnotherUser, flight.HasOperationalRecords()))
            return Forbidden();
        if (!flight.RowVersion.SequenceEqual(request.RowVersion))
            return ConcurrencyErrors.Stale;

        var storageKeys = FlightServiceFiles.WorkOrderStorageKeys(flight);
        if (storageKeys.Length > 0)
            db.Enqueue(new FlightFileCleanupRequested { StorageKeys = storageKeys, OccurredOnUtc = clock.GetUtcNow() });
        db.EnqueueAudit(audit, "operations", "Flight", flight.Id, "Flight", flight.Id, AuditActions.Deleted,
        [
            new AuditFieldChange("FlightNumber", flight.FlightNumber?.Value, null),
            new AuditFieldChange("StationIataCode", flight.Station.IataCode, null),
            new AuditFieldChange("ScheduledArrivalUtc", flight.Schedule.Sta?.ToString("O", CultureInfo.InvariantCulture), null),
            new AuditFieldChange("ScheduledDepartureUtc", flight.Schedule.Std?.ToString("O", CultureInfo.InvariantCulture), null),
            new AuditFieldChange("ApprovalNumber", flight.ApprovalNumber, null)
        ]);
        db.SetOriginalRowVersion(flight, request.RowVersion);
        db.RemoveFlight(flight);

        try
        {
            await db.SaveChangesAsync(cancellationToken);
        }
        catch (DbUpdateConcurrencyException)
        {
            return ConcurrencyErrors.Stale;
        }

        FlightServiceWrites.Notify(mobileSync, clock);
        await FlightServiceFiles.DeleteUnreferencedAsync(db, storage, storageKeys);
        return Result.Success();
    }

    private static Error Forbidden() =>
        Error.Forbidden("You do not have permission to delete this flight.", "Operations.Flight.DeleteForbidden");
}
