using System.Reflection;
using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Infrastructure.Messaging;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.ChangeTracking;
using Microsoft.EntityFrameworkCore.Storage;
using Operations.Application.Abstractions;
using Operations.Domain.Flights;
using Operations.Infrastructure.BackgroundJobs;
using Operations.Domain.ValueObjects;

namespace Operations.Infrastructure.Persistence;

public sealed class OperationsDbContext(DbContextOptions<OperationsDbContext> options, IUserContext? user = null)
    : DbContext(options), IOperationsDbContext, IOutboxDbContext
{
    public const string Schema = "operations";

    private readonly HashSet<Guid> editTrackingSuppressed = [];

    public DbSet<Flight> Flights => Set<Flight>();
    public DbSet<FlightUserActivity> FlightUserActivities => Set<FlightUserActivity>();
    public DbSet<FlightShare> FlightShares => Set<FlightShare>();
    internal DbSet<StationFlightReportDispatch> StationFlightReportDispatches => Set<StationFlightReportDispatch>();
    public DbSet<FlightReminderSchedule> FlightReminderSchedules => Set<FlightReminderSchedule>();

    public DbSet<OutboxMessage> OutboxMessages => Set<OutboxMessage>();
    public DbSet<InboxMessage> InboxMessages => Set<InboxMessage>();

    public async Task<IDbContextTransaction?> BeginFlightArrivalWriteAsync(
        Guid stationId, Guid customerId, CancellationToken cancellationToken)
    {
        if (!Database.IsRelational())
            return null;

        var transaction = await Database.BeginTransactionAsync(cancellationToken);
        try
        {
            await LockFlightArrivalsAsync(stationId, customerId, cancellationToken);
            return transaction;
        }
        catch (Exception error)
        {
            await transaction.DisposeAsync();
            if (error is SqlException { Number: 51001 or 1205 })
                throw new DbUpdateConcurrencyException("Another request is scheduling this flight. Try again.", error);
            throw;
        }
    }

    // Existing data can already contain collisions. Serialize new arrivals for a customer at
    // one station across single, recurring, import and ad hoc writes without changing old rows.
    internal Task LockFlightArrivalsAsync(Guid stationId, Guid customerId, CancellationToken cancellationToken)
    {
        var resource = $"operations.flight-arrivals:{stationId:N}:{customerId:N}";
        return Database.ExecuteSqlInterpolatedAsync($"""
            DECLARE @result int;
            EXEC @result = sys.sp_getapplock @Resource = {resource}, @LockMode = N'Exclusive',
                @LockOwner = N'Transaction', @LockTimeout = 10000;
            IF @result < 0 THROW 51001, 'Flight scheduling is busy. Try again.', 1;
            """, cancellationToken);
    }

    public Task<bool> IsFlightIdReservedAsync(Guid flightId, CancellationToken cancellationToken) =>
        Set<FlightIdReservation>().AnyAsync(reservation => reservation.FlightId == flightId, cancellationToken);

    public void RemoveFlight(Flight flight)
    {
        // Return-to-ramp work has a second, non-cascading relationship to its occurrence.
        RemoveRange(flight.ServiceRecords);
        RemoveRange(flight.TaskRecords);
        Flights.Remove(flight);
    }

    public void SuppressFlightEditTrackingForSave(Flight flight) => editTrackingSuppressed.Add(flight.Id);

    public void SetOriginalRowVersion<TEntity>(TEntity entity, byte[] rowVersion) where TEntity : class =>
        Entry(entity).Property("RowVersion").OriginalValue = rowVersion;

    public override int SaveChanges(bool acceptAllChangesOnSuccess)
    {
        PrepareFlightChanges();
        try { return base.SaveChanges(acceptAllChangesOnSuccess); }
        catch (DbUpdateException error) when (IsActivityInsertCollision(error))
        {
            throw new DbUpdateConcurrencyException("Another work interaction changed this flight. Reload and retry.", error);
        }
        catch (DbUpdateException error) when (IsApprovalSequenceCollision(error))
        {
            throw new DbUpdateConcurrencyException("Another approval claimed this work order number. Reload and retry.", error);
        }
    }

    public override async Task<int> SaveChangesAsync(bool acceptAllChangesOnSuccess, CancellationToken cancellationToken = default)
    {
        PrepareFlightChanges();
        try { return await base.SaveChangesAsync(acceptAllChangesOnSuccess, cancellationToken); }
        catch (DbUpdateException error) when (IsActivityInsertCollision(error))
        {
            throw new DbUpdateConcurrencyException("Another work interaction changed this flight. Reload and retry.", error);
        }
        catch (DbUpdateException error) when (IsApprovalSequenceCollision(error))
        {
            throw new DbUpdateConcurrencyException("Another approval claimed this work order number. Reload and retry.", error);
        }
    }

    private static bool IsActivityInsertCollision(DbUpdateException error) =>
        // EF can report every entry in a failed batch, including unrelated inserts.
        error.Entries.Any(entry => entry.Entity is FlightUserActivity && entry.State == EntityState.Added) &&
        error.InnerException is SqlException sql && sql.Errors.Cast<SqlError>().Any(detail =>
            detail.Number is 2601 or 2627 && detail.Message.Contains($"{Schema}.flight_user_activities", StringComparison.Ordinal));

    private static bool IsApprovalSequenceCollision(DbUpdateException error) =>
        error.InnerException is SqlException sql && sql.Errors.Cast<SqlError>().Any(detail =>
            detail.Number is 2601 or 2627 && detail.Message.Contains("'UX_flights_StationId_ApprovalSequence'", StringComparison.Ordinal));

    private void PrepareFlightChanges()
    {
        ChangeTracker.DetectChanges();
        var flights = ChangeTracker.Entries<Flight>().ToList();
        var reservations = Set<FlightIdReservation>();
        var trackedReservationIds = reservations.Local.Select(reservation => reservation.FlightId).ToHashSet();
        foreach (var flight in flights.Where(entry => entry.State == EntityState.Added))
        {
            if (trackedReservationIds.Add(flight.Entity.Id))
                reservations.Add(new FlightIdReservation(flight.Entity.Id));
        }

        // Removed submissions are no longer reachable through the aggregate's collections.
        var changedSubmissionFlightIds = ChangeTracker.Entries<FlightArrivalSubmission>().Where(HasChangedOwnedGraph)
            .Select(entry => entry.Entity.FlightId)
            .Concat(ChangeTracker.Entries<FlightDepartureSubmission>().Where(HasChangedOwnedGraph).Select(entry => entry.Entity.FlightId))
            .Concat(ChangeTracker.Entries<FlightCancellationSubmission>().Where(HasChangedOwnedGraph).Select(entry => entry.Entity.FlightId))
            .ToHashSet();
        var changedPlanningFlightIds = ChangeTracker.Entries<PlannedService>().Where(HasChangedOwnedGraph)
            .Select(entry => entry.Entity.FlightId)
            .Concat(ChangeTracker.Entries<FlightAssignedEmployee>().Where(HasChangedOwnedGraph).Select(entry => entry.Entity.FlightId))
            .ToHashSet();
        var changedResourceFlightIds = ChangeTracker.Entries<FlightTool>().Where(HasChangedOwnedGraph)
            .Select(entry => entry.Entity.FlightId)
            .Concat(ChangeTracker.Entries<FlightMaterial>().Where(HasChangedOwnedGraph).Select(entry => entry.Entity.FlightId))
            .Concat(ChangeTracker.Entries<FlightGeneralSupport>().Where(HasChangedOwnedGraph).Select(entry => entry.Entity.FlightId))
            .ToHashSet();
        var serviceEntries = ChangeTracker.Entries<FlightService>().ToList();
        var changedServiceIds = serviceEntries.Where(HasChangedOwnedGraph).Select(entry => entry.Entity.Id).ToHashSet();
        foreach (var performer in ChangeTracker.Entries<FlightServicePerformer>().Where(HasChangedOwnedGraph))
            changedServiceIds.Add(performer.Entity.FlightServiceId);
        foreach (var attachment in ChangeTracker.Entries<FlightServiceAttachment>().Where(HasChangedOwnedGraph))
            changedServiceIds.Add(attachment.Entity.FlightServiceId);
        // Include deleted children, which are no longer present in the service's collections.
        var changedServiceFlightIds = serviceEntries.Where(entry => changedServiceIds.Contains(entry.Entity.Id))
            .Select(entry => entry.Entity.FlightId).ToHashSet();

        var taskEntries = ChangeTracker.Entries<FlightTask>().ToList();
        var changedTaskIds = taskEntries.Where(HasChangedOwnedGraph).Select(entry => entry.Entity.Id).ToHashSet();
        foreach (var tool in ChangeTracker.Entries<FlightTaskTool>().Where(HasChangedOwnedGraph))
            changedTaskIds.Add(tool.Entity.FlightTaskId);
        foreach (var material in ChangeTracker.Entries<FlightTaskMaterial>().Where(HasChangedOwnedGraph))
            changedTaskIds.Add(material.Entity.FlightTaskId);
        foreach (var support in ChangeTracker.Entries<FlightTaskGeneralSupport>().Where(HasChangedOwnedGraph))
            changedTaskIds.Add(support.Entity.FlightTaskId);
        foreach (var performer in ChangeTracker.Entries<FlightTaskPerformer>().Where(HasChangedOwnedGraph))
            changedTaskIds.Add(performer.Entity.FlightTaskId);
        foreach (var attachment in ChangeTracker.Entries<FlightTaskAttachment>().Where(HasChangedOwnedGraph))
            changedTaskIds.Add(attachment.Entity.FlightTaskId);
        // A removed optional chapter is no longer reachable through the task's current reference.
        foreach (var chapter in ChangeTracker.Entries<AtaChapterSnapshot>().Where(HasChangedOwnedGraph))
            changedTaskIds.Add(chapter.Property<Guid>("FlightTaskId").CurrentValue);
        var changedTaskFlightIds = taskEntries.Where(entry => changedTaskIds.Contains(entry.Entity.Id))
            .Select(entry => entry.Entity.FlightId).ToHashSet();

        var returnEntries = ChangeTracker.Entries<FlightReturnToRamp>().ToList();
        var changedReturnIds = returnEntries.Where(HasChangedOwnedGraph).Select(entry => entry.Entity.Id).ToHashSet();
        // Removed optional signature/details are no longer reachable from the current reference graph.
        // All owned records in this table inherit the occurrence's single Guid key.
        foreach (var owned in ChangeTracker.Entries().Where(entry => entry.Metadata.IsOwned()
            && entry.Metadata.GetTableName() == "flight_return_to_ramps" && HasChangedOwnedGraph(entry)).ToList())
        {
            var ownership = owned.Metadata.FindOwnership()!;
            if (owned.Property(ownership.Properties.Single().Name).CurrentValue is Guid occurrenceId)
                changedReturnIds.Add(occurrenceId);
        }
        var changedReturnFlightIds = returnEntries.Where(entry => changedReturnIds.Contains(entry.Entity.Id))
            .Select(entry => entry.Entity.FlightId).ToHashSet();

        var actorId = user is { IsAuthenticated: true } ? user.UserId : null;
        foreach (var flight in flights.Where(entry => entry.State is EntityState.Unchanged or EntityState.Modified))
        {
            var changedChildren = changedSubmissionFlightIds.Contains(flight.Entity.Id)
                || changedPlanningFlightIds.Contains(flight.Entity.Id)
                || changedResourceFlightIds.Contains(flight.Entity.Id)
                || changedServiceFlightIds.Contains(flight.Entity.Id)
                || changedTaskFlightIds.Contains(flight.Entity.Id)
                || changedReturnFlightIds.Contains(flight.Entity.Id);
            if (changedChildren)
            {
                // Force the flight rowversion check even when the supplied timestamp is unchanged.
                flight.Property(item => item.UpdatedAtUtc).IsModified = true;
            }
            if (actorId is { } editorId && !editTrackingSuppressed.Contains(flight.Entity.Id)
                && (changedChildren || HasChangedOwnedGraph(flight)))
                flight.Entity.RecordEditBy(editorId);
        }
        editTrackingSuppressed.Clear();
    }

    private static bool HasChangedOwnedGraph(EntityEntry entry) =>
        entry.State is EntityState.Added or EntityState.Modified or EntityState.Deleted
        || entry.References.Any(reference => reference.Metadata.TargetEntityType.IsOwned()
            && reference.TargetEntry is { } dependent && HasChangedOwnedGraph(dependent));

    protected override void OnModelCreating(ModelBuilder modelBuilder)
    {
        modelBuilder.HasDefaultSchema(Schema);
        modelBuilder.ApplyConfigurationsFromAssembly(Assembly.GetExecutingAssembly());
        modelBuilder.Entity<FlightIdReservation>(reservation =>
        {
            reservation.ToTable("flight_id_reservations");
            reservation.HasKey(item => item.FlightId);
            reservation.Property(item => item.FlightId).ValueGeneratedNever();
        });
        modelBuilder.Entity<StationFlightReportDispatch>(dispatch =>
        {
            dispatch.ToTable("station_flight_report_dispatches");
            dispatch.HasKey(item => item.StationId);
            dispatch.Property(item => item.StationId).ValueGeneratedNever();
            dispatch.Property(item => item.LastReportAtUtc).IsConcurrencyToken();
        });
        modelBuilder.ApplyOutboxInbox();
        base.OnModelCreating(modelBuilder);
    }

    private sealed record FlightIdReservation(Guid FlightId);
}
