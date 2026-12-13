using BuildingBlocks.Application.Abstractions;
using MasterData.Contracts.Readers;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Operations.Application.Features.Flights;
using Operations.Infrastructure.Persistence;
using Quartz;

namespace Operations.Infrastructure.BackgroundJobs;

[DisallowConcurrentExecution]
public sealed class StationFlightReportJob(
    IServiceScopeFactory scopeFactory, TimeProvider clock, ILogger<StationFlightReportJob> logger) : IJob
{
    public static readonly JobKey Key = new("station-flight-reports");

    public Task Execute(IJobExecutionContext context) => RunOnceAsync(context.CancellationToken);

    internal async Task RunOnceAsync(CancellationToken ct)
    {
        await using var scan = scopeFactory.CreateAsyncScope();
        if (!scan.ServiceProvider.GetRequiredService<IEmailSender>().IsEnabled)
            return;

        var reader = scan.ServiceProvider.GetRequiredService<IStationFlightReportReader>();
        var stations = await reader.GetEnabledAsync(ct);
        if (stations.Count == 0)
            return;

        var scanDb = scan.ServiceProvider.GetRequiredService<OperationsDbContext>();
        var checkpoints = await scanDb.StationFlightReportDispatches.AsNoTracking().ToDictionaryAsync(d => d.StationId, ct);
        var now = clock.GetUtcNow();
        foreach (var station in stations)
        {
            ct.ThrowIfCancellationRequested();
            if (now < station.FirstSendUtc)
                continue;

            try
            {
                // Stay aligned to the original start even across midnight and after a late poll.
                // After downtime only the most recent interval is useful for a live status report.
                var interval = TimeSpan.FromHours(station.IntervalHours);
                var elapsed = now - station.FirstSendUtc;
                var due = station.FirstSendUtc.AddTicks(elapsed.Ticks / interval.Ticks * interval.Ticks);
                if (checkpoints.TryGetValue(station.StationId, out var checkpoint) && checkpoint.LastReportAtUtc >= due)
                    continue;

                await using var scope = scopeFactory.CreateAsyncScope();
                var db = scope.ServiceProvider.GetRequiredService<OperationsDbContext>();
                if (checkpoint is null)
                {
                    checkpoint = new StationFlightReportDispatch(station.StationId);
                    db.StationFlightReportDispatches.Add(checkpoint);
                }
                else
                {
                    db.StationFlightReportDispatches.Attach(checkpoint);
                }

                var queue = scope.ServiceProvider.GetRequiredService<StationFlightReportEmailQueue>();
                await queue.EnqueueAsync(station, due, ct);
                checkpoint.LastReportAtUtc = due;
                await db.SaveChangesAsync(ct);
                logger.LogInformation("Queued station flight report for {StationId} at {ReportAtUtc}.", station.StationId, due);
            }
            catch (DbUpdateConcurrencyException)
            {
                logger.LogDebug("Another scanner advanced the report for station {StationId}.", station.StationId);
            }
            catch (Exception exception) when (exception is not OperationCanceledException)
            {
                logger.LogError(exception, "Could not queue flight report for station {StationId}.", station.StationId);
            }
        }
    }
}
