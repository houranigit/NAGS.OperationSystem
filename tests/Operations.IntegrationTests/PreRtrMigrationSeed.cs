using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.ChangeTracking;
using Operations.Domain.Flights;
using Operations.Infrastructure.Persistence;

namespace Operations.IntegrationTests;

/// <summary>Seeds published schemas without inserting flight columns introduced by the current model.</summary>
internal static class PreRtrMigrationSeed
{
    public static async Task SaveAsync(OperationsDbContext db, params Flight[] flights)
    {
        db.Flights.AddRange(flights);
        foreach (var flight in flights)
        {
            await InsertFlightOwnerAsync(db, flight);

            foreach (var departure in flight.DepartureSubmissions)
                await InsertDepartureAsync(db, departure);

            // These schemas predate CancellationType and require the original staff snapshot.
            foreach (var cancellation in flight.CancellationSubmissions)
            {
                var submitter = cancellation.SubmittedByEmployee
                    ?? throw new InvalidOperationException("The published cancellation schema requires a submitting employee.");
                await db.Database.ExecuteSqlInterpolatedAsync($"""
                    INSERT INTO [operations].[flight_cancellation_submissions]
                        ([Id], [FlightId], [SubmittedByStaffMemberId], [SubmittedByStaffFullName], [SubmittedByStaffEmployeeId],
                         [CanceledAtUtc], [Remarks], [IsAccepted], [CreatedByUserId], [CreatedAtUtc], [UpdatedByUserId], [UpdatedAtUtc])
                    VALUES ({cancellation.Id}, {flight.Id}, {submitter.StaffMemberId}, {submitter.FullName}, {submitter.EmployeeId},
                        {cancellation.Details.CanceledAtUtc}, {cancellation.Details.Remarks}, {cancellation.IsAccepted},
                        {cancellation.CreatedByUserId}, {cancellation.CreatedAtUtc}, {cancellation.UpdatedByUserId}, {cancellation.UpdatedAtUtc})
                    """);
                MarkSubmissionUnchanged(db.Entry(cancellation), submitter.StaffMemberId);
            }
        }

        await SaveBeforeTlbAsync(db, flights);
    }

    // These historical schemas have no Tlb column. Insert the old work records first,
    // then let EF persist their children and link them to newly inserted RTR occurrences.
    internal static async Task SaveBeforeTlbAsync(OperationsDbContext db, params Flight[] flights)
    {
        foreach (var flight in flights)
        {
            foreach (var service in flight.ServiceRecords)
            {
                await db.Database.ExecuteSqlInterpolatedAsync($"""
                    INSERT INTO [operations].[flight_services]
                        ([Id], [FlightId], [ServiceId], [ServiceName], [CustomerReferenceNumber], [FromUtc], [ToUtc],
                         [EndedByUserId], [Notes], [CreatedByUserId], [CreatedAtUtc], [UpdatedByUserId], [UpdatedAtUtc])
                    VALUES ({service.Id}, {flight.Id}, {service.Service.ServiceId}, {service.Service.Name},
                        {service.CustomerReferenceNumber}, {service.Window.FromUtc}, {service.Window.ToUtc},
                        {service.EndedByUserId}, {service.Notes}, {service.CreatedByUserId}, {service.CreatedAtUtc},
                        {service.UpdatedByUserId}, {service.UpdatedAtUtc})
                    """);
                MarkOwnerAndReferencesUnchanged(db.Entry(service));
                if (service.ReturnToRampId is not null)
                    db.Entry(service).Property(item => item.ReturnToRampId).OriginalValue = null;
            }

            foreach (var task in flight.TaskRecords)
            {
                await db.Database.ExecuteSqlInterpolatedAsync($"""
                    INSERT INTO [operations].[flight_tasks]
                        ([Id], [FlightId], [TaskType], [AtaChapterId], [AtaChapterCode], [AtaChapterTitle],
                         [CustomerReferenceNumber], [FromUtc], [ToUtc], [EndedByUserId], [Notes],
                         [CreatedByUserId], [CreatedAtUtc], [UpdatedByUserId], [UpdatedAtUtc])
                    VALUES ({task.Id}, {flight.Id}, {(int)task.TaskType}, {task.AtaChapter?.AtaChapterId},
                        {task.AtaChapter?.Code}, {task.AtaChapter?.Title},
                        {task.CustomerReferenceNumber}, {task.Window.FromUtc}, {task.Window.ToUtc}, {task.EndedByUserId}, {task.Notes},
                        {task.CreatedByUserId}, {task.CreatedAtUtc}, {task.UpdatedByUserId}, {task.UpdatedAtUtc})
                    """);
                MarkOwnerAndReferencesUnchanged(db.Entry(task));
                if (task.ReturnToRampId is not null)
                    db.Entry(task).Property(item => item.ReturnToRampId).OriginalValue = null;
            }
        }

        await db.SaveChangesAsync();
    }

    /// <summary>Inserts only the published flight owner columns, leaving compatible children for EF to save.</summary>
    internal static async Task InsertFlightOwnerAsync(OperationsDbContext db, Flight flight, bool includesReturnToRampSequence = false)
    {
        var operationType = flight.OperationType ?? throw new InvalidOperationException("The published flight schema requires an operation type.");
        var flightNumber = flight.FlightNumber ?? throw new InvalidOperationException("The published flight schema requires a flight number.");
        if (db.Entry(flight).State == EntityState.Detached) db.Flights.Add(flight);
        await db.Database.ExecuteSqlInterpolatedAsync($"""
            INSERT INTO [operations].[flights]
                ([Id], [CustomerId], [CustomerIataCode], [CustomerName], [StationId], [StationIataCode], [StationName],
                 [OperationTypeId], [OperationTypeName], [FlightNumber], [ScheduledArrivalUtc], [ScheduledDepartureUtc],
                 [AircraftTypeId], [AircraftManufacturer], [AircraftModel], [CreatedByUserId], [CreatedAtUtc], [UpdatedAtUtc])
            VALUES ({flight.Id}, {flight.Customer.CustomerId}, {flight.Customer.IataCode}, {flight.Customer.Name},
                {flight.Station.StationId}, {flight.Station.IataCode}, {flight.Station.Name},
                {operationType.OperationTypeId}, {operationType.Name}, {flightNumber.Value},
                {flight.Schedule.Sta}, {flight.Schedule.Std}, {flight.AircraftType?.AircraftTypeId},
                {flight.AircraftType?.Manufacturer}, {flight.AircraftType?.Model}, {flight.CreatedByUserId},
                {flight.CreatedAtUtc}, {flight.UpdatedAtUtc})
            """);
        if (includesReturnToRampSequence && flight.LastReturnToRampSequence != 0)
            await db.Database.ExecuteSqlInterpolatedAsync($"""
                UPDATE [operations].[flights] SET [LastReturnToRampSequence] = {flight.LastReturnToRampSequence}
                WHERE [Id] = {flight.Id}
                """);
        MarkOwnerAndReferencesUnchanged(db.Entry(flight));
        var version = await db.Flights.Where(item => item.Id == flight.Id).Select(item => item.RowVersion).SingleAsync();
        db.Entry(flight).Property(item => item.RowVersion).CurrentValue = version;
        db.Entry(flight).Property(item => item.RowVersion).OriginalValue = version;
    }

    internal static async Task InsertDepartureAsync(OperationsDbContext db, FlightDepartureSubmission departure)
    {
        var details = departure.Details;
        var submitter = departure.SubmittedByEmployee ?? throw new InvalidOperationException("The published departure schema requires a submitting employee.");
        var signature = details.CustomerSignature ?? throw new InvalidOperationException("The published departure schema requires a customer signature.");
        var handler = details.HandledByEmployee;
        await db.Database.ExecuteSqlInterpolatedAsync($"""
            INSERT INTO [operations].[flight_departure_submissions]
                ([Id], [FlightId], [SubmittedByStaffMemberId], [SubmittedByStaffFullName], [SubmittedByStaffEmployeeId],
                 [ActualDepartureUtc], [CustomerSignatureStorageKey], [CustomerSignatureContentType], [CustomerSignatureSizeBytes],
                 [HandledByStaffMemberId], [HandledByStaffFullName], [HandledByStaffEmployeeId], [Remarks],
                 [IsAccepted], [CreatedByUserId], [CreatedAtUtc], [UpdatedByUserId], [UpdatedAtUtc])
            VALUES ({departure.Id}, {departure.FlightId}, {submitter.StaffMemberId}, {submitter.FullName}, {submitter.EmployeeId},
                {details.Atd}, {signature.StorageKey}, {signature.ContentType}, {signature.SizeBytes},
                {handler.StaffMemberId}, {handler.FullName}, {handler.EmployeeId}, {details.Remarks},
                {departure.IsAccepted}, {departure.CreatedByUserId}, {departure.CreatedAtUtc},
                {departure.UpdatedByUserId}, {departure.UpdatedAtUtc})
            """);
        MarkDepartureUnchanged(db, departure);
    }

    internal static void MarkDepartureUnchanged(OperationsDbContext db, FlightDepartureSubmission departure)
        => MarkSubmissionUnchanged(db.Entry(departure), departure.SubmittedByEmployee?.StaffMemberId);

    private static void MarkSubmissionUnchanged(EntityEntry entry, Guid? staffMemberId)
    {
        // Keep the EF-only index alias aligned with its canonical employee snapshot.
        var submitter = entry.Property("SubmittedByStaffMemberId");
        submitter.CurrentValue = staffMemberId;
        submitter.OriginalValue = staffMemberId;
        MarkOwnerAndReferencesUnchanged(entry);
    }

    private static void MarkOwnerAndReferencesUnchanged(EntityEntry entry)
    {
        entry.State = EntityState.Unchanged;
        foreach (var reference in entry.References.Where(reference => reference.Metadata.TargetEntityType.IsOwned()))
            if (reference.TargetEntry is { } owned)
                MarkOwnerAndReferencesUnchanged(owned);
    }
}
