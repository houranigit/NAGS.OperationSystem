using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Domain.Results;
using MasterData.Contracts.Readers;
using Microsoft.EntityFrameworkCore;
using Operations.Application.Abstractions;
using Operations.Application.Authorization;
using Operations.Application.Contracts;
using Operations.Domain.Flights;
using Operations.Domain.ValueObjects;

namespace Operations.Application.Features.Flights;

public sealed record GetFlightsExportQuery(
    string? Search,
    Guid? StationId,
    Guid? CustomerId,
    Guid? OperationTypeId,
    DateTimeOffset? FromUtc,
    DateTimeOffset? ToUtc,
    string? Sort,
    IReadOnlyList<FlightReportStatus>? Statuses,
    FlightListType FlightType,
    bool IncludeManpower,
    bool? HasOperationalRecords = null,
    WorkOrderStatusFilter? WorkOrderStatus = null,
    bool WorkOrdersOnly = false,
    Guid? CreatedByUserId = null) : IQuery<IReadOnlyList<FlightExportRowDto>>;

public sealed class GetFlightsExportQueryHandler(
    IOperationsDbContext db, IOperationsScope scope, IMasterDataReader masterData, TimeProvider clock)
    : IQueryHandler<GetFlightsExportQuery, IReadOnlyList<FlightExportRowDto>>
{
    public async Task<Result<IReadOnlyList<FlightExportRowDto>>> Handle(GetFlightsExportQuery request, CancellationToken ct)
    {
        var resolved = await scope.ResolveAsync(ct);
        if (resolved.IsFailure)
            return resolved.Error;

        var now = clock.GetUtcNow();
        var dateFilters = await FlightListQuery.LocalDateBoundsAsync(masterData, resolved.Value.StationId ?? request.StationId,
            request.FromUtc, request.ToUtc, ct);
        var visible = FlightListQuery.ApplyScopeAndFilters(db.Flights.AsNoTracking(), resolved.Value,
            new FlightListFilter(request.Search, request.StationId, request.CustomerId, request.OperationTypeId,
                request.FromUtc, request.ToUtc, SearchWorkOrderNumber: request.WorkOrdersOnly || request.HasOperationalRecords is true,
                FromLocalDate: dateFilters.From, ToLocalDate: dateFilters.To, CreatedByUserId: request.CreatedByUserId), now);
        var matches = FlightListQuery.MatchPortalRegister(visible, request.Sort, request.FlightType, request.Statuses,
            now, request.HasOperationalRecords, request.WorkOrderStatus, request.WorkOrdersOnly);
        return await new FlightExportRows(masterData).LoadAsync(visible, matches, request.IncludeManpower, ct);
    }
}

internal sealed class FlightExportRows(IMasterDataReader masterData)
{
    internal async Task<Result<IReadOnlyList<FlightExportRowDto>>> LoadAsync(
        IQueryable<Flight> visible, IQueryable<FlightListQuery.ReportMatch> sortedMatches, bool includeManpower, CancellationToken ct)
    {
        var matches = await sortedMatches.Select(item => new
        {
            item.Flight.Id,
            item.Status,
            item.IsPerLanding,
            item.HasArrivalSubmission,
            item.HasDepartureSubmission,
            item.HasCancellationSubmission,
            HasRamps = item.Flight.ReturnToRamps.Any(),
            HasServices = item.Flight.ServiceRecords.Any(),
            HasTasks = item.Flight.TaskRecords.Any(),
            HasResources = item.Flight.Tools.Any() || item.Flight.Materials.Any() || item.Flight.GeneralSupports.Any()
        }).ToListAsync(ct);
        if (matches.Count == 0)
            return Array.Empty<FlightExportRowDto>();

        // Keep the original visibility predicate on every read. A single collection parameter
        // avoids expanding the full export into thousands of SQL parameters per command.
        var ids = matches.Select(match => match.Id).ToArray();
        var selected = visible.Where(flight => EF.Parameter(ids).Contains(flight.Id));
        var query = selected.AsSplitQuery();
        if (matches.Any(match => match.HasArrivalSubmission))
            query = query.Include(flight => flight.ArrivalSubmissions);
        if (matches.Any(match => match.HasDepartureSubmission))
            query = query.Include(flight => flight.DepartureSubmissions);
        if (matches.Any(match => match.HasCancellationSubmission))
            query = query.Include(flight => flight.CancellationSubmissions);
        if (matches.Any(match => match.HasRamps))
            query = query.Include(flight => flight.ReturnToRamps);
        if (matches.Any(match => match.HasServices))
            query = query.Include(flight => flight.ServiceRecords).ThenInclude(service => service.Performers);
        if (matches.Any(match => match.HasTasks))
            query = query.Include(flight => flight.TaskRecords).ThenInclude(task => task.Performers);
        var flights = await query.ToDictionaryAsync(flight => flight.Id, ct);

        // Preserve the split query's flight ordering for the two ID lists used by Excel.
        // Only the IDs and display names are needed, even for large station rosters.
        var planning = visible.Where(flight => ids.Contains(flight.Id));
        var services = await planning.SelectMany(flight => flight.PlannedServices)
            .OrderBy(service => service.FlightId)
            .Select(service => new { service.FlightId, service.Service.ServiceId, service.Service.Name })
            .ToListAsync(ct);
        var employees = await planning.SelectMany(flight => flight.AssignedEmployees)
            .OrderBy(assignment => assignment.FlightId)
            .Select(assignment => new { assignment.FlightId, assignment.Employee.StaffMemberId, assignment.Employee.FullName })
            .ToListAsync(ct);
        var planned = services.ToLookup(item => item.FlightId, item => (item.ServiceId, item.Name));
        var assigned = employees.ToLookup(item => item.FlightId, item => (item.StaffMemberId, item.FullName));
        var resources = matches.Any(match => match.HasResources || match.HasTasks)
            ? await LoadResourcesAsync(selected, ct) : null;

        var stations = await masterData.GetStationsAsync(flights.Values.Select(flight => flight.Station.StationId).Distinct().ToArray(), ct);
        var stationZones = stations.ToDictionary(station => station.Id, station => station.TimeZoneId);
        if (flights.Values.Any(flight => !stationZones.TryGetValue(flight.Station.StationId, out var zone) || string.IsNullOrWhiteSpace(zone)))
            return Error.Failure("Flight data could not be loaded. Please try again.", "Operations.Flight.StationDataUnavailable");

        var manpower = includeManpower ? await LoadManpowerTypesAsync(flights.Values, ct) : null;
        return matches.Where(match => flights.ContainsKey(match.Id)).Select(match =>
        {
            var flight = flights[match.Id];
            return MapRow(flight, stationZones[flight.Station.StationId], match.Status, match.IsPerLanding, manpower,
                planned[flight.Id], assigned[flight.Id], resources);
        }).ToArray();
    }

    // A resource ID can occur on multiple tasks and directly on a flight. Keep each
    // occurrence and its owner, and combine the six matching projections with UNION ALL.
    private enum ResourceKind { FlightTool, FlightMaterial, FlightSupport, TaskTool, TaskMaterial, TaskSupport }

    private static async Task<ILookup<(Guid, ResourceKind), FlightExportResourceUsageDto>> LoadResourcesAsync(
        IQueryable<Flight> flights, CancellationToken ct)
    {
        var tasks = flights.SelectMany(f => f.TaskRecords);
        var rows = await flights.SelectMany(f => f.Tools)
            .Select(t => new { Owner = t.FlightId, Kind = ResourceKind.FlightTool, Id = t.Tool.ToolId,
                t.Tool.Name, t.Tool.CalculationType, t.Usage.Quantity, t.Usage.FromUtc, t.Usage.ToUtc })
            .Concat(flights.SelectMany(f => f.Materials)
                .Select(m => new { Owner = m.FlightId, Kind = ResourceKind.FlightMaterial, Id = m.Material.MaterialId,
                    m.Material.Name, m.Material.CalculationType, m.Usage.Quantity, m.Usage.FromUtc, m.Usage.ToUtc }))
            .Concat(flights.SelectMany(f => f.GeneralSupports)
                .Select(g => new { Owner = g.FlightId, Kind = ResourceKind.FlightSupport, Id = g.GeneralSupport.GeneralSupportId,
                    g.GeneralSupport.Name, g.GeneralSupport.CalculationType, g.Usage.Quantity, g.Usage.FromUtc, g.Usage.ToUtc }))
            .Concat(tasks.SelectMany(t => t.Tools)
                .Select(t => new { Owner = t.FlightTaskId, Kind = ResourceKind.TaskTool, Id = t.Tool.ToolId,
                    t.Tool.Name, t.Tool.CalculationType, t.Usage.Quantity, t.Usage.FromUtc, t.Usage.ToUtc }))
            .Concat(tasks.SelectMany(t => t.Materials)
                .Select(m => new { Owner = m.FlightTaskId, Kind = ResourceKind.TaskMaterial, Id = m.Material.MaterialId,
                    m.Material.Name, m.Material.CalculationType, m.Usage.Quantity, m.Usage.FromUtc, m.Usage.ToUtc }))
            .Concat(tasks.SelectMany(t => t.GeneralSupports)
                .Select(g => new { Owner = g.FlightTaskId, Kind = ResourceKind.TaskSupport, Id = g.GeneralSupport.GeneralSupportId,
                    g.GeneralSupport.Name, g.GeneralSupport.CalculationType, g.Usage.Quantity, g.Usage.FromUtc, g.Usage.ToUtc }))
            .ToListAsync(ct);
        return rows.ToLookup(row => (row.Owner, row.Kind), row =>
            new FlightExportResourceUsageDto(row.Id, row.Name, row.CalculationType, row.Quantity, row.FromUtc, row.ToUtc));
    }

    internal static FlightExportRowDto MapRow(Flight flight, string stationZone, FlightReportStatus status, bool isPerLanding,
        IReadOnlyDictionary<Guid, string>? manpower) =>
        MapRow(flight, stationZone, status, isPerLanding, manpower,
            flight.PlannedServices.Select(s => (s.Service.ServiceId, s.Service.Name)),
            flight.AssignedEmployees.Select(a => (a.Employee.StaffMemberId, a.Employee.FullName)), null);

    private static FlightExportRowDto MapRow(Flight flight, string stationZone, FlightReportStatus status, bool isPerLanding,
        IReadOnlyDictionary<Guid, string>? manpower, IEnumerable<(Guid Id, string Name)> planned,
        IEnumerable<(Guid Id, string Name)> assigned, ILookup<(Guid, ResourceKind), FlightExportResourceUsageDto>? resources) =>
        new(flight.Id, flight.FlightNumber?.Value ?? string.Empty, flight.Customer.IataCode, flight.Customer.Name, flight.Station.IataCode,
            flight.Station.Name, flight.OperationType?.Name ?? string.Empty, flight.Schedule.Sta, flight.Schedule.Std, stationZone,
            status.ToString(), isPerLanding, Names(planned.Select(item => item.Name)),
            Names(assigned.Select(item => item.Name)), MapWork(flight, manpower, resources))
        {
            CustomerId = flight.Customer.CustomerId,
            StationId = flight.Station.StationId,
            OperationTypeId = flight.OperationType?.OperationTypeId,
            PlannedServiceIds = planned.Select(item => item.Id).Distinct().ToArray(),
            AssignedStaffMemberIds = assigned.Select(item => item.Id).Distinct().ToArray()
        };

    private static ApprovedWorkOrderExportDto? MapWork(Flight flight, IReadOnlyDictionary<Guid, string>? manpower,
        ILookup<(Guid, ResourceKind), FlightExportResourceUsageDto>? resources)
    {
        var tools = resources?[(flight.Id, ResourceKind.FlightTool)].ToArray()
            ?? flight.Tools.Select(item => Resource(item.Tool.ToolId, item.Tool.Name, item.Usage)).ToArray();
        var materials = resources?[(flight.Id, ResourceKind.FlightMaterial)].ToArray()
            ?? flight.Materials.Select(item => Resource(item.Material.MaterialId, item.Material.Name, item.Usage)).ToArray();
        var generalSupports = resources?[(flight.Id, ResourceKind.FlightSupport)].ToArray()
            ?? flight.GeneralSupports.Select(item => Resource(item.GeneralSupport.GeneralSupportId, item.GeneralSupport.Name, item.Usage)).ToArray();
        if (!flight.HasOperationalRecords() && flight.ApprovalNumber is null &&
            tools.Length == 0 && materials.Length == 0 && generalSupports.Length == 0)
            return null;

        var arrival = flight.ArrivalSubmissions.OrderByDescending(item => item.IsAccepted)
            .ThenBy(item => item.CreatedAtUtc).ThenBy(item => item.Id).FirstOrDefault()?.Details;
        var departure = flight.DepartureSubmissions.OrderByDescending(item => item.IsAccepted)
            .ThenBy(item => item.CreatedAtUtc).ThenBy(item => item.Id).FirstOrDefault()?.Details;
        var cancellation = flight.CancellationSubmissions.OrderByDescending(item => item.IsAccepted)
            .ThenBy(item => item.CreatedAtUtc).ThenBy(item => item.Id).FirstOrDefault()?.Details;
        var ramps = flight.ReturnToRamps.ToDictionary(ramp => ramp.Id, ramp =>
            new FlightExportReturnToRampContextDto(ramp.Id, ramp.Sequence, ramp.ArrivalDetails.ArrivedAtUtc,
                ramp.DepartureDetails?.DepartedAtUtc, Details(ramp.ArrivalDetails.Remarks, ramp.DepartureDetails?.Remarks)));

        var services = flight.ServiceRecords.OrderBy(service => service.Window.FromUtc).ThenBy(service => service.Id)
            .Select(service => new FlightExportServiceDetailDto(service.Id, service.Service.ServiceId, service.Service.Name,
                service.Window.FromUtc, service.Window.ToUtc, Names(service.Performers.Select(person => person.Employee.FullName)),
                service.Notes, service.ReturnToRampId is { } ramp ? ramps.GetValueOrDefault(ramp) : null)).ToArray();
        var tasks = flight.TaskRecords.OrderBy(task => task.Window.FromUtc).ThenBy(task => task.Id)
            .Select(task => new FlightExportTaskDetailDto(task.Id, task.TaskType.ToString(), task.Notes ?? task.AtaChapter?.Title,
                task.Window.FromUtc, task.Window.ToUtc, Names(task.Performers.Select(person => person.Employee.FullName)),
                resources?[(task.Id, ResourceKind.TaskTool)].ToArray()
                    ?? task.Tools.Select(item => Resource(item.Tool.ToolId, item.Tool.Name, item.Usage)).ToArray(),
                resources?[(task.Id, ResourceKind.TaskMaterial)].ToArray()
                    ?? task.Materials.Select(item => Resource(item.Material.MaterialId, item.Material.Name, item.Usage)).ToArray(),
                resources?[(task.Id, ResourceKind.TaskSupport)].ToArray()
                    ?? task.GeneralSupports.Select(item => Resource(item.GeneralSupport.GeneralSupportId, item.GeneralSupport.Name, item.Usage)).ToArray(),
                task.ReturnToRampId is { } ramp ? ramps.GetValueOrDefault(ramp) : null)).ToArray();

        return new(flight.ApprovalNumber, flight.FlightNumber?.Value ?? string.Empty, arrival?.Ata, departure?.Atd,
            arrival?.AircraftType.Manufacturer, arrival?.AircraftType.Model, arrival?.AircraftTailNumber,
            Names(services.Select(service => service.ServiceName)),
            Names(tools.Concat(tasks.SelectMany(task => task.Tools)).Select(item => item.Name)),
            Names(materials.Concat(tasks.SelectMany(task => task.Materials)).Select(item => item.Name)),
            Names(generalSupports.Concat(tasks.SelectMany(task => task.GeneralSupports)).Select(item => item.Name)),
            Details(arrival?.Remarks, departure?.Remarks, cancellation?.Remarks))
        {
            AircraftTypeId = arrival?.AircraftType.AircraftTypeId,
            WorkOrderStatus = flight.ApprovalStatus.ToString(),
            ServiceDetails = services,
            TaskDetails = tasks,
            Tools = tools,
            Materials = materials,
            GeneralSupports = generalSupports,
            TaskNames = Names(tasks.Select(task => string.IsNullOrWhiteSpace(task.Description)
                ? task.TaskType : $"{task.TaskType} - {task.Description}")),
            ManpowerDetails = manpower is null ? [] : Performers(flight).OrderBy(person => person.Window.FromUtc)
                .ThenBy(person => person.Window.ToUtc).ThenBy(person => person.StaffMemberId)
                .Select(person => new FlightExportManpowerDetailDto(manpower.GetValueOrDefault(person.StaffMemberId) ?? string.Empty,
                    person.Window.FromUtc, person.Window.ToUtc)).ToArray()
        };
    }

    private async Task<IReadOnlyDictionary<Guid, string>> LoadManpowerTypesAsync(IEnumerable<Flight> flights, CancellationToken ct)
    {
        var ids = flights.SelectMany(Performers).Select(person => person.StaffMemberId).Distinct().ToArray();
        if (ids.Length == 0)
            return new Dictionary<Guid, string>();

        var staff = await masterData.GetStaffMembersAsync(ids, ct);
        var typeIds = staff.Select(person => person.ManpowerTypeId).Distinct().ToArray();
        var types = (await masterData.GetManpowerTypesAsync(typeIds, ct)).ToDictionary(type => type.Id, type => type.Name);
        return staff.Where(person => types.ContainsKey(person.ManpowerTypeId))
            .ToDictionary(person => person.Id, person => types[person.ManpowerTypeId]);
    }

    private static IEnumerable<(Guid StaffMemberId, TimeWindow Window)> Performers(Flight flight) =>
        flight.ServiceRecords.SelectMany(service => service.Performers.Select(person => (person.Employee.StaffMemberId, person.Window)))
            .Concat(flight.TaskRecords.SelectMany(task => task.Performers.Select(person => (person.Employee.StaffMemberId, person.Window))));

    private static FlightExportResourceUsageDto Resource(Guid id, string name, ResourceUsage usage) =>
        new(id, name, usage.CalculationType, usage.Quantity, usage.FromUtc, usage.ToUtc);

    private static string[] Names(IEnumerable<string> names) => names.Distinct(StringComparer.OrdinalIgnoreCase)
        .Order(StringComparer.OrdinalIgnoreCase).ToArray();

    private static string? Details(params string?[] details)
    {
        var text = string.Join("\n", details.Where(detail => !string.IsNullOrWhiteSpace(detail)).Distinct());
        return text.Length == 0 ? null : text;
    }
}
