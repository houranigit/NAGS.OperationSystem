using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Application.Pagination;
using BuildingBlocks.Domain.Results;
using Identity.Contracts;
using MasterData.Contracts.Readers;
using MasterData.Contracts.Seeding;
using Microsoft.EntityFrameworkCore;
using Operations.Application.Abstractions;
using Operations.Application.Authorization;
using Operations.Application.Common;
using Operations.Application.Contracts;
using Operations.Domain.Flights;
using Operations.Domain.ValueObjects;

namespace Operations.Application.Features.Flights;

public enum FlightListType
{
    All,
    Scheduled,
    PerLanding,
    AdHoc,
    OnCall,
    NonFlights
}

public enum WorkOrderStatusFilter
{
    NotApproved,
    Approved,
    Unlocked,
    Conflict,
    AutoClosed
}

public sealed record GetFlightCreatorOptionsQuery : IQuery<IReadOnlyList<FlightCreatorOptionDto>>;

public sealed class GetFlightCreatorOptionsQueryHandler(
    IOperationsDbContext db, IOperationsScope scope, IUserDisplayNameReader userNames, TimeProvider clock)
    : IQueryHandler<GetFlightCreatorOptionsQuery, IReadOnlyList<FlightCreatorOptionDto>>
{
    public async Task<Result<IReadOnlyList<FlightCreatorOptionDto>>> Handle(GetFlightCreatorOptionsQuery request, CancellationToken ct)
    {
        var resolved = await scope.ResolveAsync(ct);
        if (resolved.IsFailure)
            return resolved.Error;

        var creatorIds = await FlightSearchPolicy.ApplyPortalScope(db.Flights.AsNoTracking(), resolved.Value, clock.GetUtcNow())
            .Select(flight => flight.CreatedByUserId).Distinct().ToArrayAsync(ct);
        var names = await userNames.GetDisplayNamesAsync(creatorIds, ct);
        return names.OrderBy(pair => pair.Value, StringComparer.OrdinalIgnoreCase).ThenBy(pair => pair.Key)
            .Select(pair => new FlightCreatorOptionDto(pair.Key, pair.Value)).ToArray();
    }
}

public sealed record GetFlightsQuery(
    int Page = 1,
    int PageSize = 20,
    string? Search = null,
    Guid? StationId = null,
    Guid? CustomerId = null,
    Guid? OperationTypeId = null,
    DateTimeOffset? FromUtc = null,
    DateTimeOffset? ToUtc = null,
    string? Sort = null,
    IReadOnlyList<FlightReportStatus>? Statuses = null,
    FlightListType FlightType = FlightListType.All,
    bool? HasOperationalRecords = null,
    WorkOrderStatusFilter? WorkOrderStatus = null,
    bool WorkOrdersOnly = false,
    Guid? CreatedByUserId = null) : IQuery<PagedResult<FlightListItemDto>>;

public sealed class GetFlightsQueryHandler(IOperationsDbContext db, IOperationsScope scope, ICustomerLogoReader logos,
    IMasterDataReader masterData, TimeProvider? timeProvider = null, IUserContext? user = null, IUserDisplayNameReader? userNames = null)
    : IQueryHandler<GetFlightsQuery, PagedResult<FlightListItemDto>>
{
    public async Task<Result<PagedResult<FlightListItemDto>>> Handle(GetFlightsQuery request, CancellationToken cancellationToken)
    {
        var scopeResult = await scope.ResolveAsync(cancellationToken);
        if (scopeResult.IsFailure)
            return scopeResult.Error;

        var paging = PageRequest.From(request.Page, request.PageSize);
        var now = (timeProvider ?? TimeProvider.System).GetUtcNow();
        var portalScope = scopeResult.Value;
        var dateFilters = await FlightListQuery.LocalDateBoundsAsync(masterData, portalScope.StationId ?? request.StationId,
            request.FromUtc, request.ToUtc, cancellationToken);
        var flights = FlightListQuery.ApplyScopeAndFilters(db.Flights.AsNoTracking(), portalScope,
            new FlightListFilter(request.Search, request.StationId, request.CustomerId,
                request.OperationTypeId, request.FromUtc, request.ToUtc,
                SearchWorkOrderNumber: request.WorkOrdersOnly || request.HasOperationalRecords is true,
                FromLocalDate: dateFilters.From, ToLocalDate: dateFilters.To, CreatedByUserId: request.CreatedByUserId), now);
        var matches = FlightListQuery.MatchPortalRegister(flights, request.Sort, request.FlightType, request.Statuses, now,
            request.HasOperationalRecords, request.WorkOrderStatus, request.WorkOrdersOnly);

        var total = await matches.LongCountAsync(cancellationToken);
        if (paging.IsOutOfRange(total))
            return paging.Empty<FlightListItemDto>(total);

        var page = matches.Skip(paging.Skip).Take(paging.PageSize);
        if (!request.WorkOrdersOnly && paging.Skip > 0)
        {
            // Keep the page boundary inside the SQL projection so skipped flights don't
            // pay for detail subqueries. The inner query has already applied every filter.
            var orderedPage = FlightListQuery.ApplySort(page.Select(match => match.Flight), request.Sort);
            page = FlightListQuery.MatchReportFilters(orderedPage, FlightListType.All, null, now, null, null);
        }

        var rows = await new FlightListRows(logos, masterData, user, userNames)
            .ReadAsync(flights, page, portalScope, request.WorkOrdersOnly, cancellationToken);
        return rows.IsFailure ? rows.Error : paging.ToResult(rows.Value, total);
    }
}

internal sealed class FlightListRows(ICustomerLogoReader logos, IMasterDataReader masterData,
    IUserContext? user, IUserDisplayNameReader? userNames)
{
    public async Task<Result<List<FlightListItemDto>>> ReadAsync(IQueryable<Flight> flights,
        IQueryable<FlightListQuery.ReportMatch> page, OperationsScopeContext portalScope, bool workOrdersOnly,
        CancellationToken cancellationToken)
    {
        var discoveryStaffId = portalScope is { CanViewStationWide: false, HasGlobalReadAccess: false, StationId: not null }
            ? portalScope.StaffMemberId : null;
        var query =
            from match in page
            let flight = match.Flight
            let cancellation = flight.CancellationSubmissions.OrderByDescending(item => item.IsAccepted)
                .ThenBy(item => item.CreatedAtUtc).ThenBy(item => item.Id)
                .Select(item => new
                {
                    CanceledAtUtc = (DateTimeOffset?)item.Details.CanceledAtUtc,
                    Type = (CancellationType?)item.Details.Type
                }).FirstOrDefault()
            select new
            {
                flight.Id,
                flight.RowVersion,
                flight.CreatedByUserId,
                flight.CreatedAtUtc,
                flight.HasBeenEditedByAnotherUser,
                CustomerCode = flight.FlightNumber == null ? null : flight.FlightNumber.CustomerCode,
                ArrivalFlightNumber = flight.FlightNumber == null ? null : flight.FlightNumber.ArrivalFlightNumber,
                DepartureFlightNumber = flight.FlightNumber == null ? null : flight.FlightNumber.DepartureFlightNumber,
                CustomerIataCode = flight.Customer.IataCode,
                CustomerName = flight.Customer.Name,
                flight.Customer.CustomerId,
                StationIataCode = flight.Station.IataCode,
                flight.Station.StationId,
                OperationTypeName = flight.OperationType!.Name,
                ScheduledArrivalUtc = flight.Schedule.Sta,
                ScheduledDepartureUtc = flight.Schedule.Std,
                flight.IsFlight,
                ToolCount = flight.Tools.Count,
                MaterialCount = flight.Materials.Count,
                GeneralSupportCount = flight.GeneralSupports.Count,
                ScheduledLocalDate = flight.Schedule.LocalDate,
                match.IsAdHocFlight,
                match.IsPerLanding,
                IsDiscoveryOnly = flight.IsFlight && discoveryStaffId != null && !match.IsAdHocFlight && !match.IsPerLanding &&
                    !flight.AssignedEmployees.Any(assignment => assignment.Employee.StaffMemberId == discoveryStaffId),
                match.IsOnCall,
                match.ActualArrivalUtc,
                match.ActualDepartureUtc,
                CanceledAtUtc = cancellation == null ? null : cancellation.CanceledAtUtc,
                CancellationType = cancellation == null ? null : cancellation.Type,
                ReturnedToRampUtc = flight.ReturnToRamps.Where(ramp => ramp.DepartureDetails == null)
                    .Select(ramp => (DateTimeOffset?)ramp.ArrivalDetails.ArrivedAtUtc).FirstOrDefault(),
                AircraftTypeModel = flight.AircraftType == null ? null : flight.AircraftType!.Model,
                match.HasArrivalSubmission,
                match.HasDepartureSubmission,
                match.HasCancellationSubmission,
                match.HasWorkOrderRecords,
                ServiceRecordCount = flight.ServiceRecords.Count,
                TaskRecordCount = flight.TaskRecords.Count,
                HasOpenServiceRecords = flight.ServiceRecords.Any(service => service.Window.ToUtc == null),
                HasOpenTaskRecords = flight.TaskRecords.Any(task => task.Window.ToUtc == null),
                flight.ApprovalStatus,
                flight.ApprovedByDisplayName,
                flight.ApprovedAtUtc,
                flight.ApprovedReturnToRampSequence,
                flight.ApprovalNumber,
                match.Status
            };

        var items = await query.ToListAsync(cancellationToken);
        ILookup<Guid, string>? assignedEmployeeNames = null;
        IReadOnlyDictionary<Guid, string>? creatorNames = null;
        if (!workOrdersOnly)
        {
            var flightIds = items.Select(item => item.Id).ToArray();
            var assigned = await flights.Where(flight => flightIds.Contains(flight.Id))
                .SelectMany(flight => flight.AssignedEmployees)
                .OrderBy(assignment => assignment.Employee.FullName)
                .ThenBy(assignment => assignment.Employee.StaffMemberId)
                .Select(assignment => new { assignment.FlightId, assignment.Employee.FullName })
                .ToListAsync(cancellationToken);
            assignedEmployeeNames = assigned.ToLookup(assignment => assignment.FlightId, assignment => assignment.FullName);
            creatorNames = await FlightWorkAttribution.NamesAsync(userNames, items.Select(item => (Guid?)item.CreatedByUserId), cancellationToken);
        }

        var customerIds = items.Select(item => item.CustomerId).Distinct().ToArray();
        var versions = await logos.GetLogoVersionsAsync(customerIds, cancellationToken);
        var stations = await masterData.GetStationsAsync(items.Select(item => item.StationId).Distinct().ToArray(), cancellationToken);
        var stationTimeZones = stations.ToDictionary(station => station.Id, station => station.TimeZoneId);
        if (items.Any(item => !stationTimeZones.TryGetValue(item.StationId, out var zone) || string.IsNullOrWhiteSpace(zone)))
            return Error.Failure("Flight data could not be loaded. Please try again.", "Operations.Flight.StationDataUnavailable");

        return items.Select(item => new FlightListItemDto(
            item.Id, item.CustomerCode == null && item.ArrivalFlightNumber == null && item.DepartureFlightNumber == null
                ? null : FlightNumber.Format(item.CustomerCode, item.ArrivalFlightNumber, item.DepartureFlightNumber),
            item.CustomerIataCode, item.CustomerName, item.StationIataCode,
            item.OperationTypeName, item.ScheduledArrivalUtc, item.ScheduledDepartureUtc, item.IsPerLanding,
            stationTimeZones[item.StationId], item.AircraftTypeModel, item.CustomerId,
            versions.TryGetValue(item.CustomerId, out var version) ? version : CustomerLogoVersions.None,
            item.StationId, item.HasArrivalSubmission, item.HasDepartureSubmission, item.HasCancellationSubmission,
            item.Status.ToString(), item.ApprovalStatus, item.ApprovedByDisplayName, item.ApprovedAtUtc,
            item.ApprovedReturnToRampSequence, item.ApprovalNumber, item.IsAdHocFlight, item.ActualArrivalUtc,
            item.ReturnedToRampUtc, item.IsOnCall, item.HasWorkOrderRecords || item.HasCancellationSubmission, item.ActualDepartureUtc,
            item.CanceledAtUtc, item.HasWorkOrderRecords, item.CancellationType?.ToString(),
            item.ServiceRecordCount, item.TaskRecordCount, item.HasOpenServiceRecords, item.HasOpenTaskRecords,
            CanDelete: !item.IsDiscoveryOnly && user is not null && FlightDeletionAccess.CanDelete(portalScope, user, item.CreatedByUserId,
                item.HasBeenEditedByAnotherUser, item.HasWorkOrderRecords || item.HasCancellationSubmission),
            AssignedEmployeeNames: assignedEmployeeNames?[item.Id].ToArray(),
            IsDiscoveryOnly: item.IsDiscoveryOnly, IsFlight: item.IsFlight,
            ToolCount: item.ToolCount, MaterialCount: item.MaterialCount, GeneralSupportCount: item.GeneralSupportCount,
            ScheduledLocalDate: item.ScheduledLocalDate,
            CreatedByDisplayName: creatorNames?.GetValueOrDefault(item.CreatedByUserId),
            CreatedAtUtc: workOrdersOnly ? null : item.CreatedAtUtc,
            RowVersion: workOrdersOnly ? null : Convert.ToBase64String(item.RowVersion),
            CustomerCode: item.CustomerCode, ArrivalFlightNumber: item.ArrivalFlightNumber,
            DepartureFlightNumber: item.DepartureFlightNumber)).ToList();
    }
}

public sealed record GetFlightByIdQuery(Guid Id) : IQuery<FlightDetailDto>;

public sealed class GetFlightByIdQueryHandler(IOperationsDbContext db, IOperationsScope scope, IMasterDataReader masterData,
    IUserDisplayNameReader? userNames = null, IUserContext? user = null)
    : IQueryHandler<GetFlightByIdQuery, FlightDetailDto>
{
    public async Task<Result<FlightDetailDto>> Handle(GetFlightByIdQuery request, CancellationToken cancellationToken)
    {
        var flight = await db.Flights.AsNoTracking().AsSplitQuery()
            .Include(f => f.PlannedServices)
            .Include(f => f.Tools)
            .Include(f => f.Materials)
            .Include(f => f.GeneralSupports)
            .Include(f => f.AssignedEmployees)
            .Include(f => f.ArrivalSubmissions)
            .Include(f => f.DepartureSubmissions)
            .Include(f => f.CancellationSubmissions)
            .Include(f => f.ReturnToRamps)
            .Include(f => f.ServiceRecords).ThenInclude(s => s.Performers)
            .Include(f => f.ServiceRecords).ThenInclude(s => s.Attachments)
            .Include(f => f.TaskRecords).ThenInclude(t => t.Performers)
            .Include(f => f.TaskRecords).ThenInclude(t => t.Tools)
            .Include(f => f.TaskRecords).ThenInclude(t => t.Materials)
            .Include(f => f.TaskRecords).ThenInclude(t => t.GeneralSupports)
            .Include(f => f.TaskRecords).ThenInclude(t => t.Attachments)
            .FirstOrDefaultAsync(f => f.Id == request.Id, cancellationToken);
        if (flight is null)
            return Error.NotFound("Flight not found.", "Operations.Flight.NotFound");

        var scopeResult = await scope.ResolveAsync(cancellationToken);
        if (scopeResult.IsFailure)
            return scopeResult.Error;
        var access = scopeResult.Value.EnsureFlightAccess(flight);
        if (access.IsFailure)
            return access.Error;

        var station = await masterData.GetStationAsync(flight.Station.StationId, cancellationToken);
        if (station is null || string.IsNullOrWhiteSpace(station.TimeZoneId))
            return Error.Failure("Flight data could not be loaded. Please try again.", "Operations.Flight.StationDataUnavailable");
        var names = await FlightWorkAttribution.NamesAsync(userNames, FlightWorkAttribution.UserIds(flight), cancellationToken);
        return FlightDetails.Map(flight, station.TimeZoneId, userDisplayNames: names) with
        {
            CanEditSchedule = flight.EnsureScheduleAllowsEdit().IsSuccess,
            CanDelete = FlightDeletionAccess.CanDelete(scopeResult.Value, user, flight)
        };
    }
}

internal static class FlightDetails
{
    internal static FlightDetailDto MapAdministrator(Flight flight, string stationTimeZoneId,
        IReadOnlyDictionary<Guid, string> names, bool canCorrect, Guid currentUserId, bool canDelete, bool canReview = true)
    {
        var canSaveWork = canCorrect && flight.CancellationSubmissions.Count == 0;
        var canSaveActuals = canCorrect && !flight.CancellationSubmissions.Any(item => item.IsOwnedBy(null, currentUserId));
        var canSaveCancellation = canCorrect && flight.ServiceRecords.Count == 0 && flight.TaskRecords.Count == 0 &&
            flight.ReturnToRamps.Count == 0 && !flight.HasFlightResources && !flight.NonFlightWorkOrderSubmittedAtUtc.HasValue &&
            (flight.CancellationSubmissions.Count > 0 || !flight.HasSubmittedActuals(null, currentUserId));
        return Map(flight, stationTimeZoneId,
            canSaveArrival: canSaveActuals,
            canSaveDeparture: canSaveActuals,
            canSaveCancellation: canSaveCancellation,
            canSaveServices: canSaveWork,
            currentUserId: currentUserId,
            canSaveTasks: canSaveWork,
            userDisplayNames: names, canEditFlightDetails: canCorrect && flight.AdHocCreationFingerprint is not null,
            creatorOnlyWorkDelete: true, unrestrictedServices: true, canReview: canReview, canDelete: canDelete);
    }

    internal static FlightDetailDto MapOperational(Flight flight, string stationTimeZoneId, MobileFlightScopeContext actor,
        bool canOperate, IReadOnlyList<Guid> allowedServiceIds, IReadOnlyDictionary<Guid, string> names, bool portalOnly,
        bool canDelete, bool canReview = false)
    {
        var staffId = actor.StaffMemberId;
        var ownCancellation = flight.CancellationSubmissions.Any(item => item.SubmittedByEmployee?.StaffMemberId == staffId);
        var ownWork = flight.ArrivalSubmissions.Any(item => item.SubmittedByEmployee?.StaffMemberId == staffId) ||
            flight.DepartureSubmissions.Any(item => item.SubmittedByEmployee?.StaffMemberId == staffId);
        var canSaveWork = canOperate && flight.CancellationSubmissions.Count == 0;
        var canSaveCancellation = canOperate && !ownWork && flight.ServiceRecords.Count == 0 && flight.TaskRecords.Count == 0 &&
            !flight.HasFlightResources && !flight.NonFlightWorkOrderSubmittedAtUtc.HasValue && (!portalOnly || flight.ReturnToRamps.Count == 0);
        return Map(flight, stationTimeZoneId, staffId, canOperate && !ownCancellation, canOperate && !ownCancellation,
            canSaveCancellation, canSaveWork && allowedServiceIds.Count > 0, actor.UserId, allowedServiceIds,
            canSaveWork, names,
            canEditFlightDetails: canOperate && (!portalOnly || flight.AdHocCreationFingerprint is not null),
            creatorOnlyWorkDelete: portalOnly, legacyStaffAttribution: !portalOnly, canReview: canReview, canDelete: canDelete);
    }

    public static FlightDetailDto Map(Flight flight, string stationTimeZoneId, Guid? currentStaffMemberId = null, bool canSaveArrival = false, bool canSaveDeparture = false, bool canSaveCancellation = false, bool canSaveServices = false, Guid? currentUserId = null, IReadOnlyList<Guid>? allowedServiceIds = null, bool canSaveTasks = false, IReadOnlyDictionary<Guid, string>? userDisplayNames = null, bool canEditFlightDetails = false, bool creatorOnlyWorkDelete = false, bool unrestrictedServices = false, bool legacyStaffAttribution = false, bool canReview = false, bool canDelete = false)
    {
        var canSaveReturnsToRamp = flight.IsFlight && canSaveTasks && flight.CancellationSubmissions.Count == 0 && flight.DepartureSubmissions.Count > 0;
        var canShare = canSaveTasks && flight.CancellationSubmissions.Count == 0 && currentStaffMemberId.HasValue &&
            flight.IsFlight && !flight.IsAdHoc && !flight.IsPerLanding;
        if (flight.IsApprovalLocked)
        {
            canSaveArrival = false;
            canSaveDeparture = false;
            canSaveCancellation = false;
            canSaveServices = false;
            canSaveTasks = false;
            canEditFlightDetails = false;
        }

        var unassigned = currentStaffMemberId is { } staffId && FlightSearchPolicy.IsUnassignedRegular(flight, staffId);
        return new(flight.Id, flight.FlightNumber?.Value,
            flight.Customer.CustomerId, flight.Customer.IataCode, flight.Customer.Name,
            flight.Station.StationId, flight.Station.IataCode, flight.Station.Name,
            flight.OperationType?.OperationTypeId, flight.OperationType?.Name,
            flight.AircraftType?.AircraftTypeId, flight.AircraftType?.Model,
            flight.Schedule.Sta, flight.Schedule.Std, flight.IsPerLanding,
            flight.PlannedServices.Select(service => new PlannedServiceDto(service.Service.ServiceId,
                service.Service.Name, service.IsAircraftPerLanding)).ToList(),
            flight.AssignedEmployees.Select(employee => new AssignedEmployeeDto(employee.Employee.StaffMemberId,
                employee.Employee.FullName, employee.Employee.EmployeeId)).ToList(),
            flight.CreatedAtUtc, flight.UpdatedAtUtc, Convert.ToBase64String(flight.RowVersion), stationTimeZoneId,
            flight.ArrivalSubmissions.OrderBy(a => a.CreatedAtUtc).ThenBy(a => a.Id).Select(item => FlightArrivalSubmissionDto.Map(item, userDisplayNames, legacyStaffAttribution)).ToList(),
            currentStaffMemberId, canSaveArrival, flight.CancellationSubmissions.Count > 0,
            flight.DepartureSubmissions.OrderBy(d => d.CreatedAtUtc).ThenBy(d => d.Id).Select(item => FlightDepartureSubmissionDto.Map(item, userDisplayNames, legacyStaffAttribution)).ToList(), canSaveDeparture,
            flight.CancellationSubmissions.OrderBy(c => c.CreatedAtUtc).ThenBy(c => c.Id)
                .Select(c => FlightCancellationSubmissionDto.Map(c, userDisplayNames, legacyStaffAttribution)).ToList(), canSaveCancellation,
            flight.Services.OrderBy(s => s.CreatedAtUtc).ThenBy(s => s.Id).Select(s => FlightServiceDto.Map(s, currentUserId, canSaveServices && (unrestrictedServices || allowedServiceIds?.Contains(s.Service.ServiceId) == true),
                userDisplayNames?.GetValueOrDefault(s.CreatedByUserId), s.EndedByUserId is { } closer ? userDisplayNames?.GetValueOrDefault(closer) : null,
                s.UpdatedByUserId is { } updater ? userDisplayNames?.GetValueOrDefault(updater) : null,
                creatorOnlyDelete: creatorOnlyWorkDelete)).ToList(),
            canSaveServices, allowedServiceIds, flight.Tasks.OrderBy(t => t.CreatedAtUtc).ThenBy(t => t.Id).Select(t => FlightTaskDto.Map(t, currentUserId, canSaveTasks,
                userDisplayNames?.GetValueOrDefault(t.CreatedByUserId), t.EndedByUserId is { } closer ? userDisplayNames?.GetValueOrDefault(closer) : null,
                t.UpdatedByUserId is { } updater ? userDisplayNames?.GetValueOrDefault(updater) : null,
                creatorOnlyDelete: creatorOnlyWorkDelete)).ToList(), canSaveTasks,
            flight.CreatedByUserId, userDisplayNames?.GetValueOrDefault(flight.CreatedByUserId),
            canEditFlightDetails && currentUserId is { } userId && flight.CanEditAdHocDetails(userId),
            flight.IsAdHoc, unassigned, canSaveServices, canSaveTasks,
            flight.ReturnToRamps.OrderBy(r => r.Sequence).Select(r => FlightReturnToRampDto.Map(flight, r, currentUserId,
                canSaveReturnsToRamp && flight.EnsureApprovalAllowsReturnToRamp(r.Id).IsSuccess,
                allowedServiceIds, userDisplayNames, creatorOnlyWorkDelete, unrestrictedServices)).ToList(),
            canSaveReturnsToRamp, flight.LastReturnToRampSequence, canShare,
            flight.ApprovalStatus, flight.ApprovedByDisplayName, flight.ApprovedAtUtc, flight.ApprovedReturnToRampSequence,
            canReview && flight.ApprovalStatus != FlightApprovalStatus.Approved,
            canReview && flight.ApprovalStatus == FlightApprovalStatus.Approved,
            flight.ApprovalNumber, IsAutoClosed: flight.IsAutoClosed, IsFlight: flight.IsFlight,
            Tools: FlightResources.MapTools(flight), Materials: FlightResources.MapMaterials(flight),
            GeneralSupports: FlightResources.MapGeneralSupports(flight),
            CanSaveFlightResources: canSaveTasks && flight.CancellationSubmissions.Count == 0,
            NonFlightWorkOrderSubmittedAtUtc: flight.NonFlightWorkOrderSubmittedAtUtc, ScheduledLocalDate: flight.Schedule.LocalDate,
            CanDelete: canDelete, CustomerCode: flight.FlightNumber?.CustomerCode,
            ArrivalFlightNumber: flight.FlightNumber?.ArrivalFlightNumber, DepartureFlightNumber: flight.FlightNumber?.DepartureFlightNumber);
    }
}

internal sealed record FlightListFilter(
    string? Search,
    Guid? StationId,
    Guid? CustomerId,
    Guid? OperationTypeId,
    DateTimeOffset? FromUtc,
    DateTimeOffset? ToUtc,
    bool SearchWorkOrderNumber = false,
    DateOnly? FromLocalDate = null,
    DateOnly? ToLocalDate = null,
    Guid? CreatedByUserId = null);

internal static class FlightListQuery
{
    internal sealed class ReportMatch
    {
        public required Flight Flight { get; init; }
        public bool HasArrivalSubmission { get; init; }
        public bool HasDepartureSubmission { get; init; }
        public DateTimeOffset? ActualArrivalUtc { get; init; }
        public DateTimeOffset? ActualDepartureUtc { get; init; }
        public bool HasCancellationSubmission { get; init; }
        public bool HasWorkOrderRecords { get; init; }
        public bool HasOperationalRecords { get; init; }
        public bool IsAdHocFlight { get; init; }
        public bool IsPerLanding { get; init; }
        public bool IsOnCall { get; init; }
        public FlightReportStatus Status { get; init; }
    }

    internal static IQueryable<ReportMatch> MatchPortalRegister(IQueryable<Flight> flights, string? sort,
        FlightListType type, IReadOnlyList<FlightReportStatus>? statuses, DateTimeOffset now, bool? hasOperationalRecords,
        WorkOrderStatusFilter? workOrderStatus, bool workOrdersOnly)
    {
        var matches = MatchReportFilters(ApplySort(flights, sort), type, statuses, now, hasOperationalRecords, workOrderStatus);
        if (!workOrdersOnly)
            return matches;

        matches = matches.Where(item => item.HasOperationalRecords || item.Flight.IsAutoClosed ||
            item.Flight.AdHocCreationFingerprint != null);
        if (!string.IsNullOrWhiteSpace(sort))
            return matches;

        // Only unworked ad hoc drafts sort ahead of issued and recorded orders.
        return matches.OrderByDescending(item => !item.HasOperationalRecords && !item.Flight.IsAutoClosed
                ? (DateTimeOffset?)item.Flight.CreatedAtUtc : null)
            .ThenByDescending(item => item.Flight.Schedule.Sta).ThenBy(item => item.Flight.Id);
    }

    internal static IQueryable<ReportMatch> MatchReportFilters(IQueryable<Flight> flights, FlightListType type,
        IReadOnlyList<FlightReportStatus>? statuses, DateTimeOffset now, bool? hasOperationalRecords,
        WorkOrderStatusFilter? workOrderStatus)
    {
        var dueSoonBy = now.AddMinutes(30);
        // Mobile excludes auto-closed flights. Keep the remaining status rules in sync with Android.
        var query =
            from flight in flights
            let hasArrival = flight.ArrivalSubmissions.Any()
            let hasDeparture = flight.DepartureSubmissions.Any()
            let hasCancellation = flight.CancellationSubmissions.Any()
            let hasWorkOrder = hasArrival || hasDeparture ||
                flight.ServiceRecords.Any() || flight.TaskRecords.Any() || flight.ReturnToRamps.Any() ||
                flight.NonFlightWorkOrderSubmittedAtUtc != null || flight.Tools.Any() || flight.Materials.Any() || flight.GeneralSupports.Any()
            let isAdHoc = flight.AdHocCreationFingerprint != null ||
                flight.IsFlight && flight.OperationType!.OperationTypeId == WellKnownMasterDataIds.AdHocOperationType
            let isPerLanding = flight.PlannedServices.Any(service => service.Service.ServiceId == WellKnownMasterDataIds.AircraftPerLandingService)
            select new ReportMatch
            {
                Flight = flight,
                HasArrivalSubmission = hasArrival,
                HasDepartureSubmission = hasDeparture,
                ActualArrivalUtc = flight.ArrivalSubmissions.OrderByDescending(arrival => arrival.IsAccepted)
                    .ThenBy(arrival => arrival.CreatedAtUtc).ThenBy(arrival => arrival.Id)
                    .Select(arrival => (DateTimeOffset?)arrival.Details.Ata).FirstOrDefault(),
                ActualDepartureUtc = flight.DepartureSubmissions.OrderByDescending(departure => departure.IsAccepted)
                    .ThenBy(departure => departure.CreatedAtUtc).ThenBy(departure => departure.Id)
                    .Select(departure => (DateTimeOffset?)departure.Details.Atd).FirstOrDefault(),
                HasCancellationSubmission = hasCancellation,
                HasWorkOrderRecords = hasWorkOrder,
                HasOperationalRecords = hasWorkOrder || hasCancellation,
                IsAdHocFlight = isAdHoc,
                IsPerLanding = isPerLanding,
                IsOnCall = flight.IsFlight && !isAdHoc && isPerLanding && flight.ServiceRecords.Any(),
                Status = flight.IsAutoClosed ? FlightReportStatus.AutoClosed
                    : hasCancellation && (hasArrival || hasDeparture || flight.ReturnToRamps.Any()) ? FlightReportStatus.Conflict
                    : hasCancellation ? FlightReportStatus.Canceled
                    : flight.ReturnToRamps.Any(ramp => ramp.DepartureDetails == null) ? FlightReportStatus.ReturnedToRamp
                    : hasDeparture ? FlightReportStatus.Departed
                    : hasArrival ? FlightReportStatus.OnGround
                    : flight.IsFlight && flight.Schedule.Sta <= now ? FlightReportStatus.ArrivalNotRecorded
                    : flight.IsFlight && flight.Schedule.Sta <= dueSoonBy ? FlightReportStatus.DueSoon
                    : FlightReportStatus.Scheduled
            };

        query = type switch
        {
            FlightListType.Scheduled => query.Where(item => item.Flight.IsFlight && !item.IsAdHocFlight && !item.IsPerLanding),
            FlightListType.PerLanding => query.Where(item => item.Flight.IsFlight && !item.IsAdHocFlight && item.IsPerLanding && !item.IsOnCall),
            FlightListType.OnCall => query.Where(item => item.IsOnCall),
            FlightListType.AdHoc => query.Where(item => item.Flight.IsFlight && item.IsAdHocFlight),
            FlightListType.NonFlights => query.Where(item => !item.Flight.IsFlight),
            _ => query
        };
        if (statuses is { Count: > 0 })
            query = query.Where(item => statuses.Contains(item.Status));
        if (hasOperationalRecords is { } required)
            query = query.Where(item => item.HasOperationalRecords == required);
        if (workOrderStatus is { } orderStatus)
        {
            var conflictsOnly = orderStatus == WorkOrderStatusFilter.Conflict;
            // Work Orders also flags work records paired with cancellation, even when the flight's operational status is Canceled.
            query = query.Where(item => (item.Status == FlightReportStatus.Conflict ||
                (item.HasCancellationSubmission && item.HasWorkOrderRecords)) == conflictsOnly);
            query = orderStatus switch
            {
                WorkOrderStatusFilter.NotApproved => query.Where(item => item.Flight.ApprovalStatus == FlightApprovalStatus.NotApproved),
                WorkOrderStatusFilter.Approved => query.Where(item => item.Flight.ApprovalStatus == FlightApprovalStatus.Approved),
                WorkOrderStatusFilter.Unlocked => query.Where(item => item.Flight.ApprovalStatus == FlightApprovalStatus.Unlocked),
                WorkOrderStatusFilter.AutoClosed => query.Where(item => item.Flight.IsAutoClosed),
                _ => query
            };
        }
        return query;
    }

    internal static async Task<(DateOnly? From, DateOnly? To)> LocalDateBoundsAsync(IMasterDataReader masterData,
        Guid? stationId, DateTimeOffset? from, DateTimeOffset? to, CancellationToken cancellationToken)
    {
        if (from is null && to is null) return (null, null);
        var zone = TimeZoneInfo.Utc;
        if (stationId is { } id && await masterData.GetStationAsync(id, cancellationToken) is { } station &&
            TimeZoneInfo.TryFindSystemTimeZoneById(station.TimeZoneId, out var stationZone))
            zone = stationZone;
        return (LocalDate(from), LocalDate(to));

        DateOnly? LocalDate(DateTimeOffset? time) => time is { } boundary
            ? DateOnly.FromDateTime(TimeZoneInfo.ConvertTime(boundary, zone).DateTime)
            : null;
    }

    public static IQueryable<Flight> ApplyScopeAndFilters(
        IQueryable<Flight> query,
        OperationsScopeContext scope,
        FlightListFilter filter,
        DateTimeOffset? searchAtUtc = null)
    {
        // Station staff see same-station Per-Landing and scratch Ad Hoc flights and flights
        // assigned to them. Holders of view-station see every flight at their station.
        if (!scope.HasGlobalReadAccess && scope.StationId.HasValue)
            query = searchAtUtc is { } asOfUtc
                ? FlightSearchPolicy.ApplyPortalScope(query, scope, asOfUtc)
                : ApplyPortalVisibility(query, scope);
        else if (filter.StationId is { } filterStation)
            query = query.Where(f => f.Station.StationId == filterStation);

        if (filter.CustomerId is { } customer)
            query = query.Where(f => f.Customer.CustomerId == customer);
        if (filter.OperationTypeId is { } operationType)
            query = query.Where(f => f.OperationType!.OperationTypeId == operationType);
        if (filter.CreatedByUserId is { } creator)
            query = query.Where(f => f.CreatedByUserId == creator);
        if (filter.FromUtc is { } from)
        {
            var day = filter.FromLocalDate ?? DateOnly.FromDateTime(from.DateTime);
            query = query.Where(f => (f.Schedule.Sta ?? (!f.IsFlight ? f.Schedule.Std : null)) >= from ||
                !f.IsFlight && f.Schedule.LocalDate >= day);
        }
        if (filter.ToUtc is { } to)
        {
            var day = filter.ToLocalDate ?? DateOnly.FromDateTime(to.DateTime);
            query = query.Where(f => (f.Schedule.Sta ?? (!f.IsFlight ? f.Schedule.Std : null)) <= to ||
                !f.IsFlight && f.Schedule.LocalDate <= day);
        }
        return ApplySearch(query, filter.Search, filter.SearchWorkOrderNumber);
    }

    internal static IQueryable<Flight> ApplyPortalVisibility(IQueryable<Flight> query, OperationsScopeContext scope)
    {
        if (scope.HasGlobalReadAccess)
            return query;

        var stationId = scope.StationId;
        query = query.Where(f => f.Station.StationId == stationId);
        if (scope.CanViewStationWide)
            return query;

        var staffId = scope.StaffMemberId;
        return query.Where(f =>
            !f.IsFlight || f.AdHocCreationFingerprint != null ||
            f.PlannedServices.Any(p => p.Service.ServiceId == WellKnownMasterDataIds.AircraftPerLandingService) ||
            f.AssignedEmployees.Any(e => e.Employee.StaffMemberId == staffId));
    }

    public static IQueryable<Flight> ApplySearch(IQueryable<Flight> query, string? search, bool searchWorkOrderNumber = false)
    {
        if (SearchFilter.Term(search) is { } term)
        {
            var compactFlightTerm = CompactFlightSearchTerm(term);
            var flightIdTerm = ParseFlightIdSearchTerm(term);
            var hasFlightIdTerm = flightIdTerm.HasValue;
            var flightId = flightIdTerm.GetValueOrDefault();
            query = query.Where(f =>
                (hasFlightIdTerm && f.Id == flightId) ||
                (searchWorkOrderNumber && f.ApprovalNumber != null && f.ApprovalNumber.ToLower().Contains(term)) ||
                f.Customer.Name.ToLower().Contains(term) ||
                (compactFlightTerm != "" && f.FlightNumber != null &&
                    (((f.FlightNumber.CustomerCode ?? "") + f.FlightNumber.ArrivalFlightNumber +
                        (f.FlightNumber.DepartureFlightNumber == null ? "" : "/" + f.FlightNumber.DepartureFlightNumber))
                        .ToLower().Contains(compactFlightTerm) ||
                    ((f.FlightNumber.CustomerCode ?? "") + f.FlightNumber.DepartureFlightNumber)
                        .ToLower().Contains(compactFlightTerm))));
        }

        return query;
    }

    public static IOrderedQueryable<Flight> ApplySort(IQueryable<Flight> query, string? sort)
    {
        if (SortSpec.Parse(sort) is not { } spec)
            return DefaultSort(query);

        return spec.Field switch
        {
            "flightnumber" => spec.Descending
                ? query.OrderByDescending(f => f.FlightNumber!.CustomerCode)
                    .ThenByDescending(f => f.FlightNumber!.ArrivalFlightNumber)
                    .ThenByDescending(f => f.FlightNumber!.DepartureFlightNumber).ThenByDescending(f => f.Id)
                : query.OrderBy(f => f.FlightNumber!.CustomerCode)
                    .ThenBy(f => f.FlightNumber!.ArrivalFlightNumber)
                    .ThenBy(f => f.FlightNumber!.DepartureFlightNumber).ThenBy(f => f.Id),
            "customername" => spec.Descending
                ? query.OrderByDescending(f => f.Customer.Name).ThenByDescending(f => f.Id)
                : query.OrderBy(f => f.Customer.Name).ThenBy(f => f.Id),
            "stationiata" or "stationiatacode" => spec.Descending
                ? query.OrderByDescending(f => f.Station.IataCode).ThenByDescending(f => f.Id)
                : query.OrderBy(f => f.Station.IataCode).ThenBy(f => f.Id),
            "operationtypename" => spec.Descending
                ? query.OrderByDescending(f => f.OperationType!.Name).ThenByDescending(f => f.Id)
                : query.OrderBy(f => f.OperationType!.Name).ThenBy(f => f.Id),
            "scheduledarrivalutc" => spec.Descending
                ? query.OrderByDescending(f => f.Schedule.Sta).ThenByDescending(f => f.Id)
                : query.OrderBy(f => f.Schedule.Sta).ThenBy(f => f.Id),
            "scheduleddepartureutc" => spec.Descending
                ? query.OrderByDescending(f => f.Schedule.Std).ThenByDescending(f => f.Id)
                : query.OrderBy(f => f.Schedule.Std).ThenBy(f => f.Id),
            "workordernumber" => spec.Descending
                ? query.OrderByDescending(f => f.ApprovalNumber).ThenByDescending(f => f.Id)
                : query.OrderBy(f => f.ApprovalNumber).ThenBy(f => f.Id),
            "approvalstatus" => spec.Descending
                ? query.OrderByDescending(f => f.ApprovalStatus).ThenByDescending(f => f.Id)
                : query.OrderBy(f => f.ApprovalStatus).ThenBy(f => f.Id),
            "approvedatutc" => spec.Descending
                ? query.OrderByDescending(f => f.ApprovedAtUtc).ThenByDescending(f => f.Id)
                : query.OrderBy(f => f.ApprovedAtUtc).ThenBy(f => f.Id),
            _ => DefaultSort(query)
        };
    }

    private static IOrderedQueryable<Flight> DefaultSort(IQueryable<Flight> query) =>
        query.OrderByDescending(f => f.Schedule.Sta).ThenBy(f => f.Id);

    internal static string CompactFlightSearchTerm(string term) =>
        term.Replace("-", string.Empty).Replace(" ", string.Empty);

    internal static Guid? ParseFlightIdSearchTerm(string term)
    {
        if (Guid.TryParse(term, out var flightId))
            return flightId;

        var compactTerm = CompactFlightSearchTerm(term);
        return compactTerm.Length == 32 && Guid.TryParseExact(compactTerm, "N", out flightId)
            ? flightId
            : null;
    }
}
