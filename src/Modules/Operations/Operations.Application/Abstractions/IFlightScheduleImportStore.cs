using BuildingBlocks.Domain.Results;
using Operations.Domain.Flights;

namespace Operations.Application.Abstractions;

public sealed record FlightScheduleImportKey(
    Guid StationId, Guid CustomerId, string Number, DateTimeOffset ArrivalUtc, DateTimeOffset DepartureUtc);

public sealed record FlightScheduleImportCandidate(int Row, FlightScheduleImportKey Key, Flight Flight);

public sealed record FlightScheduleImportSaveResult(
    IReadOnlySet<FlightScheduleImportKey> Matches,
    IReadOnlyList<int> SavedRows,
    IReadOnlyList<int> PreviouslyImportedRows);

public interface IFlightScheduleImportStore
{
    /// <summary>Checks exact identities and saves atomically. For an identified attempt, skips matching rows and acknowledges prior saves.</summary>
    public Task<Result<FlightScheduleImportSaveResult>> CheckAndSaveAsync(
        IReadOnlyCollection<FlightScheduleImportKey> keys,
        IReadOnlyList<FlightScheduleImportCandidate> candidates,
        IReadOnlyDictionary<int, Guid>? attemptFlightIds,
        CancellationToken cancellationToken);
}
