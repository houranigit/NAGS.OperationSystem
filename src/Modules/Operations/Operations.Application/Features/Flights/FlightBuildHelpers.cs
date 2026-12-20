using BuildingBlocks.Domain.Results;
using Operations.Application.Common;
using Operations.Domain.ValueObjects;

namespace Operations.Application.Features.Flights;

/// <summary>Resolves and validates the common set of flight references and value objects.</summary>
internal static class FlightBuildHelpers
{
    internal sealed record BuiltFlight(
        CustomerSnapshot Customer,
        StationSnapshot Station,
        OperationTypeSnapshot? OperationType,
        FlightNumber? FlightNumber,
        ScheduledTime Schedule,
        AircraftTypeSnapshot? AircraftType,
        IReadOnlyList<ServiceSnapshot> PlannedServices);

    internal sealed record BuiltFlightReferences(
        CustomerSnapshot Customer,
        StationSnapshot Station,
        OperationTypeSnapshot? OperationType,
        FlightNumber? FlightNumber,
        AircraftTypeSnapshot? AircraftType,
        IReadOnlyList<ServiceSnapshot> PlannedServices);

    internal static async Task<Result<BuiltFlight>> BuildAsync(
        MasterDataResolver resolver,
        Guid customerId,
        Guid stationId,
        Guid? operationTypeId,
        Guid? aircraftTypeId,
        string? customerCode,
        string? arrivalFlightNumber,
        string? departureFlightNumber,
        DateTimeOffset? scheduledArrivalUtc,
        DateTimeOffset? scheduledDepartureUtc,
        IReadOnlyList<Guid> plannedServiceIds,
        CancellationToken cancellationToken, bool isFlight = true)
    {
        var references = await BuildReferencesAsync(resolver, customerId, stationId, operationTypeId,
            aircraftTypeId, customerCode, arrivalFlightNumber, departureFlightNumber, plannedServiceIds, cancellationToken, isFlight);
        if (references.IsFailure)
            return references.Error;

        return BuildWithSchedule(references.Value, scheduledArrivalUtc, scheduledDepartureUtc, isFlight);
    }

    internal static async Task<Result<BuiltFlightReferences>> BuildReferencesAsync(
        MasterDataResolver resolver,
        Guid customerId,
        Guid stationId,
        Guid? operationTypeId,
        Guid? aircraftTypeId,
        string? customerCode,
        string? arrivalFlightNumber,
        string? departureFlightNumber,
        IReadOnlyList<Guid> plannedServiceIds,
        CancellationToken cancellationToken, bool isFlight = true)
    {
        var customer = await resolver.CustomerAsync(customerId, cancellationToken);
        if (customer.IsFailure)
            return customer.Error;

        var station = await resolver.StationAsync(stationId, cancellationToken);
        if (station.IsFailure)
            return station.Error;

        var operationType = await ResolveOperationTypeAsync(resolver, operationTypeId, isFlight, cancellationToken);
        if (operationType.IsFailure)
            return operationType.Error;

        var aircraft = await ResolveAircraftTypeAsync(resolver, aircraftTypeId, isFlight, cancellationToken);
        if (aircraft.IsFailure)
            return aircraft.Error;

        var number = ResolveNumber(customerCode, arrivalFlightNumber, departureFlightNumber, isFlight);
        if (number.IsFailure)
            return number.Error;

        var services = await resolver.ServicesAsync(plannedServiceIds, cancellationToken);
        if (services.IsFailure)
            return services.Error;

        return new BuiltFlightReferences(customer.Value, station.Value, operationType.Value, number.Value, aircraft.Value, services.Value);
    }

    internal static Result<BuiltFlight> BuildWithSchedule(
        BuiltFlightReferences references,
        DateTimeOffset? scheduledArrivalUtc,
        DateTimeOffset? scheduledDepartureUtc, bool isFlight = true, DateOnly? localDate = null)
    {
        var schedule = ScheduledTime.Create(scheduledArrivalUtc, scheduledDepartureUtc, isFlight, localDate);
        if (schedule.IsFailure)
            return schedule.Error;

        return new BuiltFlight(
            Copy(references.Customer),
            Copy(references.Station),
            references.OperationType is null ? null : Copy(references.OperationType),
            references.FlightNumber?.Copy(),
            schedule.Value,
            references.AircraftType is null ? null : Copy(references.AircraftType),
            CopyServices(references.PlannedServices));
    }

    internal static async Task<Result<OperationTypeSnapshot?>> ResolveOperationTypeAsync(MasterDataResolver resolver,
        Guid? operationTypeId, bool isFlight, CancellationToken ct)
    {
        if (operationTypeId is null)
            return isFlight ? Error.Validation("Select an operation type.", "Operations.Flight.OperationTypeRequired") :
                Result.Success<OperationTypeSnapshot?>(null);
        var operation = await resolver.OperationTypeAsync(operationTypeId.Value, ct);
        return operation.IsFailure ? operation.Error : operation.Value;
    }

    internal static async Task<Result<AircraftTypeSnapshot?>> ResolveAircraftTypeAsync(MasterDataResolver resolver,
        Guid? aircraftTypeId, bool isFlight, CancellationToken ct)
    {
        if (isFlight && (aircraftTypeId is null || aircraftTypeId == Guid.Empty))
            return Error.Validation("Aircraft type is required.", "Operations.Flight.AircraftTypeRequired");

        return await resolver.AircraftTypeAsync(aircraftTypeId, ct);
    }

    internal static Result<FlightNumber?> ResolveNumber(string? customerCode, string? arrivalFlightNumber,
        string? departureFlightNumber, bool isFlight)
    {
        if (!isFlight && string.IsNullOrEmpty(customerCode) &&
            string.IsNullOrEmpty(arrivalFlightNumber) && string.IsNullOrEmpty(departureFlightNumber))
            return Result.Success<FlightNumber?>(null);

        var parsed = FlightNumber.Create(customerCode, arrivalFlightNumber, departureFlightNumber, isFlight);
        return parsed.IsFailure ? parsed.Error : parsed.Value;
    }

    internal static IReadOnlyList<StaffMemberSnapshot> CopyStaffMembers(IReadOnlyList<StaffMemberSnapshot> employees) =>
        employees.Select(e => new StaffMemberSnapshot(e.StaffMemberId, e.FullName, e.EmployeeId)).ToList();

    private static CustomerSnapshot Copy(CustomerSnapshot snapshot) =>
        new(snapshot.CustomerId, snapshot.IataCode, snapshot.Name);

    private static StationSnapshot Copy(StationSnapshot snapshot) =>
        new(snapshot.StationId, snapshot.IataCode, snapshot.Name);

    private static OperationTypeSnapshot Copy(OperationTypeSnapshot snapshot) =>
        new(snapshot.OperationTypeId, snapshot.Name);

    private static AircraftTypeSnapshot Copy(AircraftTypeSnapshot snapshot) =>
        new(snapshot.AircraftTypeId, snapshot.Manufacturer, snapshot.Model);

    private static IReadOnlyList<ServiceSnapshot> CopyServices(IReadOnlyList<ServiceSnapshot> services)
    {
        var copies = new List<ServiceSnapshot>(services.Count);
        foreach (var service in services)
            copies.Add(new ServiceSnapshot(service.ServiceId, service.Name));
        return copies;
    }
}
