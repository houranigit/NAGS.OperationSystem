using BuildingBlocks.Domain.Results;
using Operations.Domain.Flights;

namespace Operations.Application.Abstractions;

public sealed record FlightScheduleImportKey(
    Guid StationId, Guid CustomerId, DateTimeOffset ArrivalUtc);

public sealed record FlightScheduleImportCandidate(int Row, FlightScheduleImportKey Key, Flight Flight);

public sealed record FlightScheduleImportMatch(Guid[] FlightIds, bool IsWarning, int? NearbyRow = null);

public sealed record FlightScheduleImportSaveResult(
    IReadOnlyDictionary<FlightScheduleImportKey, FlightScheduleImportMatch> Matches,
    IReadOnlyList<int> SavedRows,
    IReadOnlyList<int> PreviouslyImportedRows,
    string? ArrivalWarningConfirmation);

public interface IFlightScheduleImportStore
{
    /// <summary>Checks arrivals and saves atomically. A ready-row attempt skips exact matches and acknowledges prior saves.</summary>
    public Task<Result<FlightScheduleImportSaveResult>> CheckAndSaveAsync(
        IReadOnlyCollection<FlightScheduleImportKey> keys,
        IReadOnlyList<FlightScheduleImportCandidate> candidates,
        IReadOnlyDictionary<int, Guid>? attemptFlightIds,
        bool save,
        string? arrivalWarningConfirmation,
        CancellationToken cancellationToken);
}
