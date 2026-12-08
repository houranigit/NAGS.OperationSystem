using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Application.Persistence;
using BuildingBlocks.Contracts.Auditing;
using BuildingBlocks.Contracts.Authorization;
using BuildingBlocks.Contracts.Messaging;
using BuildingBlocks.Domain.Results;
using Identity.Application.Abstractions;
using Identity.Contracts;
using Identity.Domain.Users;
using MasterData.Contracts;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace Identity.Application.Features.Users;

public sealed class StationStaffAccessReservationResolvedHandler(
    IIdentityDbContext db,
    IPermissionRegistry permissions,
    TimeProvider timeProvider)
    : IIntegrationEventHandler<StationStaffAccessReservationResolved>
{
    private const string Consumer = "Identity.StationStaffAccessReservationResolved";

    public async Task HandleAsync(StationStaffAccessReservationResolved integrationEvent, CancellationToken cancellationToken = default)
    {
        await using var transaction = await db.BeginAccessManagementTransactionAsync(cancellationToken);
        if (await db.HasProcessedAsync(integrationEvent.EventId, Consumer, cancellationToken))
            return;

        var change = await db.StationStaffAccessChanges.FirstOrDefaultAsync(candidate => candidate.Id == integrationEvent.OperationId &&
            candidate.UserId == integrationEvent.UserId && candidate.StaffMemberId == integrationEvent.StaffMemberId, cancellationToken);

        if (change?.Status == StationStaffAccessChangeStatus.AwaitingReservation)
        {
            if (integrationEvent.ErrorCode is { } reservationError)
            {
                change.Complete(reservationError);
            }
            else
            {
                var now = timeProvider.GetUtcNow();
                var result = await ApplyAccessChangeAsync(change, now, cancellationToken);
                change.AwaitMasterData(result.IsFailure ? result.Error.Code : null);

                db.Enqueue(new StationStaffAccessChangeResolved
                {
                    OperationId = change.Id,
                    UserId = change.UserId,
                    StaffMemberId = change.StaffMemberId,
                    Action = result.IsSuccess ? (change.Attach ? StationStaffAccessChangeAction.Attach : StationStaffAccessChangeAction.Detach)
                        : StationStaffAccessChangeAction.Cancel,
                    IsInvited = result.IsSuccess && result.Value.Status == UserStatus.Invited,
                    IsSuspended = result.IsSuccess && (result.Value.Status == UserStatus.Suspended || result.Value.IsLockedOut(now))
                });
            }
        }

        db.MarkProcessed(integrationEvent.EventId, Consumer, timeProvider);
        await db.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken);
    }

    private async Task<Result<User>> ApplyAccessChangeAsync(StationStaffAccessChange change, DateTimeOffset now,
        CancellationToken cancellationToken)
    {
        var user = await db.Users.FirstOrDefaultAsync(candidate => candidate.Id == change.UserId, cancellationToken);
        if (user is null || user.DeletedAtUtc is not null)
            return StationStaffAccessRules.UserNotFound;

        if (!user.RowVersion.AsSpan().SequenceEqual(change.ExpectedUserRowVersion))
            return ConcurrencyErrors.Stale;

        var actorRole = await StationStaffAccessRules.GetLiveActorAsync(db, change.ActorId, permissions, now, cancellationToken);
        if (actorRole.IsFailure)
            return actorRole.Error;
        if (change.Attach && !actorRole.Value.HasPermission(StationStaffAccessPermissions.GrantStaffAccess))
            return StationStaffAccessRules.GrantStaffAccessForbidden;

        var roles = await StationStaffAccessRules.GetRolesAsync(db, user, change.TargetRoleId, change.Attach, permissions, cancellationToken);
        if (roles.IsFailure)
            return roles.Error;

        var (currentRole, targetRole) = roles.Value;
        if (!StationStaffAccessRules.PermissionFingerprint(targetRole).AsSpan().SequenceEqual(change.ExpectedTargetRolePermissions))
            return ConcurrencyErrors.Stale;

        if (!currentRole.Permissions.All(actorRole.Value.HasPermission))
            return Error.Forbidden("You cannot manage this user's current role.", "Identity.User.ManagedRoleForbidden");

        if (!targetRole.Permissions.All(actorRole.Value.HasPermission))
            return Error.Forbidden("You cannot delegate the selected role.", "Identity.User.PermissionDelegationForbidden");

        var canChange = await StationStaffAccessRules.EnsureCanChangeAsync(db, user, change.Attach, now, cancellationToken);
        if (canChange.IsFailure)
            return canChange.Error;

        if (change.Attach && await db.Users.AnyAsync(candidate => candidate.Id != user.Id &&
            candidate.UserType == UserType.StationStaff &&
            candidate.ExternalReferenceId == change.StaffMemberId && !candidate.LoginEmailReleased, cancellationToken))
        {
            return Error.Conflict("The selected staff member already has a login.", "Identity.User.StationStaffAlreadyLinked");
        }

        var previousExternalReferenceId = user.ExternalReferenceId;
        var result = user.ConvertStationStaffAccess(targetRole.Id, change.StaffMemberId, change.Id, change.Attach, now);
        if (result.IsFailure)
            return result.Error;

        var sessions = await db.Sessions.Where(session => session.UserId == user.Id && session.RevokedAtUtc == null)
            .ToListAsync(cancellationToken);
        foreach (var session in sessions)
            session.Revoke(now);

        db.Enqueue(new AuditEntryRecorded
        {
            ActorId = change.ActorId,
            IsSystemActor = false,
            Module = "identity",
            RootSubjectType = "User",
            RootSubjectId = user.Id,
            EntityType = "User",
            EntityId = user.Id,
            Action = AuditActions.RoleAssigned,
            CorrelationId = change.Id.ToString(),
            Changes =
            [
                new AuditFieldChange(nameof(User.RoleId), currentRole.Id.ToString(), targetRole.Id.ToString()),
                new AuditFieldChange(nameof(User.UserType), currentRole.CompatibleUserType.ToString(), targetRole.CompatibleUserType.ToString()),
                new AuditFieldChange(nameof(User.ExternalReferenceId), previousExternalReferenceId?.ToString(), user.ExternalReferenceId?.ToString())
            ]
        });
        return user;
    }
}

public sealed class StationStaffAccessChangeAppliedHandler(
    IIdentityDbContext db,
    IInvitationNotifier invitationNotifier,
    ITokenService tokenService,
    TimeProvider timeProvider,
    IOptions<IdentityModuleOptions> options)
    : IIntegrationEventHandler<StationStaffAccessChangeApplied>
{
    private const string Consumer = "Identity.StationStaffAccessChangeApplied";

    public async Task HandleAsync(StationStaffAccessChangeApplied integrationEvent, CancellationToken cancellationToken = default)
    {
        await using var transaction = await db.BeginAccessManagementTransactionAsync(cancellationToken);
        if (await db.HasProcessedAsync(integrationEvent.EventId, Consumer, cancellationToken))
            return;

        var change = await db.StationStaffAccessChanges.FirstOrDefaultAsync(candidate => candidate.Id == integrationEvent.OperationId &&
            candidate.UserId == integrationEvent.UserId && candidate.StaffMemberId == integrationEvent.StaffMemberId, cancellationToken);

        if (change?.Status == StationStaffAccessChangeStatus.AwaitingMasterData)
        {
            if (change.ErrorCode is null)
                await FinalizeAccessAsync(change, integrationEvent.StaffUnavailable, cancellationToken);
            else
                change.Complete();
        }

        db.MarkProcessed(integrationEvent.EventId, Consumer, timeProvider);
        await db.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken);
    }

    private async Task FinalizeAccessAsync(StationStaffAccessChange change, bool staffUnavailable, CancellationToken cancellationToken)
    {
        var user = await db.Users.FirstOrDefaultAsync(candidate => candidate.Id == change.UserId, cancellationToken);
        if (user is null || !user.StationStaffAccessPending)
        {
            change.Complete(StationStaffAccessRules.UserNotFound.Code);
            return;
        }

        var now = timeProvider.GetUtcNow();
        user.CompleteStationStaffAccess(now);
        if (staffUnavailable || user.Status == UserStatus.Deactivated)
        {
            if (user.Status != UserStatus.Deactivated)
                user.Suspend(now);

            change.Complete("Identity.User.StationStaffUnavailableAfterConversion");
            return;
        }

        if (user.Status == UserStatus.Invited)
        {
            var token = tokenService.CreateSecureToken();
            var invite = user.ResendInvitation(token.Hash, now.AddHours(options.Value.InvitationExpiryHours), now);
            if (invite.IsFailure)
                throw new InvalidOperationException(invite.Error.Description);

            await invitationNotifier.SendInvitationAsync(user.Email.Value, user.DisplayName, user.Id, token.Value, cancellationToken);
        }

        change.Complete();
    }
}
