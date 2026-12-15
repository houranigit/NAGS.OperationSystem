using System.Data;
using System.Text.Json;
using BuildingBlocks.Domain.Results;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using Operations.Application.Abstractions;

namespace Operations.Infrastructure.Persistence;

internal sealed class FlightScheduleImportStore(OperationsDbContext db) : IFlightScheduleImportStore
{
    public async Task<Result<FlightScheduleImportSaveResult>> CheckAndSaveAsync(
        IReadOnlyCollection<FlightScheduleImportKey> keys,
        IReadOnlyList<FlightScheduleImportCandidate> candidates,
        IReadOnlyDictionary<int, Guid>? attemptFlightIds,
        CancellationToken cancellationToken)
    {
        try
        {
            await using var transaction = candidates.Count == 0
                ? null
                : await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, cancellationToken);
            // Take the same locks as interactive scheduling in a consistent order.
            foreach (var pair in candidates.Select(c => (c.Key.StationId, c.Key.CustomerId)).Distinct().Order())
                await db.LockFlightArrivalsAsync(pair.StationId, pair.CustomerId, cancellationToken);

            var matches = keys.Count == 0
                ? new Dictionary<FlightScheduleImportKey, Guid[]>()
                : await FindMatchesAsync(keys, forWrite: transaction is not null, cancellationToken);

            var previouslyImported = new HashSet<int>();
            IReadOnlyList<FlightScheduleImportCandidate> accepted = candidates;
            if (attemptFlightIds is not null)
            {
                previouslyImported = await FindPreviousRowsAsync(attemptFlightIds, cancellationToken);
                accepted = candidates
                    .Where(candidate => !previouslyImported.Contains(candidate.Row) && !matches.ContainsKey(candidate.Key))
                    .ToArray();
            }
            else if (matches.Count > 0)
                accepted = [];

            if (accepted.Count > 0)
            {
                db.Flights.AddRange(accepted.Select(candidate => candidate.Flight));
                await db.SaveChangesAsync(cancellationToken);
                await transaction!.CommitAsync(cancellationToken);
            }

            return new FlightScheduleImportSaveResult(matches, accepted.Select(candidate => candidate.Row).ToArray(),
                previouslyImported.ToArray());
        }
        catch (SqlException ex) when (ex.Number is 1205 or 51001)
        {
            return ImportConflict();
        }
        catch (DbUpdateException ex) when (ex.InnerException is SqlException { Number: 1205 })
        {
            return ImportConflict();
        }
    }

    private async Task<HashSet<int>> FindPreviousRowsAsync(
        IReadOnlyDictionary<int, Guid> attemptFlightIds,
        CancellationToken cancellationToken)
    {
        if (attemptFlightIds.Count == 0)
            return [];

        // A reservation survives deletion, so a retry cannot recreate an already imported flight.
        var reserved = await db.Database.SqlQuery<Guid>($"""
            SELECT reservation.[FlightId] AS [Value]
            FROM [operations].[flight_id_reservations] AS reservation
            INNER JOIN OPENJSON({JsonSerializer.Serialize(attemptFlightIds.Values)})
                WITH ([FlightId] uniqueidentifier '$') AS requested ON requested.[FlightId] = reservation.[FlightId]
            """).ToListAsync(cancellationToken);
        var reservedIds = reserved.ToHashSet();
        return attemptFlightIds.Where(pair => reservedIds.Contains(pair.Value)).Select(pair => pair.Key).ToHashSet();
    }

    private sealed record StoredArrival(Guid Id, Guid StationId, Guid CustomerId, DateTimeOffset ArrivalUtc);

    private async Task<IReadOnlyDictionary<FlightScheduleImportKey, Guid[]>> FindMatchesAsync(
        IReadOnlyCollection<FlightScheduleImportKey> keys,
        bool forWrite,
        CancellationToken cancellationToken)
    {
        var lockHint = forWrite ? " WITH (UPDLOCK)" : string.Empty;
        // One JSON parameter keeps the exact tuple lookup within SQL Server's parameter limit.
        var sql = $$"""
            SELECT f.[Id], f.[StationId], f.[CustomerId], f.[ScheduledArrivalUtc] AS [ArrivalUtc]
            FROM [operations].[flights] AS f{{lockHint}}
            INNER JOIN OPENJSON({0}) WITH (
                [StationId] uniqueidentifier,
                [CustomerId] uniqueidentifier,
                [ArrivalUtc] datetimeoffset(7)
            ) AS requested ON requested.[StationId] = f.[StationId]
                AND requested.[CustomerId] = f.[CustomerId]
                AND requested.[ArrivalUtc] = f.[ScheduledArrivalUtc]
            WHERE f.[IsFlight] = 1
            ORDER BY f.[CreatedAtUtc], f.[Id]
            """;
        var persisted = await db.Database.SqlQueryRaw<StoredArrival>(sql, JsonSerializer.Serialize(keys))
            .ToListAsync(cancellationToken);
        return persisted.GroupBy(row => new FlightScheduleImportKey(row.StationId, row.CustomerId, row.ArrivalUtc))
            .ToDictionary(group => group.Key, group => group.Select(row => row.Id).ToArray());
    }

    private static Error ImportConflict() => Error.Conflict(
        "The schedule changed while the workbook was checked. Try again.",
        "Operations.FlightImport.ConcurrentChange");
}
