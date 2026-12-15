using BuildingBlocks.Application.Messaging;
using Microsoft.EntityFrameworkCore;
using Operations.Domain.Flights;

namespace Operations.Application.Abstractions;

public interface IOperationsDbContext : IOutboxDbContext
{
    public DbSet<Flight> Flights { get; }
    public DbSet<FlightUserActivity> FlightUserActivities { get; }
    public DbSet<FlightShare> FlightShares { get; }
    public Task<Microsoft.EntityFrameworkCore.Storage.IDbContextTransaction?> BeginFlightArrivalWriteAsync(
        Guid stationId, Guid customerId, CancellationToken cancellationToken);
    public Task<bool> IsFlightIdReservedAsync(Guid flightId, CancellationToken cancellationToken);
    public void RemoveFlight(Flight flight);
    public void SuppressFlightEditTrackingForSave(Flight flight);
    public void SetOriginalRowVersion<TEntity>(TEntity entity, byte[] rowVersion) where TEntity : class;
}
