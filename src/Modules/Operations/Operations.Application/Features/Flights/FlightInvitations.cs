using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Auditing;
using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Application.Mobile;
using BuildingBlocks.Application.Persistence;
using BuildingBlocks.Domain.Results;
using FluentValidation;
using MasterData.Contracts.Readers;
using Microsoft.EntityFrameworkCore;
using Operations.Application.Abstractions;
using Operations.Application.Authorization;
using Operations.Application.Common;
using Operations.Application.Contracts;
using Operations.Contracts;
using Operations.Domain.Flights;

namespace Operations.Application.Features.Flights;

public sealed record GetFlightInvitationOptionsQuery(Guid FlightId, bool MobileOnly = false) : IQuery<IReadOnlyList<AssignedEmployeeDto>>;

public sealed class GetFlightInvitationOptionsQueryHandler(
    IOperationsDbContext db,
    IOperationsScope scope,
    IMasterDataReader masterData,
    IMobileFlightScope mobileScope,
    TimeProvider? timeProvider = null)
    : IQueryHandler<GetFlightInvitationOptionsQuery, IReadOnlyList<AssignedEmployeeDto>>
{
    public async Task<Result<IReadOnlyList<AssignedEmployeeDto>>> Handle(
        GetFlightInvitationOptionsQuery request,
        CancellationToken cancellationToken)
    {
        var loaded = await FlightInvitationAccess.LoadAsync(db.Flights.AsNoTracking(), request.FlightId,
            request.MobileOnly, scope, mobileScope, timeProvider ?? TimeProvider.System, cancellationToken);
        if (loaded.IsFailure) return loaded.Error;
        var flight = loaded.Value;
        var assigned = flight.AssignedEmployees.Select(employee => employee.Employee.StaffMemberId).ToHashSet();
        var staff = await masterData.GetActiveStaffMembersForStationAsync(flight.Station.StationId, cancellationToken);
        return staff
            .Where(member => member.IsActive && member.StationId == flight.Station.StationId && !assigned.Contains(member.Id))
            .OrderBy(member => member.FullName)
            .Select(member => new AssignedEmployeeDto(member.Id, member.FullName, member.EmployeeId))
            .ToList();
    }
}

public sealed record InviteEmployeesToFlightCommand(
    Guid FlightId,
    IReadOnlyList<Guid> StaffMemberIds,
    byte[] RowVersion,
    bool MobileOnly = false) : ICommand;

public sealed class InviteEmployeesToFlightCommandValidator : AbstractValidator<InviteEmployeesToFlightCommand>
{
    public InviteEmployeesToFlightCommandValidator()
    {
        RuleFor(command => command.FlightId).NotEmpty();
        RuleFor(command => command.StaffMemberIds).NotEmpty();
        RuleFor(command => command.RowVersion).NotEmpty();
    }
}

public sealed class InviteEmployeesToFlightCommandHandler(
    IOperationsDbContext db,
    IOperationsScope scope,
    MasterDataResolver resolver,
    IUserContext user,
    IAuditContext auditContext,
    TimeProvider timeProvider,
    IMobileSyncBroadcaster mobileSync,
    IMobileFlightScope mobileScope) : ICommandHandler<InviteEmployeesToFlightCommand>
{
    public async Task<Result> Handle(InviteEmployeesToFlightCommand request, CancellationToken cancellationToken)
    {
        var loaded = await FlightInvitationAccess.LoadAsync(db.Flights, request.FlightId,
            request.MobileOnly, scope, mobileScope, timeProvider, cancellationToken);
        if (loaded.IsFailure) return loaded.Error;
        var flight = loaded.Value;
        var assigned = flight.AssignedEmployees.Select(employee => employee.Employee.StaffMemberId).ToHashSet();
        var requested = request.StaffMemberIds.Distinct().Where(id => !assigned.Contains(id)).ToList();
        if (requested.Count == 0)
            return Result.Success();

        var employees = await resolver.StaffMembersForStationAsync(requested, flight.Station.StationId, cancellationToken);
        if (employees.IsFailure)
            return employees.Error;

        var now = timeProvider.GetUtcNow();
        db.SetOriginalRowVersion(flight, request.RowVersion);
        var invite = flight.InviteEmployees(employees.Value, now);
        if (invite.IsFailure)
            return invite.Error;

        FlightAssignmentEvents.Enqueue(db, flight,
            employees.Value.Select(employee => employee.StaffMemberId), user, auditContext, now, FlightAssignmentSource.Invite);

        try
        {
            await db.SaveChangesAsync(cancellationToken);
            mobileSync.Enqueue(new MobileSyncChange(MobileSyncTables.Flights, MobileSyncOps.Refresh, null, MobileSyncAudience.AllStations, timeProvider.GetUtcNow()));
        }
        catch (DbUpdateConcurrencyException)
        {
            return ConcurrencyErrors.Stale;
        }

        return Result.Success();
    }
}

internal static class FlightInvitationAccess
{
    internal static async Task<Result<Flight>> LoadAsync(IQueryable<Flight> query, Guid flightId, bool mobileOnly,
        IOperationsScope scope, IMobileFlightScope mobileScope, TimeProvider clock, CancellationToken cancellationToken)
    {
        if (mobileOnly)
        {
            var mobile = await mobileScope.ResolveAsync(cancellationToken);
            if (mobile.IsFailure)
                return mobile.Error;
            query = MobileFlightQuery.ApplyReadScope(query, mobile.Value).Where(f => f.IsFlight);
        }

        var flight = await query
            .Include(flight => flight.PlannedServices)
            .Include(flight => flight.AssignedEmployees)
            .FirstOrDefaultAsync(flight => flight.Id == flightId, cancellationToken);
        if (flight is null)
            return Error.NotFound("Flight not found.", "Operations.Flight.NotFound");

        if (!mobileOnly)
        {
            var resolvedScope = await scope.ResolveForWriteAsync(cancellationToken);
            if (resolvedScope.IsFailure)
                return resolvedScope.Error;
            var access = resolvedScope.Value.EnsureFlightAccess(flight);
            if (access.IsFailure && !await FlightSearchPolicy.ApplyPortalScope(query, resolvedScope.Value, clock.GetUtcNow())
                    .AnyAsync(f => f.Id == flightId, cancellationToken))
                return access.Error;
        }
        if (flight.IsFlight && flight.IsAdHoc)
            return FlightAssignmentGuard.AdHocError();
        if (flight.IsFlight && flight.IsPerLanding)
            return FlightAssignmentGuard.PerLandingError();

        return flight;
    }
}
