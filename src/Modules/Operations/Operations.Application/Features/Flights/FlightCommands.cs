using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Auditing;
using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Application.Mobile;
using BuildingBlocks.Application.Persistence;
using BuildingBlocks.Domain.Results;
using FluentValidation;
using MasterData.Contracts.Seeding;
using Microsoft.EntityFrameworkCore;
using Operations.Application.Abstractions;
using Operations.Application.Authorization;
using Operations.Application.Common;
using Operations.Contracts;
using Operations.Domain.Authorization;
using Operations.Domain.Flights;
using Operations.Domain.ValueObjects;

namespace Operations.Application.Features.Flights;

// --- Schedule flight --------------------------------------------------------

public sealed record ScheduleFlightCommand(
    Guid CustomerId,
    Guid StationId,
    Guid OperationTypeId,
    string FlightNumber,
    DateTimeOffset ScheduledArrivalUtc,
    DateTimeOffset ScheduledDepartureUtc,
    Guid? AircraftTypeId,
    IReadOnlyList<Guid> PlannedServiceIds,
    IReadOnlyList<Guid> AssignedStaffMemberIds) : ICommand<Guid>;

public sealed class ScheduleFlightCommandValidator : AbstractValidator<ScheduleFlightCommand>
{
    public ScheduleFlightCommandValidator()
    {
        RuleFor(x => x.CustomerId).NotEmpty();
        RuleFor(x => x.StationId).NotEmpty();
        RuleFor(x => x.OperationTypeId).NotEmpty();
        RuleFor(x => x.FlightNumber).NotEmpty().MaximumLength(12);
        RuleFor(x => x.PlannedServiceIds).NotEmpty()
            .When(x => x.OperationTypeId != WellKnownMasterDataIds.AdHocOperationType);
    }
}

public sealed class ScheduleFlightCommandHandler(
    IOperationsDbContext db,
    IOperationsScope scope,
    MasterDataResolver resolver,
    IUserContext user,
    IAuditContext auditContext,
    TimeProvider timeProvider,
    IMobileSyncBroadcaster mobileSync) : ICommandHandler<ScheduleFlightCommand, Guid>
{
    public async Task<Result<Guid>> Handle(ScheduleFlightCommand request, CancellationToken cancellationToken)
    {
        if (request.AssignedStaffMemberIds is { Count: > 0 } &&
            !user.HasPermission(OperationsPermissions.Flights.Assign))
        {
            return Error.Forbidden(
                "Scheduling a flight with assigned staff requires flight assignment permission.",
                "Operations.Flight.AssignForbidden");
        }

        var scopeResult = await scope.ResolveForWriteAsync(cancellationToken);
        if (scopeResult.IsFailure)
            return scopeResult.Error;

        var stationCheck = scopeResult.Value.EnsureStation(request.StationId);
        if (stationCheck.IsFailure)
            return stationCheck.Error;

        if (request.OperationTypeId == WellKnownMasterDataIds.AdHocOperationType && request.AssignedStaffMemberIds.Count > 0)
            return FlightAssignmentGuard.AdHocError();

        var build = await FlightBuildHelpers.BuildAsync(resolver, request.CustomerId, request.StationId, request.OperationTypeId,
            request.AircraftTypeId, request.FlightNumber, request.ScheduledArrivalUtc, request.ScheduledDepartureUtc,
            request.PlannedServiceIds, cancellationToken);
        if (build.IsFailure)
            return build.Error;

        if (FlightAssignmentGuard.HasPerLandingAssignedStaff(build.Value.PlannedServices, request.AssignedStaffMemberIds))
            return FlightAssignmentGuard.PerLandingError();

        var employees = await resolver.StaffMembersForStationAsync(request.AssignedStaffMemberIds, request.StationId, cancellationToken);
        if (employees.IsFailure)
            return employees.Error;

        var now = timeProvider.GetUtcNow();
        var b = build.Value;
        var flight = Flight.ScheduleNew(b.Customer, b.Station, b.OperationType, b.FlightNumber, b.Schedule, b.AircraftType,
            b.PlannedServices, employees.Value,
            createdByUserId: user.UserId ?? Guid.Empty, now: now);
        if (flight.IsFailure)
            return flight.Error;

        db.Flights.Add(flight.Value);

        FlightAssignmentEvents.Enqueue(db, flight.Value,
            employees.Value.Select(employee => employee.StaffMemberId), user, auditContext, now);

        await db.SaveChangesAsync(cancellationToken);
        mobileSync.Enqueue(new MobileSyncChange(MobileSyncTables.Flights, MobileSyncOps.Refresh, null, MobileSyncAudience.AllStations, timeProvider.GetUtcNow()));
        return flight.Value.Id;
    }
}

// --- Schedule flights --------------------------------------------------------

/// <summary>Schedules station-local wall times; legacy Utc field names are retained for API compatibility.</summary>
public sealed record ScheduleFlightsCommand(
    Guid CustomerId,
    Guid StationId,
    Guid OperationTypeId,
    string FlightNumber,
    TimeOnly ScheduledArrivalTimeUtc,
    TimeOnly ScheduledDepartureTimeUtc,
    IReadOnlyList<DateOnly> SelectedDates,
    Guid? AircraftTypeId,
    IReadOnlyList<Guid> PlannedServiceIds,
    IReadOnlyList<Guid> AssignedStaffMemberIds,
    // Retained for older clients; the handler always resolves the station’s configured zone.
    string? TimeZoneId = null) : ICommand<IReadOnlyList<Guid>>;

public sealed class ScheduleFlightsCommandValidator : AbstractValidator<ScheduleFlightsCommand>
{
    public ScheduleFlightsCommandValidator()
    {
        RuleFor(x => x.CustomerId).NotEmpty();
        RuleFor(x => x.StationId).NotEmpty();
        RuleFor(x => x.OperationTypeId).NotEmpty();
        RuleFor(x => x.FlightNumber).NotEmpty().MaximumLength(12);
        RuleFor(x => x.PlannedServiceIds).NotEmpty()
            .When(x => x.OperationTypeId != WellKnownMasterDataIds.AdHocOperationType);
        RuleFor(x => x.SelectedDates).NotEmpty();
    }
}

public sealed class ScheduleFlightsCommandHandler(
    IOperationsDbContext db,
    IOperationsScope scope,
    MasterDataResolver resolver,
    IUserContext user,
    IAuditContext auditContext,
    TimeProvider timeProvider,
    IMobileSyncBroadcaster mobileSync) : ICommandHandler<ScheduleFlightsCommand, IReadOnlyList<Guid>>
{
    public async Task<Result<IReadOnlyList<Guid>>> Handle(ScheduleFlightsCommand request, CancellationToken cancellationToken)
    {
        if (request.AssignedStaffMemberIds is { Count: > 0 } &&
            !user.HasPermission(OperationsPermissions.Flights.Assign))
        {
            return Error.Forbidden(
                "Scheduling flights with assigned staff requires flight assignment permission.",
                "Operations.Flight.AssignForbidden");
        }

        var scopeResult = await scope.ResolveForWriteAsync(cancellationToken);
        if (scopeResult.IsFailure)
            return scopeResult.Error;

        var stationCheck = scopeResult.Value.EnsureStation(request.StationId);
        if (stationCheck.IsFailure)
            return stationCheck.Error;

        if (request.OperationTypeId == WellKnownMasterDataIds.AdHocOperationType && request.AssignedStaffMemberIds.Count > 0)
            return FlightAssignmentGuard.AdHocError();

        var selectedDates = request.SelectedDates
            .Distinct()
            .OrderBy(date => date)
            .ToList();
        if (selectedDates.Count == 0)
            return Error.Validation("At least one selected date is required.", "Operations.Flight.BatchDatesRequired");

        var stationTimeZone = await resolver.StationTimeZoneAsync(request.StationId, cancellationToken);
        if (stationTimeZone.IsFailure)
            return stationTimeZone.Error;
        var scheduleTimeZone = stationTimeZone.Value;

        var references = await FlightBuildHelpers.BuildReferencesAsync(resolver, request.CustomerId, request.StationId,
            request.OperationTypeId, request.AircraftTypeId, request.FlightNumber, request.PlannedServiceIds, cancellationToken);
        if (references.IsFailure)
            return references.Error;

        if (FlightAssignmentGuard.HasPerLandingAssignedStaff(references.Value.PlannedServices, request.AssignedStaffMemberIds))
            return FlightAssignmentGuard.PerLandingError();

        var employees = await resolver.StaffMembersForStationAsync(request.AssignedStaffMemberIds, request.StationId, cancellationToken);
        if (employees.IsFailure)
            return employees.Error;

        var now = timeProvider.GetUtcNow();
        var ids = new List<Guid>(selectedDates.Count);
        var flights = new List<Flight>(selectedDates.Count);

        foreach (var selectedDate in selectedDates)
        {
            var departureDate = request.ScheduledDepartureTimeUtc <= request.ScheduledArrivalTimeUtc
                ? selectedDate.AddDays(1)
                : selectedDate;
            if (!TryCombineUtc(selectedDate, request.ScheduledArrivalTimeUtc, scheduleTimeZone, out var sta, out var arrivalError))
            {
                return Error.Validation(
                    $"Flight on {selectedDate:yyyy-MM-dd}: STA {arrivalError}",
                    "Operations.Flight.BatchLocalTimeInvalid");
            }
            if (!TryCombineUtc(departureDate, request.ScheduledDepartureTimeUtc, scheduleTimeZone, out var std, out var departureError))
            {
                return Error.Validation(
                    $"Flight on {selectedDate:yyyy-MM-dd}: STD {departureError}",
                    "Operations.Flight.BatchLocalTimeInvalid");
            }

            var built = FlightBuildHelpers.BuildWithSchedule(references.Value, sta, std);
            if (built.IsFailure)
                return Error.Validation($"Flight on {selectedDate:yyyy-MM-dd}: {built.Error.Description}", "Operations.Flight.BatchItemInvalid");

            var b = built.Value;
            var flight = Flight.ScheduleNew(b.Customer, b.Station, b.OperationType, b.FlightNumber, b.Schedule, b.AircraftType,
                b.PlannedServices, FlightBuildHelpers.CopyStaffMembers(employees.Value),
                createdByUserId: user.UserId ?? Guid.Empty, now: now);
            if (flight.IsFailure)
                return Error.Validation($"Flight on {selectedDate:yyyy-MM-dd}: {flight.Error.Description}", "Operations.Flight.BatchItemInvalid");

            db.Flights.Add(flight.Value);
            flights.Add(flight.Value);
            ids.Add(flight.Value.Id);
        }

        if (flights.Count == 1)
        {
            FlightAssignmentEvents.Enqueue(db, flights[0],
                employees.Value.Select(employee => employee.StaffMemberId), user, auditContext, now);
        }
        else
        {
            foreach (var staffMemberId in employees.Value.Select(employee => employee.StaffMemberId).Distinct())
            {
                db.Enqueue(new FlightScheduleUpdated
                {
                    StaffMemberId = staffMemberId,
                    FlightCount = flights.Count,
                    UpdatedByUserId = user.UserId,
                    OccurredOnUtc = now
                });
            }
        }

        await db.SaveChangesAsync(cancellationToken);
        mobileSync.Enqueue(new MobileSyncChange(MobileSyncTables.Flights, MobileSyncOps.Refresh, null, MobileSyncAudience.AllStations, timeProvider.GetUtcNow()));
        return ids;
    }

    internal static bool TryCombineUtc(
        DateOnly date,
        TimeOnly time,
        TimeZoneInfo timeZone,
        out DateTimeOffset instant,
        out string error)
    {
        var local = date.ToDateTime(time, DateTimeKind.Unspecified);
        if (timeZone.IsInvalidTime(local))
        {
            instant = default;
            error = $"{local:HH:mm} does not exist in {timeZone.Id} because the clock moves forward.";
            return false;
        }
        if (timeZone.IsAmbiguousTime(local))
        {
            instant = default;
            error = $"{local:HH:mm} occurs twice in {timeZone.Id} because the clock moves back; choose a time outside the repeated hour.";
            return false;
        }

        instant = new DateTimeOffset(local, timeZone.GetUtcOffset(local)).ToUniversalTime();
        error = string.Empty;
        return true;
    }
}

// --- Update scheduled flight -----------------------------------------------

public sealed record UpdateScheduledFlightCommand(
    Guid Id,
    Guid CustomerId,
    Guid StationId,
    Guid OperationTypeId,
    DateTimeOffset ScheduledArrivalUtc,
    DateTimeOffset ScheduledDepartureUtc,
    Guid? AircraftTypeId,
    IReadOnlyList<Guid> PlannedServiceIds,
    byte[] RowVersion,
    IReadOnlyList<Guid>? AssignedStaffMemberIds = null) : ICommand;

public sealed class UpdateScheduledFlightCommandValidator : AbstractValidator<UpdateScheduledFlightCommand>
{
    public UpdateScheduledFlightCommandValidator()
    {
        RuleFor(x => x.Id).NotEmpty();
        RuleFor(x => x.RowVersion).NotEmpty();
    }
}

public sealed class UpdateScheduledFlightCommandHandler(
    IOperationsDbContext db,
    IOperationsScope scope,
    MasterDataResolver resolver,
    IUserContext user,
    IAuditContext auditContext,
    TimeProvider timeProvider,
    IMobileSyncBroadcaster mobileSync) : ICommandHandler<UpdateScheduledFlightCommand>
{
    public async Task<Result> Handle(UpdateScheduledFlightCommand request, CancellationToken cancellationToken)
    {
        var flight = await FlightScheduleWrites.Load(db.Flights)
            .FirstOrDefaultAsync(f => f.Id == request.Id, cancellationToken);
        if (flight is null)
            return Error.NotFound("Flight not found.", "Operations.Flight.NotFound");

        var scopeResult = await scope.ResolveForWriteAsync(cancellationToken);
        if (scopeResult.IsFailure)
            return scopeResult.Error;
        var accessCheck = scopeResult.Value.EnsureFlightAccess(flight);
        if (accessCheck.IsFailure)
            return accessCheck.Error;

        var schedulePermission = flight.EnsureScheduleAllowsEdit();
        if (schedulePermission.IsFailure)
            return schedulePermission.Error;

        var aircraft = await resolver.AircraftTypeAsync(request.AircraftTypeId, cancellationToken);
        if (aircraft.IsFailure)
            return aircraft.Error;

        var schedule = ScheduledTime.Create(request.ScheduledArrivalUtc, request.ScheduledDepartureUtc);
        if (schedule.IsFailure)
            return schedule.Error;

        var services = await resolver.ServicesAsync(request.PlannedServiceIds, cancellationToken);
        if (services.IsFailure)
            return services.Error;

        IReadOnlyList<StaffMemberSnapshot>? employees = null;
        var currentIds = flight.AssignedEmployees.Select(employee => employee.Employee.StaffMemberId).ToHashSet();
        if (request.AssignedStaffMemberIds is { } staffIds)
        {
            if (!currentIds.SetEquals(staffIds))
            {
                if (!user.HasPermission(OperationsPermissions.Flights.Assign))
                    return Error.Forbidden(
                        "Changing assigned staff requires flight assignment permission.",
                        "Operations.Flight.AssignForbidden");

                var resolved = await resolver.StaffMembersForStationAsync(staffIds, flight.Station.StationId, cancellationToken);
                if (resolved.IsFailure)
                    return resolved.Error;
                employees = resolved.Value;
            }
        }

        var scheduleChanged = flight.Schedule != schedule.Value;
        var planningChanged = scheduleChanged || flight.AircraftType != aircraft.Value
            || !flight.PlannedServices.Select(service => service.Service).OrderBy(service => service.ServiceId)
                .SequenceEqual(services.Value.OrderBy(service => service.ServiceId))
            || (employees is not null && !flight.AssignedEmployees.Select(employee => employee.Employee)
                .OrderBy(employee => employee.StaffMemberId)
                .SequenceEqual(employees.OrderBy(employee => employee.StaffMemberId)));
        var now = timeProvider.GetUtcNow();
        var update = flight.UpdatePlanning(schedule.Value, aircraft.Value, services.Value, employees, now);
        if (update.IsFailure)
            return update.Error;
        if (!planningChanged)
            db.SuppressFlightEditTrackingForSave(flight);

        if (employees is not null)
        {
            FlightAssignmentEvents.Enqueue(db, flight,
                employees.Select(employee => employee.StaffMemberId).Except(currentIds), user, auditContext, now);
        }

        if (scheduleChanged)
        {
            // New assignees receive their assignment alert; removed assignees have no new schedule.
            foreach (var staffId in flight.AssignedEmployees.Select(employee => employee.Employee.StaffMemberId)
                .Where(currentIds.Contains).Distinct())
            {
                db.Enqueue(new FlightScheduleUpdated
                {
                    StaffMemberId = staffId,
                    FlightCount = 1,
                    FlightId = flight.Id,
                    FlightNumber = flight.FlightNumber.Value,
                    UpdatedByUserId = user.UserId,
                    OccurredOnUtc = now
                });
            }
        }

        db.SetOriginalRowVersion(flight, request.RowVersion);
        try
        {
            await db.SaveChangesAsync(cancellationToken);
            if (planningChanged)
                mobileSync.Enqueue(new MobileSyncChange(MobileSyncTables.Flights, MobileSyncOps.Refresh, null, MobileSyncAudience.AllStations, timeProvider.GetUtcNow()));
        }
        catch (DbUpdateConcurrencyException)
        {
            return ConcurrencyErrors.Stale;
        }

        return Result.Success();
    }
}

// --- Change flight number ---------------------------------------------------

public sealed record ChangeFlightNumberCommand(Guid Id, string FlightNumber, byte[] RowVersion) : ICommand;

public sealed class ChangeFlightNumberCommandValidator : AbstractValidator<ChangeFlightNumberCommand>
{
    public ChangeFlightNumberCommandValidator()
    {
        RuleFor(x => x.Id).NotEmpty();
        RuleFor(x => x.FlightNumber).NotEmpty().MaximumLength(12);
        RuleFor(x => x.RowVersion).NotEmpty();
    }
}

public sealed class ChangeFlightNumberCommandHandler(
    IOperationsDbContext db,
    IOperationsScope scope,
    TimeProvider timeProvider,
    IMobileSyncBroadcaster mobileSync) : ICommandHandler<ChangeFlightNumberCommand>
{
    public async Task<Result> Handle(ChangeFlightNumberCommand request, CancellationToken cancellationToken)
    {
        var flight = await FlightScheduleWrites.Load(db.Flights)
            .FirstOrDefaultAsync(f => f.Id == request.Id, cancellationToken);
        if (flight is null)
            return Error.NotFound("Flight not found.", "Operations.Flight.NotFound");

        var scopeResult = await scope.ResolveForWriteAsync(cancellationToken);
        if (scopeResult.IsFailure)
            return scopeResult.Error;
        var accessCheck = scopeResult.Value.EnsureFlightAccess(flight);
        if (accessCheck.IsFailure)
            return accessCheck.Error;

        var schedulePermission = flight.EnsureScheduleAllowsEdit();
        if (schedulePermission.IsFailure)
            return schedulePermission.Error;

        var number = FlightNumber.Create(request.FlightNumber, flight.Customer.IataCode);
        if (number.IsFailure)
            return number.Error;

        var numberChanged = flight.FlightNumber != number.Value;
        var change = flight.ChangeFlightNumber(number.Value, timeProvider.GetUtcNow());
        if (change.IsFailure)
            return change.Error;

        db.SetOriginalRowVersion(flight, request.RowVersion);
        try
        {
            await db.SaveChangesAsync(cancellationToken);
            if (numberChanged)
                mobileSync.Enqueue(new MobileSyncChange(MobileSyncTables.Flights, MobileSyncOps.Refresh, null, MobileSyncAudience.AllStations, timeProvider.GetUtcNow()));
        }
        catch (DbUpdateConcurrencyException)
        {
            return ConcurrencyErrors.Stale;
        }

        return Result.Success();
    }
}

internal static class FlightScheduleWrites
{
    internal static IQueryable<Flight> Load(IQueryable<Flight> query) => query.AsSplitQuery()
        .Include(flight => flight.PlannedServices)
        .Include(flight => flight.AssignedEmployees)
        .Include(flight => flight.ArrivalSubmissions)
        .Include(flight => flight.DepartureSubmissions)
        .Include(flight => flight.CancellationSubmissions)
        .Include(flight => flight.ServiceRecords)
        .Include(flight => flight.TaskRecords)
        .Include(flight => flight.ReturnToRamps);
}

// --- Assign employees -------------------------------------------------------

public sealed record AssignEmployeesCommand(Guid FlightId, IReadOnlyList<Guid> StaffMemberIds, byte[] RowVersion) : ICommand;

public sealed class AssignEmployeesCommandValidator : AbstractValidator<AssignEmployeesCommand>
{
    public AssignEmployeesCommandValidator()
    {
        RuleFor(x => x.FlightId).NotEmpty();
        RuleFor(x => x.StaffMemberIds).NotNull();
        RuleFor(x => x.RowVersion).NotEmpty();
    }
}

public sealed class AssignEmployeesCommandHandler(
    IOperationsDbContext db,
    IOperationsScope scope,
    MasterDataResolver resolver,
    IUserContext user,
    IAuditContext auditContext,
    TimeProvider timeProvider,
    IMobileSyncBroadcaster mobileSync) : ICommandHandler<AssignEmployeesCommand>
{
    public async Task<Result> Handle(AssignEmployeesCommand request, CancellationToken cancellationToken)
    {
        var flight = await db.Flights
            .Include(f => f.AssignedEmployees)
            .Include(f => f.PlannedServices)
            .FirstOrDefaultAsync(f => f.Id == request.FlightId, cancellationToken);
        if (flight is null)
            return Error.NotFound("Flight not found.", "Operations.Flight.NotFound");

        var scopeResult = await scope.ResolveForWriteAsync(cancellationToken);
        if (scopeResult.IsFailure)
            return scopeResult.Error;
        var accessCheck = scopeResult.Value.EnsureFlightAccess(flight);
        if (accessCheck.IsFailure)
            return accessCheck.Error;

        var approval = flight.EnsureApprovalAllowsEdit();
        if (approval.IsFailure)
            return approval.Error;

        if (flight.OperationType.OperationTypeId == WellKnownMasterDataIds.AdHocOperationType && request.StaffMemberIds.Count > 0)
            return FlightAssignmentGuard.AdHocError();
        if (flight.IsPerLanding)
            return FlightAssignmentGuard.PerLandingError();

        var current = flight.AssignedEmployees.Select(employee => employee.Employee)
            .ToDictionary(employee => employee.StaffMemberId);
        var selectedIds = request.StaffMemberIds.ToHashSet();
        var added = await resolver.StaffMembersForStationAsync(
            selectedIds.Except(current.Keys).ToArray(), flight.Station.StationId, cancellationToken);
        if (added.IsFailure)
            return added.Error;

        var employees = current.Values.Where(employee => selectedIds.Contains(employee.StaffMemberId))
            .Select(employee => new StaffMemberSnapshot(employee.StaffMemberId, employee.FullName, employee.EmployeeId))
            .Concat(added.Value).ToList();
        var rosterChanged = !selectedIds.SetEquals(current.Keys);
        var now = timeProvider.GetUtcNow();

        db.SetOriginalRowVersion(flight, request.RowVersion);
        var assign = flight.ReplaceAssignedEmployees(employees, now);
        if (assign.IsFailure)
            return assign.Error;
        if (!rosterChanged)
            db.SuppressFlightEditTrackingForSave(flight);

        FlightAssignmentEvents.Enqueue(db, flight,
            added.Value.Select(employee => employee.StaffMemberId), user, auditContext, now);

        try
        {
            await db.SaveChangesAsync(cancellationToken);
            if (rosterChanged)
                mobileSync.Enqueue(new MobileSyncChange(MobileSyncTables.Flights, MobileSyncOps.Refresh, null, MobileSyncAudience.AllStations, timeProvider.GetUtcNow()));
        }
        catch (DbUpdateConcurrencyException)
        {
            return ConcurrencyErrors.Stale;
        }

        return Result.Success();
    }
}

internal static class FlightAssignmentGuard
{
    public static bool HasPerLandingAssignedStaff(
        IReadOnlyList<ServiceSnapshot> plannedServices,
        IReadOnlyCollection<Guid> assignedStaffMemberIds) =>
        assignedStaffMemberIds.Count > 0 &&
        plannedServices.Any(service => PerLandingPolicy.IsAircraftPerLanding(service.ServiceId));

    public static Error AdHocError() =>
        Error.Validation("AdHoc flights do not have assigned employees.", "Operations.AdHoc.AssignmentsNotAllowed");

    public static Error PerLandingError() =>
        BuildingBlocks.Domain.Results.Error.Validation(
            "Per Landing flights cannot have assigned staff because they are available station-wide.",
            "Operations.PerLanding.AssignmentNotAllowed");
}
