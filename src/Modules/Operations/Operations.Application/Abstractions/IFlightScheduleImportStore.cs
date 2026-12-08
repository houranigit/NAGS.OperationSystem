using BuildingBlocks.Domain.Results;
using Operations.Domain.Flights;

namespace Operations.Application.Abstractions;

public sealed record FlightScheduleImportKey(
    Guid StationId, Guid CustomerId, string Number, DateTimeOffset ArrivalUtc, DateTimeOffset DepartureUtc);

public interface IFlightScheduleImportStore
{
    /// <summary>Checks exact schedule identities and writes the entire batch only if no matches exist.</summary>
    public Task<Result<IReadOnlySet<FlightScheduleImportKey>>> CheckAndSaveAsync(
        IReadOnlyCollection<FlightScheduleImportKey> keys,
        IReadOnlyCollection<Flight> flightsToSave,
        CancellationToken cancellationToken);
}
