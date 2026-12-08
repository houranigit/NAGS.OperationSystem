using Identity.Contracts;
using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Application.Mobile;
using BuildingBlocks.Application.Persistence;
using BuildingBlocks.Domain.Results;
using FluentValidation;
using Microsoft.EntityFrameworkCore;
using Operations.Application.Abstractions;
using Operations.Application.Authorization;
using Operations.Application.Common;
using Operations.Application.Contracts;
using Operations.Domain.Flights;
using Operations.Domain.ValueObjects;

namespace Operations.Application.Features.Flights;

public sealed record SaveFlightServiceCommand(Guid FlightId, Guid RecordId, SaveFlightServiceRequest Service, byte[] RowVersion)
    : ICommand<FlightServiceSavedDto>;
public sealed record DeleteFlightServiceCommand(Guid FlightId, Guid RecordId, byte[] RowVersion) : ICommand<FlightServiceRemovedDto>;

public sealed class SaveFlightServiceCommandValidator : AbstractValidator<SaveFlightServiceCommand>
{
    public SaveFlightServiceCommandValidator()
    {
        RuleFor(c => c.FlightId).NotEmpty();
        RuleFor(c => c.RecordId).NotEmpty();
        RuleFor(c => c.RowVersion).Must(v => v is { Length: 8 });
        RuleFor(c => c.Service).NotNull();
    }
}

public sealed class DeleteFlightServiceCommandValidator : AbstractValidator<DeleteFlightServiceCommand>
{
    public DeleteFlightServiceCommandValidator()
    {
        RuleFor(c => c.FlightId).NotEmpty();
        RuleFor(c => c.RecordId).NotEmpty();
        RuleFor(c => c.RowVersion).Must(v => v is { Length: 8 });
    }
}

public sealed class SaveFlightServiceCommandHandler(IOperationsDbContext db, IMobileFlightScope scope, MasterDataResolver resolver,
    TimeProvider clock, IMobileSyncBroadcaster mobileSync, IFileStorage storage, IFlightWorkOrderEmailQueue workOrderEmails,
    IUserDisplayNameReader? userNames = null) : ICommandHandler<SaveFlightServiceCommand, FlightServiceSavedDto>
{
    public async Task<Result<FlightServiceSavedDto>> Handle(SaveFlightServiceCommand request, CancellationToken cancellationToken)
    {
        var resolved = await scope.ResolveAsync(cancellationToken);
        if (resolved.IsFailure) return resolved.Error;
        var actor = resolved.Value;
        var flight = await FlightServiceWrites.Load(db, actor).SingleOrDefaultAsync(f => f.Id == request.FlightId, cancellationToken);
        if (flight is null) return FlightServiceWrites.NotFound();
        if (flight.CancellationSubmissions.Count > 0) return FlightServiceWrites.Cancellation();
        if (request.RecordId == Guid.Empty || request.RowVersion is not { Length: 8 } || request.Service is null)
            return Error.Validation("A service record and current flight version are required.", "Operations.FlightService.RequestInvalid");
        var input = request.Service;
        var existing = flight.ServiceRecords.SingleOrDefault(s => s.Id == request.RecordId);
        if (existing?.ReturnToRampId is not null) return FlightServiceWrites.NotFound();
        var validation = ValidateInput(input, existing);
        if (validation.IsFailure) return validation.Error;
        foreach (var attachment in input.Attachments ?? [])
        {
            var retained = existing?.Attachments.SingleOrDefault(a => a.Id == attachment.Id);
            if (retained is not null && attachment.Content is not null &&
                !await FlightServiceFiles.ContentMatchesAsync(storage, retained, attachment.Content, cancellationToken))
                return Error.Validation("Use a new attachment ID to replace a file.", "Operations.FlightService.AttachmentImmutable");
        }
        var mediaMatches = existing is not null && await FlightServiceFiles.MatchesAsync(storage, existing, input.Attachments, cancellationToken);
        var coreMatches = existing is not null && CoreMatches(existing, input);
        var assignedCorrection = flight.CanCorrectOperationalWork(actor.StaffMemberId);
        var names = await FlightWorkAttribution.NamesAsync(userNames,
            new Guid?[] { existing?.CreatedByUserId, existing?.EndedByUserId, existing?.UpdatedByUserId, actor.UserId }, cancellationToken);
        var matches = existing is not null && coreMatches && existing.Window.ToUtc == input.EndUtc && mediaMatches;
        var closureOnly = existing is not null && FlightSearchPolicy.IsUnassignedRegular(flight, actor.StaffMemberId) &&
            FlightSearchPolicy.ServiceClosure(existing, input, mediaMatches);
        if (!matches && existing is not null && FlightSearchPolicy.IsUnassignedRegular(flight, actor.StaffMemberId) &&
            existing.CreatedByUserId != actor.UserId && !closureOnly) return FlightSearchPolicy.ClosureReadOnly();
        var allowedServices = await resolver.AllowedServiceIdsForStaffAsync(actor.StaffMemberId, flight.Station.StationId, cancellationToken);
        if (allowedServices.IsFailure) return allowedServices.Error;
        var serviceAllowed = allowedServices.Value.Contains(input.ServiceId);
        if (!serviceAllowed && !FlightSearchPolicy.BypassServiceAllowance(flight, actor, existing, input, matches, mediaMatches))
            return Error.Validation("This service is not allowed for your manpower type.", "Operations.WorkOrder.ServiceNotAllowed");
        if (existing is not null && coreMatches && existing.Window.ToUtc == input.EndUtc && mediaMatches)
            return Saved(flight, existing, actor.UserId, assignedCorrection, names, !serviceAllowed);

        if (existing is null)
        {
            var newWork = FlightSearchPolicy.NewWork(flight, actor.StaffMemberId);
            if (newWork.IsFailure) return newWork.Error;
        }
        var arrivalRequired = FlightActualRules.RequireArrival(flight, actor.StaffMemberId);
        if (arrivalRequired.IsFailure) return arrivalRequired.Error;
        var chronology = FlightActualRules.Chronology(flight, actor.StaffMemberId);
        if (chronology.IsFailure) return chronology.Error;
        var overlap = FlightActualRules.ServicePeriod(flight, request.RecordId, input);
        if (overlap.IsFailure) return overlap.Error;
        var bounds = FlightServiceBounds.Validate(flight, input, actor.StaffMemberId);
        if (bounds.IsFailure) return bounds.Error;
        var completed = FlightServiceBounds.RequireCompletedIfDeparted(flight, input, actor.StaffMemberId);
        if (completed.IsFailure) return completed.Error;
        var closedPerformers = FlightServiceBounds.RequireClosedPerformers(input);
        if (closedPerformers.IsFailure) return closedPerformers.Error;
        if (existing is not null)
        {
            if ((!coreMatches || !mediaMatches) && existing.CreatedByUserId != actor.UserId && !assignedCorrection && !closureOnly)
                return Error.Forbidden("Only its creator or an assigned employee can change this service.", "Operations.FlightService.ReadOnly");
            if (existing.Window.ToUtc != input.EndUtc && existing.Window.ToUtc is not null && existing.EndedByUserId != actor.UserId && !assignedCorrection)
                return Error.Forbidden("Only its recorded closer or an assigned employee can change or clear End.", "Operations.FlightService.EndReadOnly");
            if (existing.Service.ServiceId != input.ServiceId && existing.HasOtherUserEnd && !assignedCorrection)
                return Error.Forbidden("The selected service cannot change after another employee has entered its end time.", "Operations.FlightService.SelectionReadOnly");
        }
        if (!flight.RowVersion.SequenceEqual(request.RowVersion)) return ConcurrencyErrors.Stale;
        var approvalLock = flight.EnsureApprovalAllowsEdit();
        if (approvalLock.IsFailure) return approvalLock.Error;
        var performerIds = input.Performers.Select(p => p.Id).ToArray();
        var attachmentIds = input.Attachments?.Select(a => a.Id).ToArray() ?? [];
        var foreignIds = await db.Flights.AsNoTracking().AnyAsync(f =>
            f.Id != request.FlightId && f.ServiceRecords.Any(s => s.Id == request.RecordId) ||
            f.ServiceRecords.Any(s => (f.Id != request.FlightId || s.Id != request.RecordId) &&
                (s.Performers.Any(p => performerIds.Contains(p.Id)) || s.Attachments.Any(a => attachmentIds.Contains(a.Id)))), cancellationToken);
        if (foreignIds)
            return Error.Conflict("A service or child record ID is already in use.", "Operations.FlightService.IdConflict");
        var services = closureOnly ? Result.Success<IReadOnlyList<ServiceSnapshot>>([existing!.Service])
            : await resolver.ServicesAsync([input.ServiceId], cancellationToken);
        if (services.IsFailure) return services.Error;
        // Retained stable performer selections preserve their historical snapshots after a move
        // or deactivation. New/replaced selections must still be active at the flight's station.
        var newStaffIds = input.Performers.Where(p => existing?.Performers.Any(old =>
                old.Id == p.Id && old.Employee.StaffMemberId == p.StaffMemberId) != true)
            .Select(p => p.StaffMemberId).ToArray();
        var staff = await resolver.StaffMembersForStationAsync(newStaffIds, flight.Station.StationId, cancellationToken);
        if (staff.IsFailure) return staff.Error;
        var window = TimeWindow.Create(input.StartUtc, input.EndUtc);
        if (window.IsFailure) return window.Error;
        var performers = new List<FlightServicePerformerInput>();
        foreach (var performer in input.Performers)
        {
            var period = TimeWindow.Create(performer.StartUtc, performer.EndUtc);
            if (period.IsFailure) return period.Error;
            var retained = existing?.Performers.SingleOrDefault(p => p.Id == performer.Id && p.Employee.StaffMemberId == performer.StaffMemberId);
            var employee = retained?.Employee ?? staff.Value.Single(p => p.StaffMemberId == performer.StaffMemberId);
            performers.Add(new(employee, period.Value, performer.Id));
        }
        var serviceSnapshot = existing is not null && existing.CreatedByUserId != actor.UserId && existing.Service.ServiceId == input.ServiceId ? existing.Service : services.Value.Single();
        var saved = flight.SaveService(request.RecordId, serviceSnapshot, input.CustomerReferenceNumber, window.Value, input.Notes,
            performers, actor.UserId, clock.GetUtcNow(), assignedCorrection ? actor.StaffMemberId : null);
        if (saved.IsFailure) return saved.Error;
        var record = saved.Value;
        var createdKeys = new List<string>();
        var removedKeys = new List<string>();
        try
        {
            if (input.Attachments is not null)
            {
                // Attachment IDs name immutable bytes. Retaining them omits content; replacing a file uses a new ID.
                foreach (var removed in record.Attachments.Where(a => input.Attachments.All(i => i.Id != a.Id)).ToArray())
                {
                    removedKeys.Add(removed.Details.StorageKey);
                    var removal = flight.RemoveServiceAttachment(record.Id, removed.Id, actor.UserId, clock.GetUtcNow());
                    if (removal.IsFailure) return removal.Error;
                }
                foreach (var attachment in input.Attachments)
                {
                    var retained = record.Attachments.SingleOrDefault(a => a.Id == attachment.Id);
                    if (retained is not null) continue;
                    using var content = new MemoryStream(attachment.Content!, writable: false);
                    var stored = await storage.SaveAsync("flight-service-attachments", NormalizeFileName(attachment.FileName),
                        attachment.ContentType.Trim(), content, cancellationToken);
                    createdKeys.Add(stored.StorageKey);
                    var details = AttachmentDetails.Create(attachment.FileName, stored.StorageKey, stored.ContentType, stored.SizeBytes, (AttachmentKind)attachment.Kind);
                    if (details.IsFailure) { await FlightServiceFiles.DeleteUnreferencedAsync(db, storage, createdKeys); return details.Error; }
                    var added = flight.AddServiceAttachment(record.Id, details.Value, actor.UserId, clock.GetUtcNow(), id: attachment.Id);
                    if (added.IsFailure) { await FlightServiceFiles.DeleteUnreferencedAsync(db, storage, createdKeys); return added.Error; }
                }
            }
            if (existing is not null && existing.CreatedByUserId != actor.UserId)
                db.Enqueue(new global::Operations.Contracts.FlightSubmissionUpdated
                {
                    FlightId = flight.Id, FlightNumber = flight.FlightNumber?.Value ?? "Non-flight", SubmissionId = record.Id,
                    SubmissionKind = global::Operations.Contracts.FlightSubmissionKind.Service,
                    // Work creation records the original account, not a submitting staff snapshot.
                    SubmittedByStaffMemberId = null, SubmittedByUserId = record.CreatedByUserId,
                    UpdatedByStaffMemberId = actor.StaffMemberId, UpdatedByUserId = actor.UserId,
                    UpdatedByDisplayName = names.GetValueOrDefault(actor.UserId) ?? "", OccurredOnUtc = clock.GetUtcNow()
                });
            db.SetOriginalRowVersion(flight, request.RowVersion);
            await FlightActivityRecorder.TouchAsync(db, flight, actor, clock.GetUtcNow(), cancellationToken);
            var receipt = await workOrderEmails.EnqueueAsync(flight, actor.UserId, cancellationToken);
            if (receipt.IsFailure)
            {
                await FlightServiceFiles.DeleteUnreferencedAsync(db, storage, createdKeys);
                return receipt.Error;
            }
            await db.SaveChangesAsync(cancellationToken);
        }
        catch (DbUpdateConcurrencyException)
        {
            await FlightServiceFiles.DeleteUnreferencedAsync(db, storage, createdKeys.Concat(removedKeys));
            return ConcurrencyErrors.Stale;
        }
        catch (DbUpdateException) when (existing is null)
        {
            await FlightServiceFiles.DeleteUnreferencedAsync(db, storage, createdKeys.Concat(removedKeys));
            if (await db.Flights.AsNoTracking().AnyAsync(f => f.ServiceRecords.Any(s => s.Id == request.RecordId), cancellationToken))
                return ConcurrencyErrors.Stale;
            throw;
        }
        catch
        {
            await FlightServiceFiles.DeleteUnreferencedAsync(db, storage, createdKeys.Concat(removedKeys));
            throw;
        }
        await FlightServiceFiles.DeleteUnreferencedAsync(db, storage, removedKeys);
        FlightServiceWrites.Notify(mobileSync, clock);
        return Saved(flight, record, actor.UserId, assignedCorrection, names, !serviceAllowed);
    }

    internal static Result ValidateInput(SaveFlightServiceRequest input, FlightService? existing)
    {
        if (input.ServiceId == Guid.Empty || input.StartUtc == default)
            return Error.Validation("Service and start time are required.", "Operations.FlightService.DetailsRequired");
        if (input.Performers is not { Count: > 0 })
            return Error.Validation("Every service requires at least one performer.", "Operations.WorkOrder.ServiceLinePerformerRequired");
        if (input.Performers.Any(p => p is null || p.Id == Guid.Empty || p.StaffMemberId == Guid.Empty || p.StartUtc == default) ||
            input.Performers.Select(p => p.Id).Distinct().Count() != input.Performers.Count)
            return Error.Validation("Provide an employee and a unique record identity for every working period.", "Operations.WorkOrder.EmployeeAssignmentsRequired");
        if (input.Attachments is null) return Result.Success();
        if (input.Attachments.Count > FlightService.MaxAttachments)
            return Error.Validation("A service can have at most 10 attachments.", "Operations.WorkOrder.AttachmentLimitExceeded");
        if (input.Attachments.Any(a => a is null || a.Id == Guid.Empty) || input.Attachments.Select(a => a.Id).Distinct().Count() != input.Attachments.Count)
            return Error.Validation("Attachment IDs must be present and unique.", "Operations.FlightService.AttachmentIdInvalid");
        long aggregateBytes = 0;
        foreach (var attachment in input.Attachments)
        {
            var retained = existing?.Attachments.SingleOrDefault(a => a.Id == attachment.Id);
            var details = AttachmentDetails.Create(attachment.FileName, "validation", attachment.ContentType,
                attachment.Content?.LongLength ?? retained?.Details.SizeBytes ?? 0, (AttachmentKind)attachment.Kind);
            if (details.IsFailure) return details.Error;
            if (retained is not null && (details.Value.FileName != retained.Details.FileName || !details.Value.ContentType.Equals(retained.Details.ContentType, StringComparison.OrdinalIgnoreCase) || details.Value.Kind != retained.Details.Kind))
                return Error.Validation("Use a new attachment ID to replace a file.", "Operations.FlightService.AttachmentImmutable");
            if (attachment.Content is null)
            {
                if (retained is null) return Error.Validation("A new attachment requires file content.", "Operations.FlightService.AttachmentContentRequired");
            }
            else
            {
                var file = FlightServiceAttachmentPolicy.Validate((AttachmentKind)attachment.Kind, attachment.Content, attachment.FileName, attachment.ContentType);
                if (file.IsFailure) return file.Error;
                aggregateBytes += attachment.Content.LongLength;
                if (aggregateBytes > FlightServiceAttachmentPolicy.MaxAggregateBytes)
                    return Error.Validation("The combined inline attachments exceed the 25 MB request limit.", "Operations.FlightService.InlineFilesTooLarge");
            }
        }
        return Result.Success();
    }

    internal static bool CoreMatches(FlightService service, SaveFlightServiceRequest input) =>
        service.Service.ServiceId == input.ServiceId && service.Window.FromUtc == input.StartUtc &&
        Normalize(service.CustomerReferenceNumber)?.ToUpperInvariant() == Normalize(input.CustomerReferenceNumber)?.ToUpperInvariant() && service.Notes == Normalize(input.Notes) &&
        service.Performers.Count == input.Performers.Count && service.Performers.All(p => input.Performers.Any(i =>
            i.Id == p.Id && i.StaffMemberId == p.Employee.StaffMemberId && i.StartUtc == p.Window.FromUtc && i.EndUtc == p.Window.ToUtc));

    private static FlightServiceSavedDto Saved(Flight flight, FlightService service, Guid actor, bool assignedCorrection, IReadOnlyDictionary<Guid, string> names, bool forceCloseOnly = false)
    {
        var counts = FlightServiceWrites.Counts(flight);
        return new(FlightServiceDto.Map(service, actor, true, assignedCorrection, names.GetValueOrDefault(service.CreatedByUserId),
            service.EndedByUserId is { } closer ? names.GetValueOrDefault(closer) : null,
            service.UpdatedByUserId is { } updater ? names.GetValueOrDefault(updater) : null,
            closeOnly: !assignedCorrection && (service.CreatedByUserId != actor || forceCloseOnly)), Convert.ToBase64String(flight.RowVersion), counts.Active, counts.Completed);
    }
    private static string? Normalize(string? value) => string.IsNullOrWhiteSpace(value) ? null : value.Trim();
    private static string NormalizeFileName(string value)
    {
        var name = Path.GetFileName(value.Trim().Replace('\\', '/'));
        return name.Length <= 255 ? name : name[..255];
    }
}

public sealed class DeleteFlightServiceCommandHandler(IOperationsDbContext db, IMobileFlightScope scope, TimeProvider clock,
    IMobileSyncBroadcaster mobileSync, IFileStorage storage, MasterDataResolver resolver, IFlightWorkOrderEmailQueue workOrderEmails,
    IUserDisplayNameReader? userNames = null) : ICommandHandler<DeleteFlightServiceCommand, FlightServiceRemovedDto>
{
    public async Task<Result<FlightServiceRemovedDto>> Handle(DeleteFlightServiceCommand request, CancellationToken cancellationToken)
    {
        var resolved = await scope.ResolveAsync(cancellationToken);
        if (resolved.IsFailure) return resolved.Error;
        var flight = await FlightServiceWrites.Load(db, resolved.Value).SingleOrDefaultAsync(f => f.Id == request.FlightId, cancellationToken);
        if (flight is null) return FlightServiceWrites.NotFound();
        if (flight.CancellationSubmissions.Count > 0) return FlightServiceWrites.Cancellation();
        if (request.RecordId == Guid.Empty || request.RowVersion is not { Length: 8 })
            return Error.Validation("A service record and current flight version are required.", "Operations.FlightService.RequestInvalid");
        var record = flight.ServiceRecords.SingleOrDefault(s => s.Id == request.RecordId);
        if (record?.ReturnToRampId is not null) return FlightServiceWrites.NotFound();
        if (record is not null)
        {
            var eligibility = await resolver.EnsurePerformedServiceAllowedAsync(record.Service.ServiceId, resolved.Value.StaffMemberId, flight.Station.StationId, cancellationToken);
            if (eligibility.IsFailure) return eligibility.Error;
            var assignedCorrection = flight.CanCorrectOperationalWork(resolved.Value.StaffMemberId);
            if (!assignedCorrection && (record.CreatedByUserId != resolved.Value.UserId || record.Window.ToUtc is not null && record.EndedByUserId != resolved.Value.UserId))
                return Error.Forbidden("Only its creator can delete a service, and another employee's end time must be retained.", "Operations.FlightService.DeleteReadOnly");
            if (!flight.RowVersion.SequenceEqual(request.RowVersion)) return ConcurrencyErrors.Stale;
            var approvalLock = flight.EnsureApprovalAllowsEdit();
            if (approvalLock.IsFailure) return approvalLock.Error;
            var keys = record.Attachments.Select(a => a.Details.StorageKey).ToArray();
            var removed = flight.RemoveService(record.Id, resolved.Value.UserId, clock.GetUtcNow(),
                assignedEditorStaffMemberId: assignedCorrection ? resolved.Value.StaffMemberId : null);
            if (removed.IsFailure) return removed.Error;
            if (record.CreatedByUserId != resolved.Value.UserId)
            {
                var names = await FlightWorkAttribution.NamesAsync(userNames, [resolved.Value.UserId], cancellationToken);
                db.Enqueue(new global::Operations.Contracts.FlightSubmissionUpdated
                {
                    FlightId = flight.Id, FlightNumber = flight.FlightNumber?.Value ?? "Non-flight", SubmissionId = record.Id,
                    SubmissionKind = global::Operations.Contracts.FlightSubmissionKind.Service,
                    Action = global::Operations.Contracts.FlightSubmissionAction.Deleted,
                    SubmittedByStaffMemberId = null, SubmittedByUserId = record.CreatedByUserId,
                    UpdatedByStaffMemberId = resolved.Value.StaffMemberId, UpdatedByUserId = resolved.Value.UserId,
                    UpdatedByDisplayName = names.GetValueOrDefault(resolved.Value.UserId) ?? "", OccurredOnUtc = clock.GetUtcNow()
                });
            }
            db.SetOriginalRowVersion(flight, request.RowVersion);
            await FlightActivityRecorder.TouchAsync(db, flight, resolved.Value, clock.GetUtcNow(), cancellationToken);
            var receipt = await workOrderEmails.EnqueueAsync(flight, resolved.Value.UserId, cancellationToken);
            if (receipt.IsFailure) return receipt.Error;
            try { await db.SaveChangesAsync(cancellationToken); }
            catch (DbUpdateConcurrencyException) { return ConcurrencyErrors.Stale; }
            catch
            {
                // A response loss after a committed deletion must not leak its now-unreferenced files.
                await FlightServiceFiles.DeleteUnreferencedAsync(db, storage, keys);
                throw;
            }
            await FlightServiceFiles.DeleteUnreferencedAsync(db, storage, keys);
            FlightServiceWrites.Notify(mobileSync, clock);
        }
        var counts = FlightServiceWrites.Counts(flight);
        return new FlightServiceRemovedDto(request.RecordId, Convert.ToBase64String(flight.RowVersion), counts.Active, counts.Completed);
    }
}

internal static class FlightServiceWrites
{
    internal static IQueryable<Flight> Load(IOperationsDbContext db, MobileFlightScopeContext actor) =>
        Load(MobileFlightQuery.ApplyReadScope(db.Flights, actor));

    internal static IQueryable<Flight> Load(IQueryable<Flight> flights) =>
        flights.AsSplitQuery()
            .Include(f => f.PlannedServices).Include(f => f.AssignedEmployees)
            .Include(f => f.ArrivalSubmissions).Include(f => f.DepartureSubmissions).Include(f => f.CancellationSubmissions)
            .Include(f => f.ReturnToRamps)
            .Include(f => f.Tools).Include(f => f.Materials).Include(f => f.GeneralSupports)
            .Include(f => f.ServiceRecords).ThenInclude(s => s.Performers)
            .Include(f => f.ServiceRecords).ThenInclude(s => s.Attachments)
            .Include(f => f.TaskRecords).ThenInclude(t => t.Tools)
            .Include(f => f.TaskRecords).ThenInclude(t => t.Materials)
            .Include(f => f.TaskRecords).ThenInclude(t => t.GeneralSupports)
            .Include(f => f.TaskRecords).ThenInclude(t => t.Performers)
            .Include(f => f.TaskRecords).ThenInclude(t => t.Attachments);

    internal static (int Active, int Completed) Counts(Flight flight)
    {
        var occurrenceId = flight.ReturnToRamps.OrderByDescending(r => r.Sequence).FirstOrDefault()?.Id;
        return (flight.ServiceRecords.Count(s => s.ReturnToRampId == occurrenceId && s.Window.ToUtc is null) +
                flight.TaskRecords.Count(t => t.ReturnToRampId == occurrenceId && t.Window.ToUtc is null),
            flight.ServiceRecords.Count(s => s.ReturnToRampId == occurrenceId && s.Window.ToUtc is not null) +
                flight.TaskRecords.Count(t => t.ReturnToRampId == occurrenceId && t.Window.ToUtc is not null));
    }
    internal static void Notify(IMobileSyncBroadcaster sync, TimeProvider clock) => sync.Enqueue(new MobileSyncChange(
        MobileSyncTables.Flights, MobileSyncOps.Refresh, null, MobileSyncAudience.AllStations, clock.GetUtcNow()));
    internal static Error NotFound() => Error.NotFound("Flight service not found.", "Operations.FlightService.NotFound");
    internal static Error PortalDeleteReadOnly() =>
        Error.Forbidden("Only the employee who submitted this service can delete it in the portal.", "Operations.FlightService.DeleteReadOnly");
    internal static Error Cancellation() => Error.Conflict("A flight with cancellation submissions cannot have performed services.", "Operations.Flight.CancellationSubmitted");
}
