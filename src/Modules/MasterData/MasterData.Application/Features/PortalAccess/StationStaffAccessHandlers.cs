using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Contracts.Messaging;
using Identity.Contracts;
using MasterData.Application.Abstractions;
using MasterData.Contracts;
using Microsoft.EntityFrameworkCore;

namespace MasterData.Application.Features.PortalAccess;

public sealed class StationStaffAccessReservationRequestedHandler(IMasterDataDbContext db, TimeProvider timeProvider)
    : IIntegrationEventHandler<StationStaffAccessReservationRequested>
{
    private const string Consumer = "MasterData.StationStaffAccessReservationRequested";

    public async Task HandleAsync(StationStaffAccessReservationRequested request, CancellationToken cancellationToken = default)
    {
        await using var transaction = await db.BeginSerializableTransactionAsync(cancellationToken);
        if (await db.HasProcessedAsync(request.EventId, Consumer, cancellationToken))
            return;

        var errorCode = await ReserveAsync(request, cancellationToken);
        db.Enqueue(new StationStaffAccessReservationResolved
        {
            OperationId = request.OperationId,
            UserId = request.UserId,
            StaffMemberId = request.StaffMemberId,
            ErrorCode = errorCode
        });
        db.MarkProcessed(request.EventId, Consumer, timeProvider);
        await db.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken);
    }

    private async Task<string?> ReserveAsync(StationStaffAccessReservationRequested request, CancellationToken cancellationToken)
    {
        var staff = await db.StaffMembers.FirstOrDefaultAsync(s => s.Id == request.StaffMemberId, cancellationToken);
        if (staff is null)
            return "Identity.User.StaffMemberUnavailable";

        if (staff.PortalConversionId == request.OperationId)
            return null;

        if (request.Attach)
        {
            if (request.ExpectedStaffRowVersion is not { } rowVersion || !rowVersion.AsSpan().SequenceEqual(staff.RowVersion))
                return "Identity.User.StaffSelectionStale";

            if (!await db.Stations.AnyAsync(s => s.Id == staff.StationId && s.IsActive, cancellationToken))
                return "Identity.User.StaffMemberUnavailable";
        }

        var result = staff.ReservePortalConversion(request.OperationId, request.UserId, request.LinkId,
            request.Attach, request.LoginEmail, timeProvider.GetUtcNow());
        return result.IsFailure ? result.Error.Code : null;
    }
}

public sealed class StationStaffAccessChangeResolvedHandler(IMasterDataDbContext db, TimeProvider timeProvider)
    : IIntegrationEventHandler<StationStaffAccessChangeResolved>
{
    private const string Consumer = "MasterData.StationStaffAccessChangeResolved";

    public async Task HandleAsync(StationStaffAccessChangeResolved change, CancellationToken cancellationToken = default)
    {
        await using var transaction = await db.BeginSerializableTransactionAsync(cancellationToken);
        if (await db.HasProcessedAsync(change.EventId, Consumer, cancellationToken))
            return;

        var staff = await db.StaffMembers.FirstOrDefaultAsync(s => s.Id == change.StaffMemberId, cancellationToken);
        if (staff is not null && staff.PortalConversionId == change.OperationId)
        {
            var now = timeProvider.GetUtcNow();
            var staffUnavailable = false;
            switch (change.Action)
            {
                case StationStaffAccessChangeAction.Attach:
                    staffUnavailable = !staff.IsActive || !await db.Stations
                        .AnyAsync(s => s.Id == staff.StationId && s.IsActive, cancellationToken);
                    staff.CompletePortalAttachment(change.OperationId, change.UserId, change.IsInvited,
                        change.IsSuspended || staffUnavailable, now);
                    break;
                case StationStaffAccessChangeAction.Detach:
                    staff.UnlinkUser(now);
                    staff.ClearPortalConversion(now);
                    break;
                case StationStaffAccessChangeAction.Cancel:
                    staff.ClearPortalConversion(now);
                    break;
            }

            db.Enqueue(new StationStaffAccessChangeApplied
            {
                OperationId = change.OperationId,
                UserId = change.UserId,
                StaffMemberId = change.StaffMemberId,
                StaffUnavailable = staffUnavailable
            });
        }

        db.MarkProcessed(change.EventId, Consumer, timeProvider);
        await db.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken);
    }
}
