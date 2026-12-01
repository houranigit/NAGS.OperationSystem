using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Contracts.Messaging;
using Operations.Application.Abstractions;

namespace Operations.Application.Features.Flights;

public sealed record FlightFileCleanupRequested : IntegrationEvent
{
    public required string[] StorageKeys { get; init; }
}

public sealed class FlightFileCleanupRequestedHandler(IOperationsDbContext db, IFileStorage storage)
    : IIntegrationEventHandler<FlightFileCleanupRequested>
{
    public async Task HandleAsync(FlightFileCleanupRequested request, CancellationToken cancellationToken = default)
    {
        // Deleting unreferenced keys is safe to retry after a partial cleanup or duplicate delivery.
        List<Exception> failures = [];
        foreach (var key in request.StorageKeys)
        {
            try
            {
                await FlightServiceFiles.DeleteUnreferencedFileAsync(db, storage, key, cancellationToken);
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                failures.Add(ex);
            }
        }

        if (failures.Count > 0)
            throw new AggregateException("Some deleted flight files could not be removed.", failures);
    }
}
