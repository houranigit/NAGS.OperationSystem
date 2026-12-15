using System.Data;
using System.Security.Cryptography;
using System.Text.Json;
using BuildingBlocks.Domain.Results;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using Operations.Application.Abstractions;
using Operations.Application.Features.Flights;

namespace Operations.Infrastructure.Persistence;

internal sealed class FlightScheduleImportStore(OperationsDbContext db) : IFlightScheduleImportStore
{
    private static readonly TimeSpan Window = TimeSpan.FromMinutes(FlightArrivalWarning.WindowMinutes);

    public async Task<Result<FlightScheduleImportSaveResult>> CheckAndSaveAsync(
        IReadOnlyCollection<FlightScheduleImportKey> keys,
        IReadOnlyList<FlightScheduleImportCandidate> candidates,
        IReadOnlyDictionary<int, Guid>? attemptFlightIds,
        bool save,
        string? arrivalWarningConfirmation,
        CancellationToken cancellationToken)
    {
        try
        {
            await using var transaction = !save || candidates.Count == 0
                ? null
                : await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, cancellationToken);
            if (transaction is not null)
            {
                // Take the same locks as interactive scheduling in a consistent order.
                foreach (var pair in candidates.Select(c => (c.Key.StationId, c.Key.CustomerId)).Distinct().Order())
                    await db.LockFlightArrivalsAsync(pair.StationId, pair.CustomerId, cancellationToken);
            }

            var arrivals = keys.Count == 0
                ? new Dictionary<FlightScheduleImportKey, StoredArrival[]>()
                : await FindMatchesAsync(keys, forWrite: transaction is not null, cancellationToken);
            var matches = arrivals.Where(pair => pair.Value[0].ExistingArrivalUtc == pair.Key.ArrivalUtc)
                .ToDictionary(pair => pair.Key, pair => new FlightScheduleImportMatch(
                    pair.Value.Where(f => f.ExistingArrivalUtc == pair.Key.ArrivalUtc).Select(f => f.Id).ToArray(), false));

            var previouslyImported = attemptFlightIds is null ? [] : await FindPreviousRowsAsync(attemptFlightIds, cancellationToken);
            var accepted = candidates.Where(c => !previouslyImported.Contains(c.Row) && !matches.ContainsKey(c.Key)).ToArray();
            if (save && attemptFlightIds is null && matches.Count > 0)
                accepted = [];

            // A confirmation covers the current arrivals and their matches, including changes since preview.
            var warnings = NearbyArrivals(accepted, arrivals);
            string? confirmation = null;
            if (warnings.Count > 0)
            {
                var review = accepted.Where(c => warnings.ContainsKey(c.Key)).OrderBy(c => c.Row)
                    .Select(c => new
                    {
                        c.Row, c.Key.StationId, c.Key.CustomerId, c.Key.ArrivalUtc.UtcTicks,
                        Existing = arrivals.GetValueOrDefault(c.Key)?.Select(f => new { f.Id, f.ExistingArrivalUtc.UtcTicks })
                    });
                var expected = Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(review)));
                if (!save || expected != arrivalWarningConfirmation)
                {
                    confirmation = expected;
                    foreach (var (key, warning) in warnings)
                        matches.Add(key, warning);
                }
            }

            if (!save || confirmation is not null)
                accepted = [];

            if (accepted.Length > 0)
            {
                db.Flights.AddRange(accepted.Select(candidate => candidate.Flight));
                await db.SaveChangesAsync(cancellationToken);
                await transaction!.CommitAsync(cancellationToken);
            }

            return new FlightScheduleImportSaveResult(matches, accepted.Select(candidate => candidate.Row).ToArray(),
                previouslyImported.ToArray(), confirmation);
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

    private static Dictionary<FlightScheduleImportKey, FlightScheduleImportMatch> NearbyArrivals(
        FlightScheduleImportCandidate[] accepted, IReadOnlyDictionary<FlightScheduleImportKey, StoredArrival[]> arrivals)
    {
        var warnings = new Dictionary<FlightScheduleImportKey, FlightScheduleImportMatch>();
        foreach (var group in accepted.GroupBy(c => (c.Key.StationId, c.Key.CustomerId)))
        {
            // Only adjacent entries in time order need comparing. Prefer a link to a saved flight when available.
            FlightScheduleImportCandidate? previous = null;
            foreach (var current in group.OrderBy(c => c.Key.ArrivalUtc))
            {
                if (arrivals.TryGetValue(current.Key, out var persisted))
                    warnings[current.Key] = new(persisted.Select(f => f.Id).ToArray(), true);
                if (previous is not null && current.Key.ArrivalUtc - previous.Key.ArrivalUtc <= Window)
                {
                    warnings.TryAdd(previous.Key, new([], true, current.Row));
                    warnings.TryAdd(current.Key, new([], true, previous.Row));
                }
                previous = current;
            }
        }
        return warnings;
    }

    private sealed record StoredArrival(Guid Id, Guid StationId, Guid CustomerId, DateTimeOffset ArrivalUtc,
        DateTimeOffset ExistingArrivalUtc);

    private async Task<Dictionary<FlightScheduleImportKey, StoredArrival[]>> FindMatchesAsync(
        IReadOnlyCollection<FlightScheduleImportKey> keys,
        bool forWrite,
        CancellationToken cancellationToken)
    {
        var lockHint = forWrite ? " WITH (UPDLOCK)" : string.Empty;
        // A single JSON parameter handles even a full workbook. Clamp windows at the supported date boundaries.
        var ranges = keys.Select(key => new
        {
            key.StationId, key.CustomerId, key.ArrivalUtc,
            Earliest = new DateTimeOffset(Math.Max(0, key.ArrivalUtc.UtcTicks - Window.Ticks), TimeSpan.Zero),
            Latest = new DateTimeOffset(Math.Min(DateTime.MaxValue.Ticks, key.ArrivalUtc.UtcTicks + Window.Ticks), TimeSpan.Zero)
        });
        var sql = $$"""
            SELECT f.[Id], f.[StationId], f.[CustomerId], requested.[ArrivalUtc], f.[ScheduledArrivalUtc] AS [ExistingArrivalUtc]
            FROM [operations].[flights] AS f{{lockHint}}
            INNER JOIN OPENJSON({0}) WITH (
                [StationId] uniqueidentifier,
                [CustomerId] uniqueidentifier,
                [ArrivalUtc] datetimeoffset(7),
                [Earliest] datetimeoffset(7),
                [Latest] datetimeoffset(7)
            ) AS requested ON requested.[StationId] = f.[StationId]
                AND requested.[CustomerId] = f.[CustomerId]
                AND f.[ScheduledArrivalUtc] BETWEEN requested.[Earliest] AND requested.[Latest]
            WHERE f.[IsFlight] = 1
            ORDER BY f.[CreatedAtUtc], f.[Id]
            """;
        var persisted = await db.Database.SqlQueryRaw<StoredArrival>(sql, JsonSerializer.Serialize(ranges))
            .ToListAsync(cancellationToken);
        return persisted.GroupBy(row => new FlightScheduleImportKey(row.StationId, row.CustomerId, row.ArrivalUtc))
            .ToDictionary(group => group.Key, group => group.OrderBy(row => (row.ArrivalUtc - row.ExistingArrivalUtc).Duration()).ToArray());
    }

    private static Error ImportConflict() => Error.Conflict(
        "The schedule changed while the workbook was checked. Try again.",
        "Operations.FlightImport.ConcurrentChange");
}
