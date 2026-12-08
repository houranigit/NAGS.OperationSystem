namespace MasterData.Contracts.Readers;

public sealed record FlightSchedulingStation(Guid Id, string IataCode, string Name, string TimeZoneId);
public sealed record FlightSchedulingCustomer(Guid Id, string? IataCode, string Name);
public sealed record FlightSchedulingOption(Guid Id, string Name);
public sealed record FlightSchedulingAircraftType(Guid Id, string Manufacturer, string Model);

public sealed record FlightSchedulingCatalog(
    IReadOnlyList<FlightSchedulingStation> Stations,
    IReadOnlyList<FlightSchedulingCustomer> Customers,
    IReadOnlyList<FlightSchedulingOption> Services,
    IReadOnlyList<FlightSchedulingOption> OperationTypes,
    IReadOnlyList<FlightSchedulingAircraftType> AircraftTypes);

/// <summary>Reads active scheduling options with the caller's MasterData lookup access and scope.</summary>
public interface IFlightSchedulingCatalogReader
{
    public bool CanReadOptions { get; }
    public Task<FlightSchedulingCatalog?> ReadAsync(CancellationToken cancellationToken);
}
