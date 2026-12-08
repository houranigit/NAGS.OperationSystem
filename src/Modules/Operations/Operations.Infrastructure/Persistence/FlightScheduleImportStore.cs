using System.Data;
using System.Text.Json;
using BuildingBlocks.Domain.Results;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using Operations.Application.Abstractions;
using Operations.Domain.Flights;

namespace Operations.Infrastructure.Persistence;

internal sealed class FlightScheduleImportStore(OperationsDbContext db) : IFlightScheduleImportStore
{
    public async Task<Result<IReadOnlySet<FlightScheduleImportKey>>> CheckAndSaveAsync(
        IReadOnlyCollection<FlightScheduleImportKey> keys,
        IReadOnlyCollection<Flight> flightsToSave,
        CancellationToken cancellationToken)
    {
        try
        {
            await using var transaction = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, cancellationToken);

            // One JSON parameter keeps the exact tuple lookup within SQL Server's parameter limit.
            // The update lock prevents concurrent imports from both passing the duplicate check.
            var persisted = await db.Database.SqlQuery<FlightScheduleImportKey>($"""
                SELECT f.[StationId], f.[CustomerId], f.[FlightNumber] AS [Number],
                       f.[ScheduledArrivalUtc] AS [ArrivalUtc], f.[ScheduledDepartureUtc] AS [DepartureUtc]
                FROM [operations].[flights] AS f WITH (UPDLOCK)
                INNER JOIN OPENJSON({JsonSerializer.Serialize(keys)}) WITH (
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
                """).ToListAsync(cancellationToken);
            IReadOnlySet<FlightScheduleImportKey> matches = persisted
                .Select(key => key with { Number = key.Number.ToUpperInvariant() })
                .Intersect(keys)
                .ToHashSet();

            if (matches.Count == 0 && flightsToSave.Count > 0)
            {
                db.Flights.AddRange(flightsToSave);
                await db.SaveChangesAsync(cancellationToken);
                await transaction.CommitAsync(cancellationToken);
            }

            return Result.Success(matches);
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

    private static Error ImportConflict() => Error.Conflict(
        "The schedule changed during this import. Try importing the workbook again.",
        "Operations.FlightImport.ConcurrentChange");
}
