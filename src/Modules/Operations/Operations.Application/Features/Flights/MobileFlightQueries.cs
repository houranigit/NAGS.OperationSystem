using Identity.Contracts;
using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Application.Pagination;
using BuildingBlocks.Domain.Results;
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

public enum MobileFlightCategory
{
    MyFlights,
    PerLanding,
    AdHoc,
    NonFlights
}

public sealed record GetMobileFlightsQuery(
    int Page = 1,
    int PageSize = 20,
    string? Search = null,
    string? Sort = null,
    string? Category = null) : IQuery<MobileFlightPageDto>;

public sealed class GetMobileFlightsQueryHandler(
    IOperationsDbContext db,
    IMobileFlightScope scope,
    ICustomerLogoReader logos,
    IMasterDataReader masterData,
    IUserDisplayNameReader? userNames = null) : IQueryHandler<GetMobileFlightsQuery, MobileFlightPageDto>
{
    public async Task<Result<MobileFlightPageDto>> Handle(GetMobileFlightsQuery request, CancellationToken cancellationToken)
    {
        var resolved = await scope.ResolveAsync(cancellationToken);
        if (resolved.IsFailure)
            return resolved.Error;

        MobileFlightCategory? category = null;
        if (request.Category is not null)
        {
            if (!Enum.TryParse<MobileFlightCategory>(request.Category, true, out var parsed) ||
                !Enum.IsDefined(parsed) || int.TryParse(request.Category, out _))
                return Error.Validation("Choose MyFlights, PerLanding, AdHoc, or NonFlights.", "Operations.Mobile.InvalidCategory");
            category = parsed;
        }

        var context = resolved.Value;
        var paging = PageRequest.From(request.Page, request.PageSize);
        var query = FlightListQuery.ApplySearch(
            MobileFlightQuery.ApplyScope(db.Flights.AsNoTracking(), context, category), request.Search);
        var total = await query.LongCountAsync(cancellationToken);
        List<MobileFlightListItemDto> items = [];
        if (!paging.IsOutOfRange(total))
        {
            var station = context.Station ?? await masterData.GetStationAsync(context.StationId, cancellationToken);
            if (station is null || string.IsNullOrWhiteSpace(station.TimeZoneId))
                return Error.Failure("Flight data could not be loaded. Please try again.", "Operations.Flight.StationDataUnavailable");
            var stationTimeZoneId = station.TimeZoneId;
            items = await MobileFlightQuery.ProjectListItems(
                    FlightListQuery.ApplySort(query, request.Sort).Skip(paging.Skip).Take(paging.PageSize),
                    context, stationTimeZoneId)
                .ToListAsync(cancellationToken);

            var customerIds = items.Select(item => item.CustomerId).Distinct().ToArray();
            var versions = await logos.GetLogoVersionsAsync(customerIds, cancellationToken);
            var names = await FlightWorkAttribution.NamesAsync(userNames, items.Select(item => item.CreatedByUserId), cancellationToken);
            items = items.Select(item => item with
            {
                CreatedByDisplayName = item.CreatedByUserId is { } creator ? names.GetValueOrDefault(creator) : null,
                CustomerLogoVersion = versions.TryGetValue(item.CustomerId, out var version)
                    ? version : CustomerLogoVersions.None
            }).ToList();
        }

        return new MobileFlightPageDto(items, paging.Page, paging.PageSize, total,
            context.StationId, context.AsOfUtc, context.WindowStartUtc, context.WindowEndUtc);
    }
}

public sealed record GetMobileFlightByIdQuery(Guid Id) : IQuery<FlightDetailDto>;
public sealed record GetPortalFlightOperationsQuery(Guid Id) : IQuery<FlightDetailDto>;

public sealed class GetMobileFlightByIdQueryHandler(IOperationsDbContext db, IMobileFlightScope scope, IMasterDataReader masterData,
    IUserContext? user = null, IUserDisplayNameReader? userNames = null, PortalFlightScope? portalScope = null)
    : IQueryHandler<GetMobileFlightByIdQuery, FlightDetailDto>, IQueryHandler<GetPortalFlightOperationsQuery, FlightDetailDto>
{
    public Task<Result<FlightDetailDto>> Handle(GetMobileFlightByIdQuery request, CancellationToken cancellationToken) =>
        LoadAsync(request.Id, portalOnly: false, cancellationToken);

    Task<Result<FlightDetailDto>> MediatR.IRequestHandler<GetPortalFlightOperationsQuery, Result<FlightDetailDto>>.Handle(
        GetPortalFlightOperationsQuery request, CancellationToken cancellationToken) =>
        LoadAsync(request.Id, portalOnly: true, cancellationToken);

    private async Task<Result<FlightDetailDto>> LoadAsync(Guid id, bool portalOnly, CancellationToken cancellationToken)
    {
        var resolved = await FlightOperationAccess.ResolveReadAsync(scope, portalScope, portalOnly, cancellationToken);
        if (resolved.IsFailure)
            return resolved.Error;

        var visible = resolved.Value.ApplyForWork(db.Flights.AsNoTracking());
        var flight = (await FlightDetailReads.LoadAsync(visible.Where(f => f.Id == id), cancellationToken)).SingleOrDefault();
        if (flight is null)
            return Error.NotFound("Flight not found.", "Operations.Flight.NotFound");
        var station = resolved.Value.StaffActor?.Station ?? await masterData.GetStationAsync(flight.Station.StationId, cancellationToken);
        if (station is null || string.IsNullOrWhiteSpace(station.TimeZoneId))
            return Error.Failure("Flight data could not be loaded. Please try again.", "Operations.Flight.StationDataUnavailable");
        var names = await FlightWorkAttribution.NamesAsync(userNames,
            FlightWorkAttribution.UserIds(flight), cancellationToken);
        var canDelete = resolved.Value.CanDelete(user, flight);
        if (resolved.Value.IsAdministratorView)
            return FlightDetails.MapAdministrator(flight, station.TimeZoneId, names,
                canCorrect: user?.HasPermission(OperationsPermissions.Flights.Operate) == true, currentUserId: resolved.Value.UserId,
                canDelete: canDelete);

        var actor = resolved.Value.Actor;
        var canOperate = user?.HasPermission(OperationsPermissions.Flights.Operate) == true;
        var allowed = await new MasterDataResolver(masterData).AllowedServiceIdsForStaffAsync(actor.StaffMemberId, flight.Station.StationId, cancellationToken);
        var allowedIds = allowed.IsSuccess ? allowed.Value : [];
        return FlightDetails.MapOperational(flight, station.TimeZoneId, actor, canOperate, allowedIds, names, portalOnly, canDelete,
            canReview: portalOnly && resolved.Value.CanReview(user, flight));
    }
}

public sealed record GetMobileFlightDetailsBatchQuery(IReadOnlyList<Guid> FlightIds) : IQuery<MobileFlightDetailsBatchDto>;

public sealed class GetMobileFlightDetailsBatchQueryHandler(IOperationsDbContext db, IMobileFlightScope scope,
    IMasterDataReader masterData, IUserContext user, IUserDisplayNameReader userNames)
    : IQueryHandler<GetMobileFlightDetailsBatchQuery, MobileFlightDetailsBatchDto>
{
    private const int MaximumFlightIds = 20;

    public async Task<Result<MobileFlightDetailsBatchDto>> Handle(GetMobileFlightDetailsBatchQuery request,
        CancellationToken cancellationToken)
    {
        if (request.FlightIds.Count is 0 or > MaximumFlightIds || request.FlightIds.Contains(Guid.Empty) ||
            request.FlightIds.Distinct().Count() != request.FlightIds.Count)
            return Error.Validation($"Supply between 1 and {MaximumFlightIds} distinct flight IDs.",
                "Operations.Mobile.InvalidFlightDetailsBatch");

        var resolved = await scope.ResolveAsync(cancellationToken);
        if (resolved.IsFailure)
            return resolved.Error;

        var actor = resolved.Value;
        var ids = request.FlightIds.ToArray();
        var scoped = MobileFlightQuery.ApplyReadScope(db.Flights.AsNoTracking(), actor);
        var flights = await FlightDetailReads.LoadAsync(scoped.Where(flight => ids.Contains(flight.Id)), cancellationToken);
        if (flights.Count == 0)
            return new MobileFlightDetailsBatchDto([], ids);

        var station = actor.Station ?? await masterData.GetStationAsync(actor.StationId, cancellationToken);
        if (station is null || string.IsNullOrWhiteSpace(station.TimeZoneId))
            return Error.Failure("Flight data could not be loaded. Please try again.", "Operations.Flight.StationDataUnavailable");

        var canOperate = user.HasPermission(OperationsPermissions.Flights.Operate);
        // MasterData and Identity use independent DbContexts.
        var allowed = masterData.GetAllowedActiveServiceIdsForStaffAsync(
            actor.StaffMemberId, actor.StationId, cancellationToken);
        var attribution = FlightWorkAttribution.NamesAsync(userNames, flights.SelectMany(FlightWorkAttribution.UserIds), cancellationToken);
        await Task.WhenAll(allowed, attribution);
        var allowedIds = (await allowed).Order().ToArray();
        var names = await attribution;
        var items = flights.Select(flight => FlightDetails.MapOperational(
            flight, station.TimeZoneId, actor, canOperate, allowedIds, names, portalOnly: false,
            canDelete: FlightDeletionAccess.CanDelete(actor.OperationsScope, user, flight))).ToArray();
        return new MobileFlightDetailsBatchDto(items, ids.Except(items.Select(item => item.Id)).ToArray());
    }
}

public sealed record GetMobileFlightCustomerLogoQuery(Guid CustomerId, string? ExpectedVersion = null)
    : IQuery<CustomerLogoReadContent>;

public sealed class GetMobileFlightCustomerLogoQueryHandler(
    IOperationsDbContext db,
    IMobileFlightScope scope,
    ICustomerLogoReader logos) : IQueryHandler<GetMobileFlightCustomerLogoQuery, CustomerLogoReadContent>
{
    public async Task<Result<CustomerLogoReadContent>> Handle(
        GetMobileFlightCustomerLogoQuery request, CancellationToken cancellationToken)
    {
        var resolved = await scope.ResolveAsync(cancellationToken);
        if (resolved.IsFailure)
            return resolved.Error;

        if (!await MobileFlightQuery.ApplyReadScope(db.Flights.AsNoTracking(), resolved.Value)
                .AnyAsync(f => f.Customer.CustomerId == request.CustomerId, cancellationToken))
            return LogoNotFound();

        var logo = await logos.GetLogoAsync(request.CustomerId, cancellationToken);
        if (logo is null)
            return LogoNotFound();
        if (request.ExpectedVersion is { } expectedVersion && expectedVersion != logo.Version)
            return Error.PreconditionFailed("The customer logo changed. Refresh its metadata and retry.",
                "Operations.Flight.CustomerLogoChanged");
        return logo;
    }

    private static Error LogoNotFound() =>
        Error.NotFound("Customer logo not found.", "Operations.Flight.CustomerLogoNotFound");
}

internal static class MobileFlightQuery
{
    public static IQueryable<MobileFlightListItemDto> ProjectListItems(
        IQueryable<Flight> query, MobileFlightScopeContext scope, string stationTimeZoneId) =>
        query.Select(f => new
        {
            Flight = f,
            LatestReturnToRampId = f.ReturnToRamps.OrderByDescending(r => r.Sequence)
                .Select(r => (Guid?)r.Id).FirstOrDefault(),
            LatestReturnToRampSequence = f.ReturnToRamps.Select(r => (int?)r.Sequence).Max(),
            ArrivalAircraftTypeModel = f.ArrivalSubmissions
                .OrderByDescending(arrival => arrival.SubmittedByEmployee != null &&
                    arrival.SubmittedByEmployee.StaffMemberId == scope.StaffMemberId)
                .ThenByDescending(arrival => arrival.IsAccepted)
                .ThenBy(arrival => arrival.CreatedAtUtc)
                // Sort canonical IDs to match the in-memory GUID order used by flight details.
                .ThenBy(arrival => arrival.Id.ToString())
                .Select(arrival => arrival.Details.AircraftType.Model).FirstOrDefault()
        }).Select(row => new MobileFlightListItemDto(
            row.Flight.Id, row.Flight.FlightNumber == null ? null : FlightNumber.Format(row.Flight.FlightNumber.CustomerCode,
                    row.Flight.FlightNumber.ArrivalFlightNumber, row.Flight.FlightNumber.DepartureFlightNumber),
            row.Flight.Customer.IataCode,
            row.Flight.Customer.Name, row.Flight.Station.IataCode, row.Flight.OperationType!.Name,
            row.Flight.Schedule.Sta, row.Flight.Schedule.Std,
            row.Flight.PlannedServices.Any(p => p.Service.ServiceId == WellKnownMasterDataIds.AircraftPerLandingService),
            row.Flight.AircraftType == null ? null : row.Flight.AircraftType.Model,
            row.Flight.Customer.CustomerId, null, row.Flight.Station.StationId,
            row.Flight.IsFlight && row.Flight.OperationType!.OperationTypeId != WellKnownMasterDataIds.AdHocOperationType &&
            !row.Flight.PlannedServices.Any(p => p.Service.ServiceId == WellKnownMasterDataIds.AircraftPerLandingService) &&
            row.Flight.AssignedEmployees.Any(e => e.Employee.StaffMemberId == scope.StaffMemberId),
            row.Flight.IsFlight && row.Flight.OperationType!.OperationTypeId == WellKnownMasterDataIds.AdHocOperationType &&
            (row.Flight.CreatedByUserId == scope.UserId ||
             row.Flight.AssignedEmployees.Any(e => e.Employee.StaffMemberId == scope.StaffMemberId)), stationTimeZoneId,
            row.Flight.ArrivalSubmissions.Any(), row.Flight.DepartureSubmissions.Any(),
            row.Flight.CancellationSubmissions.Any(),
            row.Flight.ReturnToRamps.Any(r => r.DepartureDetails == null), row.LatestReturnToRampSequence,
            row.Flight.ServiceRecords.Count(s => s.ReturnToRampId == row.LatestReturnToRampId && s.Window.ToUtc == null) +
            row.Flight.TaskRecords.Count(t => t.ReturnToRampId == row.LatestReturnToRampId && t.Window.ToUtc == null),
            row.Flight.ServiceRecords.Count(s => s.ReturnToRampId == row.LatestReturnToRampId && s.Window.ToUtc != null) +
            row.Flight.TaskRecords.Count(t => t.ReturnToRampId == row.LatestReturnToRampId && t.Window.ToUtc != null),
            row.Flight.CancellationSubmissions.Select(c => (DateTimeOffset?)c.Details.CanceledAtUtc).Max(),
            row.Flight.CreatedByUserId, row.Flight.CreatedAtUtc, null,
            row.Flight.AdHocCreationFingerprint != null ||
                row.Flight.IsFlight && row.Flight.OperationType!.OperationTypeId == WellKnownMasterDataIds.AdHocOperationType, null,
            row.Flight.DepartureSubmissions.Select(d => (DateTimeOffset?)d.Details.Atd).Max(),
            row.Flight.ReturnToRamps.Where(r => r.DepartureDetails != null)
                .Select(r => (DateTimeOffset?)r.DepartureDetails!.DepartedAtUtc).Max(), 1,
            row.Flight.ApprovalStatus, row.Flight.ApprovedByDisplayName, row.Flight.ApprovedAtUtc, row.Flight.ApprovedReturnToRampSequence,
            row.Flight.IsFlight, row.Flight.Schedule.LocalDate, row.ArrivalAircraftTypeModel,
            row.Flight.FlightNumber == null ? null : row.Flight.FlightNumber.CustomerCode,
            row.Flight.FlightNumber == null ? null : row.Flight.FlightNumber.ArrivalFlightNumber,
            row.Flight.FlightNumber == null ? null : row.Flight.FlightNumber.DepartureFlightNumber));

    public static IQueryable<Flight> ApplyReadScope(IQueryable<Flight> query, MobileFlightScopeContext scope,
        MobileFlightCategory? category = null) => category.HasValue ? ApplyScope(query, scope, category) : ApplyVisibility(query, scope);

    private static IQueryable<Flight> ApplyVisibility(IQueryable<Flight> query, MobileFlightScopeContext scope) =>
        ApplyStationVisibility(query, scope.StationId, scope.AsOfUtc);

    internal static IQueryable<Flight> ApplyStationVisibility(IQueryable<Flight> query, Guid stationId, DateTimeOffset asOfUtc)
    {
        var terminalCutoff = asOfUtc.AddHours(-MobileFlightScopeContext.TerminalFlightRetentionHours);
        var arrivalLookahead = asOfUtc.AddHours(MobileFlightScopeContext.UnrecordedFlightLookaheadHours);
        return query.Where(f => f.Station.StationId == stationId && !f.IsAutoClosed && (
            !f.IsFlight || f.ReturnToRamps.Any(r => r.DepartureDetails == null) ||
            f.ArrivalSubmissions.Any() && !f.DepartureSubmissions.Any() ||
            !f.ArrivalSubmissions.Any() && !f.DepartureSubmissions.Any() && !f.CancellationSubmissions.Any() &&
                f.Schedule.Sta <= arrivalLookahead ||
            f.DepartureSubmissions.Any(d => d.Details.Atd >= terminalCutoff) ||
            f.ReturnToRamps.Any(r => r.DepartureDetails != null && r.DepartureDetails.DepartedAtUtc >= terminalCutoff) ||
            f.CancellationSubmissions.Any(c => c.Details.CanceledAtUtc >= terminalCutoff)));
    }

    public static IQueryable<Flight> ApplyScope(
        IQueryable<Flight> query,
        MobileFlightScopeContext scope,
        MobileFlightCategory? category = null)
    {
        var staffId = scope.StaffMemberId;
        query = ApplyVisibility(query, scope);

        return category switch
        {
            MobileFlightCategory.MyFlights => query.Where(f =>
                f.IsFlight && f.OperationType!.OperationTypeId != WellKnownMasterDataIds.AdHocOperationType &&
                !f.PlannedServices.Any(p => p.Service.ServiceId == WellKnownMasterDataIds.AircraftPerLandingService) &&
                f.AssignedEmployees.Any(e => e.Employee.StaffMemberId == staffId)),
            MobileFlightCategory.PerLanding => query.Where(f =>
                f.IsFlight && f.OperationType!.OperationTypeId != WellKnownMasterDataIds.AdHocOperationType &&
                f.PlannedServices.Any(p => p.Service.ServiceId == WellKnownMasterDataIds.AircraftPerLandingService)),
            MobileFlightCategory.AdHoc => query.Where(f =>
                f.IsFlight && f.OperationType!.OperationTypeId == WellKnownMasterDataIds.AdHocOperationType),
            MobileFlightCategory.NonFlights => query.Where(f => !f.IsFlight),
            _ => query.Where(f => f.IsFlight &&
                (f.OperationType!.OperationTypeId == WellKnownMasterDataIds.AdHocOperationType ||
                 f.PlannedServices.Any(p => p.Service.ServiceId == WellKnownMasterDataIds.AircraftPerLandingService) ||
                 f.AssignedEmployees.Any(e => e.Employee.StaffMemberId == staffId)))
        };
    }
}
