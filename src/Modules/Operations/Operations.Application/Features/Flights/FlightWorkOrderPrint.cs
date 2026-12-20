using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Domain.Results;
using MasterData.Contracts.Readers;
using Microsoft.EntityFrameworkCore;
using Operations.Application.Abstractions;
using Operations.Application.Authorization;
using Operations.Application.Common;
using Operations.Application.Contracts;
using Operations.Domain.Flights;
using Operations.Domain.ValueObjects;

namespace Operations.Application.Features.Flights;

public interface IFlightWorkOrderPdfRenderer
{
    public WorkOrderPrintFile Render(WorkOrderPrintDto source);
}

public sealed record GetFlightWorkOrderPrintQuery(Guid Id, bool MobileOnly = false) : IQuery<WorkOrderPrintDto>;

public sealed class GetFlightWorkOrderPrintQueryHandler(IOperationsDbContext db, IOperationsScope scope, IMobileFlightScope mobileScope,
    FlightWorkOrderPrintSource printSource, TimeProvider? clock = null)
    : IQueryHandler<GetFlightWorkOrderPrintQuery, WorkOrderPrintDto>
{
    public async Task<Result<WorkOrderPrintDto>> Handle(GetFlightWorkOrderPrintQuery request, CancellationToken ct)
    {
        var flights = db.Flights.AsNoTracking();
        IQueryable<Flight> visible;
        if (request.MobileOnly)
        {
            var resolved = await mobileScope.ResolveAsync(ct);
            if (resolved.IsFailure)
                return resolved.Error;
            visible = MobileFlightQuery.ApplyReadScope(flights, resolved.Value);
        }
        else
        {
            var resolved = await scope.ResolveAsync(ct);
            if (resolved.IsFailure)
                return resolved.Error;
            visible = FlightSearchPolicy.ApplyPortalScope(flights, resolved.Value, (clock ?? TimeProvider.System).GetUtcNow());
        }

        var flight = (await FlightDetailReads.LoadAsync(visible.Where(f => f.Id == request.Id), ct)).SingleOrDefault();
        if (flight is null)
            return Error.NotFound("Flight not found.", "Operations.Flight.NotFound");

        return await printSource.BuildAsync(flight, ct);
    }
}

public sealed class FlightWorkOrderPrintSource(IMasterDataReader masterData, IFileStorage storage)
{
    public async Task<Result<WorkOrderPrintDto>> BuildAsync(Flight flight, CancellationToken ct)
    {
        var station = await masterData.GetStationAsync(flight.Station.StationId, ct);
        if (station is null || !TimeZoneInfo.TryFindSystemTimeZoneById(station.TimeZoneId, out var zone))
            return Error.Failure("Flight data could not be loaded. Please try again.", "Operations.Flight.StationDataUnavailable");

        var arrival = flight.ArrivalSubmissions.OrderByDescending(item => item.IsAccepted)
            .ThenBy(item => item.CreatedAtUtc).ThenBy(item => item.Id).FirstOrDefault()?.Details;
        var departure = flight.DepartureSubmissions.OrderByDescending(item => item.IsAccepted)
            .ThenBy(item => item.CreatedAtUtc).ThenBy(item => item.Id).FirstOrDefault()?.Details;
        var aircraft = arrival?.AircraftType ?? flight.AircraftType;
        var manpower = await LoadManpowerTypesAsync(flight, ct);
        var work = new WorkOrderPrintDetailsDto
        {
            ActualArrivalUtc = arrival?.Ata,
            ActualDepartureUtc = departure?.Atd,
            ArrivalRemarks = arrival?.Remarks,
            DepartureRemarks = departure?.Remarks,
            ServiceLines = Services(flight, null, manpower),
            Tasks = Tasks(flight, null, manpower),
            Resources = Resources(
                flight.Tools.Select(item => (item.Tool.Name, item.Usage, item.Notes)),
                flight.Materials.Select(item => (item.Material.Name, item.Usage, item.Notes)),
                flight.GeneralSupports.Select(item => (item.GeneralSupport.Name, item.Usage, item.Notes))),
            CustomerSignatureContent = await ReadSignatureAsync(departure?.CustomerSignature, ct)
        };

        var ramps = new List<WorkOrderPrintDetailsDto>();
        foreach (var ramp in flight.ReturnToRamps.OrderBy(item => item.Sequence))
        {
            ramps.Add(new WorkOrderPrintDetailsDto
            {
                ReturnToRampSequence = ramp.Sequence,
                ActualArrivalUtc = ramp.ArrivalDetails.ArrivedAtUtc,
                ActualDepartureUtc = ramp.DepartureDetails?.DepartedAtUtc,
                ArrivalRemarks = ramp.ArrivalDetails.Remarks,
                DepartureRemarks = ramp.DepartureDetails?.Remarks,
                ServiceLines = Services(flight, ramp.Id, manpower),
                Tasks = Tasks(flight, ramp.Id, manpower),
                CustomerSignatureContent = await ReadSignatureAsync(ramp.DepartureDetails?.CustomerSignature, ct)
            });
        }

        return new WorkOrderPrintDto(flight.Station.IataCode, flight.Station.Name, flight.Customer.Name, zone, work)
        {
            ApprovalNumber = flight.ApprovalNumber,
            FlightNumber = flight.FlightNumber?.Value,
            OperationTypeName = flight.OperationType?.Name,
            AircraftManufacturer = aircraft?.Manufacturer,
            AircraftModel = aircraft?.Model,
            AircraftTailNumber = arrival?.AircraftTailNumber,
            ScheduledArrivalUtc = flight.Schedule.Sta,
            ScheduledDepartureUtc = flight.Schedule.Std,
            ReturnToRamps = ramps
        };
    }

    private async Task<IReadOnlyDictionary<Guid, string>> LoadManpowerTypesAsync(Flight flight, CancellationToken ct)
    {
        var ids = flight.ServiceRecords.SelectMany(item => item.Performers.Select(person => person.Employee.StaffMemberId))
            .Concat(flight.TaskRecords.SelectMany(item => item.Performers.Select(person => person.Employee.StaffMemberId)))
            .Distinct().ToArray();
        if (ids.Length == 0)
            return new Dictionary<Guid, string>();

        var staff = await masterData.GetStaffMembersAsync(ids, ct);
        var atStation = staff.Where(item => item.StationId == flight.Station.StationId).ToList();
        var typeIds = atStation.Select(item => item.ManpowerTypeId).Distinct().ToArray();
        var names = (await masterData.GetManpowerTypesAsync(typeIds, ct)).ToDictionary(type => type.Id, type => type.Name);
        return atStation.Where(item => names.ContainsKey(item.ManpowerTypeId))
            .ToDictionary(item => item.Id, item => names[item.ManpowerTypeId]);
    }

    private async Task<byte[]?> ReadSignatureAsync(CustomerSignature? signature, CancellationToken ct)
    {
        if (signature is null)
            return null;

        try
        {
            await using var stream = await storage.OpenAsync(signature.StorageKey, ct);
            if (stream is null)
                return null;

            using var memory = new MemoryStream();
            await stream.CopyToAsync(memory, ct);
            return memory.ToArray();
        }
        catch (FileNotFoundException) { return null; }
        catch (DirectoryNotFoundException) { return null; }
    }

    private static IReadOnlyList<WorkOrderServiceLineDto> Services(
        Flight flight, Guid? ramp, IReadOnlyDictionary<Guid, string> manpower) =>
        flight.ServiceRecords.Where(item => item.ReturnToRampId == ramp)
            .OrderBy(item => item.Window.FromUtc).ThenBy(item => item.Window.ToUtc)
            .ThenBy(item => item.Service.Name, StringComparer.OrdinalIgnoreCase).ThenBy(item => item.Id)
            .Select(item => new WorkOrderServiceLineDto(item.Service.Name, item.Window.ToUtc - item.Window.FromUtc,
                Performers(item.Performers.Select(person => (person.Employee, person.Window)), manpower),
                item.Notes)).ToList();

    private static IReadOnlyList<WorkOrderTaskDto> Tasks(
        Flight flight, Guid? ramp, IReadOnlyDictionary<Guid, string> manpower) =>
        flight.TaskRecords.Where(item => item.ReturnToRampId == ramp)
            .OrderBy(item => item.Window.FromUtc).ThenBy(item => item.Window.ToUtc).ThenBy(item => item.TaskType).ThenBy(item => item.Id)
            .Select(item => new WorkOrderTaskDto(item.TaskType.ToString(), item.AtaChapter?.Code, item.AtaChapter?.Title,
                item.Window.ToUtc - item.Window.FromUtc,
                Performers(item.Performers.Select(person => (person.Employee, person.Window)), manpower),
                item.Notes, Resources(
                    item.Tools.Select(resource => (resource.Tool.Name, resource.Usage, resource.Notes)),
                    item.Materials.Select(resource => (resource.Material.Name, resource.Usage, resource.Notes)),
                    item.GeneralSupports.Select(resource => (resource.GeneralSupport.Name, resource.Usage, resource.Notes))))).ToList();

    private static IReadOnlyList<WorkOrderPrintPerformerDto> Performers(
        IEnumerable<(StaffMemberSnapshot Employee, TimeWindow Window)> rows, IReadOnlyDictionary<Guid, string> manpower) =>
        rows.OrderBy(item => item.Window.FromUtc).ThenBy(item => item.Window.ToUtc).ThenBy(item => item.Employee.StaffMemberId)
            .Select(item => new WorkOrderPrintPerformerDto(item.Employee.FullName,
                manpower.GetValueOrDefault(item.Employee.StaffMemberId), item.Window.ToUtc - item.Window.FromUtc)).ToList();

    private static IReadOnlyList<WorkOrderPrintResourceDto> Resources(
        IEnumerable<(string Name, ResourceUsage Usage, string? Notes)> tools,
        IEnumerable<(string Name, ResourceUsage Usage, string? Notes)> materials,
        IEnumerable<(string Name, ResourceUsage Usage, string? Notes)> supports)
    {
        static IEnumerable<WorkOrderPrintResourceDto> Project(string type,
            IEnumerable<(string Name, ResourceUsage Usage, string? Notes)> rows) =>
            rows.OrderBy(item => item.Name, StringComparer.OrdinalIgnoreCase)
                .Select(item => new WorkOrderPrintResourceDto(type, item.Name, item.Usage.Quantity,
                    item.Usage.ToUtc - item.Usage.FromUtc, item.Notes));

        return [.. Project("Tool", tools), .. Project("Material", materials), .. Project("General support", supports)];
    }
}
