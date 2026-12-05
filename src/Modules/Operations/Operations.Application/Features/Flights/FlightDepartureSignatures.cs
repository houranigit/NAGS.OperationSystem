using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Domain.Results;
using Microsoft.EntityFrameworkCore;
using Operations.Application.Abstractions;
using Operations.Application.Authorization;

namespace Operations.Application.Features.Flights;

public sealed record GetMobileFlightDepartureSignatureQuery(Guid FlightId, Guid SubmissionId, DateTimeOffset ExpectedUpdatedAt, bool PortalOnly = false)
    : IQuery<FlightDepartureSignatureContent>;

public sealed record FlightDepartureSignatureContent(Stream Content);

public sealed class GetMobileFlightDepartureSignatureQueryHandler(
    IOperationsDbContext db,
    IMobileFlightScope scope,
    IFileStorage storage,
    PortalFlightScope? portalScope = null) : IQueryHandler<GetMobileFlightDepartureSignatureQuery, FlightDepartureSignatureContent>
{
    public async Task<Result<FlightDepartureSignatureContent>> Handle(
        GetMobileFlightDepartureSignatureQuery request, CancellationToken cancellationToken)
    {
        var resolved = await FlightOperationAccess.ResolveReadAsync(scope, portalScope, request.PortalOnly, cancellationToken);
        if (resolved.IsFailure) return resolved.Error;
        var staffId = resolved.Value.StaffActor?.StaffMemberId;
        var flight = await resolved.Value.ApplyForWork(db.Flights.AsNoTracking())
            .Include(f => f.DepartureSubmissions).Include(f => f.AssignedEmployees).Include(f => f.PlannedServices)
            .SingleOrDefaultAsync(f => f.Id == request.FlightId, cancellationToken);
        if (flight is null) return NotFound();
        var submissions = flight.DepartureSubmissions.OrderBy(d => d.CreatedAtUtc).ThenBy(d => d.Id).ToArray();
        var visible = submissions.FirstOrDefault(d => staffId is not null && d.SubmittedByEmployee?.StaffMemberId == staffId)
            ?? submissions.FirstOrDefault(d => d.IsAccepted) ?? submissions.FirstOrDefault();
        var requested = submissions.SingleOrDefault(d => d.Id == request.SubmissionId);
        if (requested is null || !resolved.Value.IsAdministratorView && requested.Id != visible?.Id &&
            requested.SubmittedByEmployee?.StaffMemberId != staffId &&
            !flight.CanCorrectOperationalWork(staffId))
            return NotFound();
        if (requested.Details.CustomerSignature is not { } signature) return NotFound();
        if ((requested.UpdatedAtUtc ?? requested.CreatedAtUtc) != request.ExpectedUpdatedAt)
            return Error.PreconditionFailed("The departure signature changed. Reload the flight and retry.",
                "Operations.Flight.DepartureSignatureChanged");
        // Storage references remain server-owned and are never sent to the client.
        var content = await storage.OpenAsync(signature.StorageKey, cancellationToken);
        return content is null ? NotFound() : new FlightDepartureSignatureContent(content);
    }

    private static Error NotFound() => Error.NotFound("Departure signature not found.", "Operations.Flight.DepartureSignatureNotFound");
}
