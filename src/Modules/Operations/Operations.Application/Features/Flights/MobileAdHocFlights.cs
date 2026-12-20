using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Application.Mobile;
using BuildingBlocks.Application.Persistence;
using BuildingBlocks.Contracts.Authorization;
using BuildingBlocks.Domain.Results;
using Identity.Contracts;
using MasterData.Contracts.Readers;
using MasterData.Contracts.Seeding;
using Microsoft.EntityFrameworkCore;
using Operations.Application.Abstractions;
using Operations.Application.Authorization;
using Operations.Application.Common;
using Operations.Application.Contracts;
using Operations.Domain.Authorization;
using Operations.Domain.Flights;
using Operations.Domain.ValueObjects;

namespace Operations.Application.Features.Flights;

public sealed record GetMobileAdHocFlightContextQuery : IQuery<MobileAdHocFlightContextDto>;
public sealed record CheckMobileAdHocArrivalQuery(Guid FlightId, SaveMobileAdHocFlightDetailsRequest Input) : IQuery<bool>;
public sealed record CreateMobileAdHocFlightCommand(Guid FlightId, SaveMobileAdHocFlightDetailsRequest Input, bool Portal = false) : ICommand<FlightDetailDto>;
public sealed record CreatePortalAdHocFlightCommand(Guid FlightId, CreatePortalAdHocFlightRequest Input) : ICommand<CreatedAdHocFlightDto>;
public sealed record UpdateMobileAdHocFlightDetailsCommand(Guid FlightId, SaveMobileAdHocFlightDetailsRequest Input, byte[] RowVersion) : ICommand<FlightDetailDto>;
public sealed record UpdatePortalAdHocFlightDetailsCommand(Guid FlightId, SaveMobileAdHocFlightDetailsRequest Input, byte[] RowVersion) : ICommand;

public sealed class GetMobileAdHocFlightContextQueryHandler(IMobileFlightScope scope, MasterDataResolver resolver,
    IMasterDataReader masterData) : IQueryHandler<GetMobileAdHocFlightContextQuery, MobileAdHocFlightContextDto>
{
    public async Task<Result<MobileAdHocFlightContextDto>> Handle(GetMobileAdHocFlightContextQuery request, CancellationToken ct)
    {
        var actor = await scope.ResolveAsync(ct);
        if (actor.IsFailure) return actor.Error;
        var station = actor.Value.Station ?? await masterData.GetStationAsync(actor.Value.StationId, ct);
        if (station is null) return Error.Validation("The station was not found.", "Operations.Ref.StationNotFound");
        var zone = MasterDataResolver.StationTimeZone(station);
        if (zone.IsFailure) return zone.Error;
        var allowed = await resolver.AllowedServiceIdsForStaffAsync(actor.Value.StaffMemberId, actor.Value.StationId, ct);
        if (allowed.IsFailure) return allowed.Error;
        return new MobileAdHocFlightContextDto(station.Id, station.IataCode, station.Name, station.TimeZoneId,
            actor.Value.StaffMemberId, true, true, true, allowed.Value.Count > 0, true, allowed.Value,
            actor.Value.AsOfUtc, actor.Value.WindowStartUtc, actor.Value.WindowEndUtc, station.City, CanSaveFlightResources: true);
    }
}

public sealed class CheckMobileAdHocArrivalQueryHandler(IOperationsDbContext db, IMobileFlightScope scope, IUserContext user)
    : IQueryHandler<CheckMobileAdHocArrivalQuery, bool>
{
    public async Task<Result<bool>> Handle(CheckMobileAdHocArrivalQuery request, CancellationToken ct)
    {
        if (request.FlightId == Guid.Empty) return MobileAdHocFlights.Invalid();
        // This endpoint checks times for both new and existing flights, including unnumbered history.
        // The create and update handlers enforce the arrival number when writing.
        var parsed = MobileAdHocFlights.Parse(request.Input, allowMissingArrivalNumber: true);
        if (parsed.IsFailure) return parsed.Error;
        var resolved = await scope.ResolveAsync(ct);
        if (resolved.IsFailure) return resolved.Error;
        var actor = resolved.Value;
        var input = parsed.Value;
        if (!input.IsFlight) return true;
        var window = MobileAdHocFlights.InWindow(input.Schedule, actor.WindowEndUtc, true);
        if (window.IsFailure) return window.Error;
        var duplicate = await FlightArrivalConflicts.CheckAsync(db, actor.StationId, input.CustomerId,
            [input.Schedule.Sta!.Value], request.FlightId, actor.OperationsScope, user, actor.AsOfUtc, mobile: true,
            request.Input.ArrivalWarningConfirmation, ct);
        return duplicate is null ? true : duplicate;
    }
}

public sealed class CreateAdHocFlightCommandHandler(IOperationsDbContext db, IMobileFlightScope scope,
    MasterDataResolver resolver, IMasterDataReader masterData, TimeProvider clock, IMobileSyncBroadcaster mobileSync,
    IUserDisplayNameReader? userNames = null, IUserContext? user = null)
    : ICommandHandler<CreateMobileAdHocFlightCommand, FlightDetailDto>,
      ICommandHandler<CreatePortalAdHocFlightCommand, CreatedAdHocFlightDto>
{
    public async Task<Result<FlightDetailDto>> Handle(CreateMobileAdHocFlightCommand request, CancellationToken ct)
    {
        if (request.FlightId == Guid.Empty) return MobileAdHocFlights.Invalid();
        var parsed = MobileAdHocFlights.Parse(request.Input);
        if (parsed.IsFailure) return parsed.Error;
        var resolved = await scope.ResolveAsync(ct);
        if (resolved.IsFailure) return resolved.Error;
        var actor = resolved.Value;
        var flight = await CreateAsync(request.FlightId, parsed.Value, actor.StationId, actor.UserId, actor.WindowEndUtc,
            actor.OperationsScope, mobile: !request.Portal, request.Input.ArrivalWarningConfirmation, ct);
        return flight.IsFailure ? flight.Error : await MobileAdHocFlights.MapAsync(flight.Value, actor, resolver, masterData, userNames, user, ct);
    }

    public async Task<Result<CreatedAdHocFlightDto>> Handle(CreatePortalAdHocFlightCommand request, CancellationToken ct)
    {
        if (user is not { IsAuthenticated: true, UserType: UserType.SystemAdministrator, UserId: { } userId } ||
            !user.HasPermission(OperationsPermissions.Flights.View) || !user.HasPermission(OperationsPermissions.Flights.Operate))
            return Error.Forbidden("Only a system administrator with flight view and operate permissions can choose a station for an ad hoc flight.",
                "Operations.AdHoc.AdministratorRequired");

        if (request.FlightId == Guid.Empty || request.Input is not { } input)
            return MobileAdHocFlights.Invalid();
        if (input.StationId == Guid.Empty)
            return Error.Validation("Select a station.", "Operations.AdHoc.StationRequired");

        var parsed = MobileAdHocFlights.Parse(input.CustomerId, input.CustomerCode, input.ArrivalFlightNumber,
            input.DepartureFlightNumber, input.ScheduledArrivalUtc, input.ScheduledDepartureUtc, input.IsFlight, input.AircraftTypeId);
        if (parsed.IsFailure) return parsed.Error;
        var windowEndUtc = clock.GetUtcNow().AddHours(MobileFlightScopeContext.UnrecordedFlightLookaheadHours);
        var flight = await CreateAsync(request.FlightId, parsed.Value, input.StationId, userId, windowEndUtc,
            new OperationsScopeContext(UserType.SystemAdministrator, null, null), mobile: false, input.ArrivalWarningConfirmation, ct);
        if (flight.IsFailure) return flight.Error;
        var number = flight.Value.FlightNumber;
        return new CreatedAdHocFlightDto(flight.Value.Id, number?.Value, flight.Value.IsFlight,
            number?.CustomerCode, number?.ArrivalFlightNumber, number?.DepartureFlightNumber);
    }

    private async Task<Result<Flight>> CreateAsync(Guid flightId, MobileAdHocFlights.ParsedDetails input,
        Guid stationId, Guid userId, DateTimeOffset windowEndUtc, OperationsScopeContext? access, bool mobile,
        string? arrivalWarningConfirmation, CancellationToken ct)
    {
        var fingerprint = MobileAdHocFlights.Fingerprint(stationId, input);
        await using var transaction = input.IsFlight ? await db.BeginFlightArrivalWriteAsync(stationId, input.CustomerId, ct) : null;
        var existing = await FindFlightAsync();
        if (existing is not null) return Replay(existing);
        if (await db.IsFlightIdReservedAsync(flightId, ct))
            return await ReplayOrNotFoundAsync();
        var window = MobileAdHocFlights.InWindow(input.Schedule, windowEndUtc, input.IsFlight);
        if (window.IsFailure) return window.Error;
        var references = await MobileAdHocFlights.ReferencesAsync(resolver, input, stationId, ct);
        if (references.IsFailure) return references.Error;
        var refs = references.Value;
        var created = Flight.CreateAdHoc(refs.Customer, refs.Station, refs.OperationType, refs.Number,
            input.Schedule, refs.AircraftType, userId, clock.GetUtcNow(), flightId, fingerprint, input.IsFlight);
        if (created.IsFailure) return created.Error;
        if (input.IsFlight && await FlightArrivalConflicts.CheckAsync(db, stationId, input.CustomerId, [input.Schedule.Sta!.Value],
            null, access, user, clock.GetUtcNow(), mobile, arrivalWarningConfirmation, ct) is { } duplicate)
            return duplicate;
        db.Flights.Add(created.Value);
        await FlightActivityRecorder.TouchAsync(db, userId, flightId, clock.GetUtcNow(), ct);
        try { await db.SaveChangesAsync(ct); }
        catch (DbUpdateException)
        {
            // A concurrent identical creation can win the primary key before this request publishes.
            var persisted = await FindFlightAsync();
            if (persisted is not null) return Replay(persisted);
            if (await db.IsFlightIdReservedAsync(flightId, ct))
                return await ReplayOrNotFoundAsync();
            throw;
        }
        if (transaction is not null) await transaction.CommitAsync(ct);
        FlightServiceWrites.Notify(mobileSync, clock);
        return created.Value;

        Task<Flight?> FindFlightAsync() =>
            MobileAdHocFlights.Load(db.Flights.AsNoTracking()).SingleOrDefaultAsync(item => item.Id == flightId, ct);

        async Task<Result<Flight>> ReplayOrNotFoundAsync()
        {
            // A creation can have claimed this ID between the two reads.
            var persisted = await FindFlightAsync();
            return persisted is not null
                ? Replay(persisted)
                : Error.NotFound("Flight not found.", "Operations.Flight.NotFound");
        }

        Result<Flight> Replay(Flight flight)
        {
            if (flight.CreatedByUserId != userId || flight.Station.StationId != stationId ||
                !flight.IsAdHoc || flight.AdHocCreationFingerprint != fingerprint)
                return Error.Conflict("This flight creation ID is already in use.", "Operations.AdHoc.IdConflict");
            var visible = MobileAdHocFlights.InWindow(flight.Schedule, windowEndUtc, flight.IsFlight);
            // The immutable receipt acknowledges creation even after current planning or work changes.
            return visible.IsFailure ? visible.Error : flight;
        }
    }
}

public sealed class UpdateAdHocFlightDetailsCommandHandler(IOperationsDbContext db, IMobileFlightScope scope,
    MasterDataResolver resolver, IMasterDataReader masterData, TimeProvider clock, IMobileSyncBroadcaster mobileSync,
    IUserDisplayNameReader? userNames = null, PortalFlightScope? portalScope = null, IUserContext? user = null)
    : ICommandHandler<UpdateMobileAdHocFlightDetailsCommand, FlightDetailDto>,
      ICommandHandler<UpdatePortalAdHocFlightDetailsCommand>
{
    public async Task<Result<FlightDetailDto>> Handle(UpdateMobileAdHocFlightDetailsCommand request, CancellationToken ct)
    {
        var updated = await UpdateAsync(request.FlightId, request.Input, request.RowVersion, portalOnly: false, ct);
        return updated.IsFailure ? updated.Error :
            await MobileAdHocFlights.MapAsync(updated.Value.Flight, updated.Value.Access.Actor, resolver, masterData, userNames, user, ct);
    }

    public async Task<Result> Handle(UpdatePortalAdHocFlightDetailsCommand request, CancellationToken ct)
    {
        var updated = await UpdateAsync(request.FlightId, request.Input, request.RowVersion, portalOnly: true, ct);
        return updated.IsFailure ? updated.Error : Result.Success();
    }

    private async Task<Result<(Flight Flight, FlightOperationAccess Access)>> UpdateAsync(Guid flightId,
        SaveMobileAdHocFlightDetailsRequest input, byte[] rowVersion, bool portalOnly, CancellationToken ct)
    {
        if (flightId == Guid.Empty || rowVersion is not { Length: 8 }) return MobileAdHocFlights.Invalid();
        var parsed = MobileAdHocFlights.Parse(input, allowMissingArrivalNumber: true);
        if (parsed.IsFailure) return parsed.Error;
        var resolved = await FlightOperationAccess.ResolveCorrectionAsync(scope, portalScope, portalOnly, ct);
        if (resolved.IsFailure) return resolved.Error;
        var access = resolved.Value;
        var candidates = access.Apply(db.Flights);
        if (portalOnly)
            candidates = candidates.Where(item => item.AdHocCreationFingerprint != null);
        var flight = await MobileAdHocFlights.Load(candidates).SingleOrDefaultAsync(item =>
            item.Id == flightId && item.OperationType!.OperationTypeId == WellKnownMasterDataIds.AdHocOperationType, ct);
        if (flight is null) return Error.NotFound("Flight not found.", "Operations.Flight.NotFound");
        if (flight.CreatedByUserId != access.UserId)
            return Error.Forbidden("Only its creator can change AdHoc flight details.", "Operations.AdHoc.DetailsReadOnly");
        var details = parsed.Value;
        if (flight.IsFlight != details.IsFlight)
            return Error.Validation("The flight type is set when the record is created.", "Operations.Flight.TypeReadOnly");
        if (flight.IsFlight && details.Number?.ArrivalFlightNumber is null && !details.KeepsCustomerAndNumber(flight))
            return Error.Validation("Arrival flight number is required.", "Operations.ArrivalFlightNumber.Required");
        // Older clients omit the type on every edit. Clearing a selection requires an explicit change.
        if (details.AircraftTypeId is null && !input.AircraftTypeChanged)
            details = details with { AircraftTypeId = flight.AircraftType?.AircraftTypeId };
        if (details.KeepsCustomerAndNumber(flight) && flight.Schedule == details.Schedule &&
            details.AircraftTypeId == flight.AircraftType?.AircraftTypeId)
            return (flight, access);
        if (flight.HasOperationalRecords())
            return Error.Conflict("Flight details are locked after operational work is saved.", "Operations.AdHoc.DetailsLocked");
        if (!flight.RowVersion.SequenceEqual(rowVersion)) return ConcurrencyErrors.Stale;
        var approvalLock = flight.EnsureApprovalAllowsEdit();
        if (approvalLock.IsFailure) return approvalLock.Error;
        var windowEndUtc = access.StaffActor?.WindowEndUtc ??
            clock.GetUtcNow().AddHours(MobileFlightScopeContext.UnrecordedFlightLookaheadHours);
        var window = MobileAdHocFlights.InWindow(details.Schedule, windowEndUtc, details.IsFlight);
        if (window.IsFailure) return window.Error;
        var references = await MobileAdHocFlights.ReferencesAsync(resolver, details, flight.Station.StationId, ct, flight);
        if (references.IsFailure) return references.Error;
        var checkArrival = flight.IsFlight && (flight.Customer.CustomerId != details.CustomerId || flight.Schedule.Sta != details.Schedule.Sta);
        await using var transaction = checkArrival
            ? await db.BeginFlightArrivalWriteAsync(flight.Station.StationId, details.CustomerId, ct) : null;
        if (checkArrival && await FlightArrivalConflicts.CheckAsync(db, flight.Station.StationId, details.CustomerId,
            [details.Schedule.Sta!.Value], flightId, access.PortalScope ?? access.Actor.OperationsScope, user,
            clock.GetUtcNow(), mobile: !portalOnly, input.ArrivalWarningConfirmation, ct) is { } duplicate)
            return duplicate;

        var changed = flight.UpdateAdHocDetails(references.Value.Customer, references.Value.Number, details.Schedule,
            references.Value.AircraftType, access.UserId, clock.GetUtcNow());
        if (changed.IsFailure) return changed.Error;
        db.SetOriginalRowVersion(flight, rowVersion);
        await FlightActivityRecorder.TouchAsync(db, access.UserId, flight.Id, clock.GetUtcNow(), ct);
        try { await db.SaveChangesAsync(ct); }
        catch (DbUpdateConcurrencyException) { return ConcurrencyErrors.Stale; }
        if (transaction is not null) await transaction.CommitAsync(ct);
        FlightServiceWrites.Notify(mobileSync, clock);
        return (flight, access);
    }
}

internal static class MobileAdHocFlights
{
    internal sealed record ParsedDetails(Guid CustomerId, FlightNumber? Number, ScheduledTime Schedule, bool IsFlight, Guid? AircraftTypeId)
    {
        internal bool KeepsCustomerAndNumber(Flight flight) => flight.Customer.CustomerId == CustomerId &&
            flight.FlightNumber == Number;
    }

    internal sealed record References(CustomerSnapshot Customer, StationSnapshot Station, OperationTypeSnapshot OperationType,
        FlightNumber? Number, AircraftTypeSnapshot? AircraftType);

    internal static Result<ParsedDetails> Parse(SaveMobileAdHocFlightDetailsRequest? input, bool allowMissingArrivalNumber = false) =>
        input is null ? Invalid() : Parse(input.CustomerId, input.CustomerCode, input.ArrivalFlightNumber,
            input.DepartureFlightNumber, input.ScheduledArrivalUtc, input.ScheduledDepartureUtc, input.IsFlight,
            input.AircraftTypeId, allowMissingArrivalNumber);

    internal static Result<ParsedDetails> Parse(Guid customerId, string? customerCode, string? arrivalFlightNumber,
        string? departureFlightNumber, DateTimeOffset? arrivalUtc,
        DateTimeOffset? departureUtc, bool isFlight, Guid? aircraftTypeId, bool allowMissingArrivalNumber = false)
    {
        if (customerId == Guid.Empty)
            return isFlight ? Invalid() : Error.Validation("Select a customer.", "Operations.AdHoc.CustomerRequired");
        if (isFlight && (arrivalUtc is null || arrivalUtc == DateTimeOffset.MinValue ||
            departureUtc is null || departureUtc == DateTimeOffset.MinValue))
            return Invalid();

        // An unnumbered historical flight can still have its times corrected.
        var number = FlightBuildHelpers.ResolveNumber(customerCode, arrivalFlightNumber, departureFlightNumber,
            isFlight && !allowMissingArrivalNumber);
        if (number.IsFailure) return number.Error;
        var schedule = ScheduledTime.Create(arrivalUtc, departureUtc, isFlight);
        return schedule.IsFailure ? schedule.Error : new ParsedDetails(customerId, number.Value, schedule.Value, isFlight, aircraftTypeId);
    }

    internal static Result InWindow(ScheduledTime schedule, DateTimeOffset windowEndUtc, bool isFlight) =>
        !isFlight || schedule.Sta <= windowEndUtc ? Result.Success() :
            Error.Validation("Scheduled arrival must be within the next 12 hours or overdue.", "Operations.Mobile.ScheduleOutsideWindow");

    internal static string Fingerprint(Guid stationId, ParsedDetails input)
    {
        object?[] fields = [stationId, input.CustomerId, input.Number?.CustomerCode, input.Number?.ArrivalFlightNumber,
            input.Number?.DepartureFlightNumber, input.Schedule.Sta, input.Schedule.Std, input.IsFlight];
        // A lost response from before aircraft selection must still match its original receipt.
        if (input.AircraftTypeId is { } aircraftTypeId)
            fields = [.. fields, aircraftTypeId];
        return Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(JsonSerializer.Serialize(fields))));
    }

    internal static async Task<Result<References>> ReferencesAsync(MasterDataResolver resolver, ParsedDetails input, Guid stationId,
        CancellationToken ct, Flight? existing = null)
    {
        var customer = await resolver.CustomerAsync(input.CustomerId, ct);
        if (customer.IsFailure) return customer.Error;
        var number = existing is not null && input.KeepsCustomerAndNumber(existing) ? existing.FlightNumber : input.Number;

        // Preserve a historical missing type or saved snapshot on unrelated edits.
        var aircraft = existing?.AircraftType;
        if (existing is null || aircraft?.AircraftTypeId != input.AircraftTypeId)
        {
            var selected = await FlightBuildHelpers.ResolveAircraftTypeAsync(resolver, input.AircraftTypeId, input.IsFlight, ct);
            if (selected.IsFailure) return selected.Error;
            aircraft = selected.Value;
        }

        var station = await resolver.StationAsync(stationId, ct);
        if (station.IsFailure) return station.Error;
        var zone = await resolver.StationTimeZoneAsync(stationId, ct);
        if (zone.IsFailure) return zone.Error;
        var operation = await resolver.OperationTypeAsync(WellKnownMasterDataIds.AdHocOperationType, ct);
        return operation.IsFailure ? operation.Error : new References(customer.Value, station.Value, operation.Value, number, aircraft);
    }

    internal static IQueryable<Flight> Load(IQueryable<Flight> query) => query.AsSplitQuery()
        .Include(item => item.PlannedServices).Include(item => item.AssignedEmployees)
        .Include(item => item.ArrivalSubmissions).Include(item => item.DepartureSubmissions).Include(item => item.CancellationSubmissions)
        .Include(item => item.ReturnToRamps)
        .Include(item => item.Tools).Include(item => item.Materials).Include(item => item.GeneralSupports)
        .Include(item => item.ServiceRecords).ThenInclude(item => item.Performers)
        .Include(item => item.ServiceRecords).ThenInclude(item => item.Attachments)
        .Include(item => item.TaskRecords).ThenInclude(item => item.Performers)
        .Include(item => item.TaskRecords).ThenInclude(item => item.Tools)
        .Include(item => item.TaskRecords).ThenInclude(item => item.Materials)
        .Include(item => item.TaskRecords).ThenInclude(item => item.GeneralSupports)
        .Include(item => item.TaskRecords).ThenInclude(item => item.Attachments);

    internal static async Task<Result<FlightDetailDto>> MapAsync(Flight flight, MobileFlightScopeContext actor,
        MasterDataResolver resolver, IMasterDataReader masterData, IUserDisplayNameReader? userNames, IUserContext? user, CancellationToken ct)
    {
        var station = await masterData.GetStationAsync(actor.StationId, ct);
        if (station is null || string.IsNullOrWhiteSpace(station.TimeZoneId))
            return Error.Failure("Flight data could not be loaded.", "Operations.Flight.StationDataUnavailable");
        var allowed = await resolver.AllowedServiceIdsForStaffAsync(actor.StaffMemberId, actor.StationId, ct);
        var ids = allowed.IsSuccess ? allowed.Value : [];
        var names = await FlightWorkAttribution.NamesAsync(userNames, FlightWorkAttribution.UserIds(flight), ct);
        var ownCancellation = flight.CancellationSubmissions.Any(item => item.SubmittedByEmployee?.StaffMemberId == actor.StaffMemberId);
        var ownWork = flight.ArrivalSubmissions.Any(item => item.SubmittedByEmployee?.StaffMemberId == actor.StaffMemberId) ||
            flight.DepartureSubmissions.Any(item => item.SubmittedByEmployee?.StaffMemberId == actor.StaffMemberId);
        return FlightDetails.Map(flight, station.TimeZoneId, actor.StaffMemberId, !ownCancellation, !ownCancellation,
            !ownCancellation && !ownWork && flight.ServiceRecords.Count == 0 && flight.TaskRecords.Count == 0 &&
            !flight.HasFlightResources && !flight.NonFlightWorkOrderSubmittedAtUtc.HasValue,
            flight.CancellationSubmissions.Count == 0 && ids.Count > 0, actor.UserId, ids, flight.CancellationSubmissions.Count == 0,
            names, canEditFlightDetails: true, legacyStaffAttribution: true,
            canDelete: FlightDeletionAccess.CanDelete(actor.OperationsScope, user, flight));
    }

    internal static Error Invalid() => Error.Validation("Customer, arrival flight number, scheduled arrival and departure are required.", "Operations.AdHoc.RequestInvalid");
}
