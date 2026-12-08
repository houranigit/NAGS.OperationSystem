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
            // The update lock prevents concurrent imports from both passing the duplicate check.
            var matches = keys.Count == 0
                ? new HashSet<FlightScheduleImportKey>()
                : await FindMatchesAsync(keys, forWrite: transaction is not null, cancellationToken);

            var previouslyImported = new HashSet<int>();
            IReadOnlyList<FlightScheduleImportCandidate> accepted = candidates;
            if (attemptFlightIds is not null)
            {
                previouslyImported = await FindPreviousRowsAsync(attemptFlightIds, cancellationToken);
                accepted = candidates
                    .Where(candidate => !previouslyImported.Contains(candidate.Row) && !matches.Contains(candidate.Key))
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
        catch (SqlException ex) when (ex.Number == 1205)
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

    private async Task<IReadOnlySet<FlightScheduleImportKey>> FindMatchesAsync(
        IReadOnlyCollection<FlightScheduleImportKey> keys,
        bool forWrite,
        CancellationToken cancellationToken)
    {
        var lockHint = forWrite ? " WITH (UPDLOCK)" : string.Empty;
        // One JSON parameter keeps the exact tuple lookup within SQL Server's parameter limit.
        var sql = $$"""
            SELECT f.[StationId], f.[CustomerId], f.[FlightNumber] AS [Number],
                   f.[ScheduledArrivalUtc] AS [ArrivalUtc], f.[ScheduledDepartureUtc] AS [DepartureUtc]
            FROM [operations].[flights] AS f{{lockHint}}
            INNER JOIN OPENJSON({0}) WITH (
                [StationId] uniqueidentifier,
                [CustomerId] uniqueidentifier,
                [Number] nvarchar(12),
                [ArrivalUtc] datetimeoffset(7),
                [DepartureUtc] datetimeoffset(7)
            ) AS requested ON requested.[StationId] = f.[StationId]
                AND requested.[CustomerId] = f.[CustomerId]
                AND requested.[Number] = f.[FlightNumber] COLLATE Latin1_General_100_CI_AS
                AND requested.[ArrivalUtc] = f.[ScheduledArrivalUtc]
                AND requested.[DepartureUtc] = f.[ScheduledDepartureUtc]
            WHERE f.[IsFlight] = 1
            """;
        var persisted = await db.Database.SqlQueryRaw<FlightScheduleImportKey>(sql, JsonSerializer.Serialize(keys))
            .ToListAsync(cancellationToken);
        return persisted.Select(key => key with { Number = key.Number.ToUpperInvariant() }).Intersect(keys).ToHashSet();
    }

    private static Error ImportConflict() => Error.Conflict(
        "The schedule changed while the workbook was checked. Try again.",
        "Operations.FlightImport.ConcurrentChange");
}
