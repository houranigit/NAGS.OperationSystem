using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Auditing;
using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Application.Persistence;
using BuildingBlocks.Contracts.Auditing;
using BuildingBlocks.Domain.Results;
using FluentValidation;
using Identity.Application.Abstractions;
using Identity.Application.Authorization;
using Identity.Contracts;
using Identity.Domain.Authorization;
using Microsoft.EntityFrameworkCore;

namespace Identity.Application.Features.Users;

public sealed record DeleteUserCommand(Guid Id, byte[] RowVersion) : ICommand;

public sealed class DeleteUserCommandValidator : AbstractValidator<DeleteUserCommand>
{
    public DeleteUserCommandValidator()
    {
        RuleFor(x => x.Id).NotEmpty();
        RuleFor(x => x.RowVersion).NotEmpty();
    }
}

public sealed class DeleteUserCommandHandler(
    IIdentityDbContext db,
    IUserContext userContext,
    IPermissionRegistry permissions,
    IAuditContext audit,
    TimeProvider timeProvider)
    : ICommandHandler<DeleteUserCommand>
{
    public async Task<Result> Handle(DeleteUserCommand request, CancellationToken cancellationToken)
    {
        try
        {
            await using var transaction = await db.BeginAccessManagementTransactionAsync(cancellationToken);
            var now = timeProvider.GetUtcNow();
            var actorRole = await RoleAssignmentAuthorization.GetLiveActorRoleAsync(
                db, userContext, permissions, IdentityPermissions.Users.Delete, now, cancellationToken);
            if (actorRole.IsFailure)
                return actorRole.Error;

            if (userContext.UserId == request.Id)
                return Error.Conflict("You cannot delete your own account.", "Identity.User.CannotDeleteSelf");

            var user = await db.Users.FirstOrDefaultAsync(u => u.Id == request.Id, cancellationToken);
            if (user is null)
                return Error.NotFound("User not found.", "Identity.User.NotFound");
            if (user.DeletedAtUtc is not null)
                return Result.Success();

            if (!user.RowVersion.AsSpan().SequenceEqual(request.RowVersion))
                return ConcurrencyErrors.Stale;

            if (await StationStaffAccessRules.HasPendingAsync(db, user.Id, cancellationToken))
                return StationStaffAccessRules.AlreadyPending;

            if (await UserLifecycleGuards.IsLastSignInCapableAdminAsync(db, user, now, cancellationToken)
                || await UserLifecycleGuards.IsLastLiveProtectedAdministratorAsync(db, user, cancellationToken))
            {
                return Error.Conflict(
                    "Cannot delete the last protected System Administrator.", "Identity.User.LastAdmin");
            }

            var externalReferenceId = user.ExternalReferenceId;
            var linkId = user.StationStaffLinkId;
            user.Delete(now);

            var sessions = await db.Sessions
                .Where(session => session.UserId == user.Id && session.RevokedAtUtc == null)
                .ToListAsync(cancellationToken);
            foreach (var session in sessions)
                session.Revoke(now);

            if (externalReferenceId is { } linkedRecordId)
            {
                db.Enqueue(new PortalUserDeactivated
                {
                    ExternalReferenceId = linkedRecordId,
                    UserId = user.Id,
                    UserType = user.UserType,
                    ReleaseEmail = true,
                    LinkId = linkId
                });
            }

            db.EnqueueAudit(audit, "identity", "User", user.Id, "User", user.Id, AuditActions.Deleted);
            await db.SaveChangesAsync(cancellationToken);
            await transaction.CommitAsync(cancellationToken);
            return Result.Success();
        }
        catch (DbUpdateConcurrencyException)
        {
            return ConcurrencyErrors.Stale;
        }
    }
}
