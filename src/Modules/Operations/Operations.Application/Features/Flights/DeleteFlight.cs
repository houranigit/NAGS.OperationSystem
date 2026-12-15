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
using Operations.Application.Contracts;
using Operations.Domain.Authorization;
using Operations.Domain.Flights;

namespace Operations.Application.Features.Flights;

public sealed record DeleteFlightCommand(Guid FlightId, byte[] RowVersion) : ICommand;
public sealed record BulkDeleteFlightsCommand(IReadOnlyList<FlightDeletionTarget> Flights) : ICommand;

internal static class FlightDeletionAccess
{
    // Mobile and Work Orders can show flights outside the caller's planning scope.
    internal static bool CanDelete(OperationsScopeContext? scope, IUserContext? user, Flight flight) =>
        scope is not null && user is not null && scope.CanAccessFlight(flight) &&
        CanDelete(scope, user, flight.CreatedByUserId, flight.HasBeenEditedByAnotherUser, flight.HasOperationalRecords());

    internal static bool CanDelete(OperationsScopeContext scope, IUserContext user, Guid createdByUserId,
        bool? hasBeenEditedByAnotherUser, bool hasOperationalRecords) =>
        CanBulkDelete(scope, user) ||
        (scope.UserType == UserType.StationStaff && user.UserId == createdByUserId &&
            hasBeenEditedByAnotherUser == false && !hasOperationalRecords && CanView(user));

    internal static bool CanBulkDelete(OperationsScopeContext scope, IUserContext user) =>
        CanView(user) && (scope.IsAdministrator ||
            scope.UserType == UserType.StationStaff && user.HasPermission(OperationsPermissions.Flights.Delete));

    private static bool CanView(IUserContext user) =>
        user.IsAuthenticated && user.UserId is { } id && id != Guid.Empty && user.HasPermission(OperationsPermissions.Flights.View);
}

public sealed class DeleteFlightCommandHandler(IOperationsDbContext db, IOperationsScope scope, IUserContext user,
    IAuditContext audit, IFileStorage storage, IMobileSyncBroadcaster mobileSync, TimeProvider clock)
    : ICommandHandler<DeleteFlightCommand>, ICommandHandler<BulkDeleteFlightsCommand>
{
    public Task<Result> Handle(DeleteFlightCommand request, CancellationToken cancellationToken) =>
        DeleteAsync([new(request.FlightId, request.RowVersion)], bulk: false, cancellationToken);

    public Task<Result> Handle(BulkDeleteFlightsCommand request, CancellationToken cancellationToken) =>
        DeleteAsync(request.Flights, bulk: true, cancellationToken);

    private async Task<Result> DeleteAsync(IReadOnlyList<FlightDeletionTarget> selected, bool bulk, CancellationToken cancellationToken)
    {
        if (selected is not { Count: > 0 })
            return Error.Validation("Select at least one flight to delete.", "Operations.Flight.SelectionRequired");

        var versions = new Dictionary<Guid, byte[]>();
        foreach (var item in selected)
        {
            if (item is null || item.FlightId == Guid.Empty || !versions.TryAdd(item.FlightId, item.RowVersion))
                return Error.Validation("Select each flight only once.", "Operations.Flight.InvalidSelection");
            if (item.RowVersion is not { Length: 8 })
                return bulk
                    ? Error.Validation("Reload the flights to get their current versions.", "General.PreconditionRequired")
                    : ConcurrencyErrors.PreconditionRequired;
        }
        if (!user.HasPermission(OperationsPermissions.Flights.View))
            return Forbidden();

        var access = await scope.ResolveForWriteAsync(cancellationToken);
        if (access.IsFailure)
            return access.Error;
        // Even a one-row bulk request requires unrestricted deletion rights within the planning scope.
        if (bulk && !FlightDeletionAccess.CanBulkDelete(access.Value, user))
            return Forbidden();

        var ids = versions.Keys.ToArray();
        var visibleFlights = FlightListQuery.ApplyPortalVisibility(db.Flights, access.Value);
        var flights = await FlightServiceWrites.Load(visibleFlights.Where(f => EF.Parameter(ids).Contains(f.Id)))
            .ToListAsync(cancellationToken);
        if (flights.Count != ids.Length)
            return Error.NotFound("Flight not found.", "Operations.Flight.NotFound");
        if (!bulk && !FlightDeletionAccess.CanDelete(access.Value, user, flights[0]))
            return Forbidden();
        if (flights.Any(f => !f.RowVersion.SequenceEqual(versions[f.Id])))
            return ConcurrencyErrors.Stale;

        var storageKeys = new List<string>();
        foreach (var flight in flights)
        {
            var keys = FlightServiceFiles.WorkOrderStorageKeys(flight);
            if (keys.Length > 0)
            {
                storageKeys.AddRange(keys);
                db.Enqueue(new FlightFileCleanupRequested { StorageKeys = keys, OccurredOnUtc = clock.GetUtcNow() });
            }
            db.EnqueueAudit(audit, "operations", "Flight", flight.Id, "Flight", flight.Id, AuditActions.Deleted,
            [
                new AuditFieldChange("FlightNumber", flight.FlightNumber?.Value, null),
                new AuditFieldChange("StationIataCode", flight.Station.IataCode, null),
                new AuditFieldChange("ScheduledArrivalUtc", flight.Schedule.Sta?.ToString("O", CultureInfo.InvariantCulture), null),
                new AuditFieldChange("ScheduledDepartureUtc", flight.Schedule.Std?.ToString("O", CultureInfo.InvariantCulture), null),
                new AuditFieldChange("ApprovalNumber", flight.ApprovalNumber, null)
            ]);
            db.SetOriginalRowVersion(flight, versions[flight.Id]);
            db.RemoveFlight(flight);
        }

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
