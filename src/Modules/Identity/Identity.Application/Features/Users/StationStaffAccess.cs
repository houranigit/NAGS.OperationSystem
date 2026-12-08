using System.Security.Cryptography;
using System.Text;
using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Application.Persistence;
using BuildingBlocks.Contracts.Authorization;
using BuildingBlocks.Domain.Results;
using FluentValidation;
using Identity.Application.Abstractions;
using Identity.Application.Authorization;
using Identity.Contracts;
using Identity.Domain.Authorization;
using Identity.Domain.Roles;
using Identity.Domain.Users;
using MasterData.Contracts.Readers;
using Microsoft.EntityFrameworkCore;

namespace Identity.Application.Features.Users;

public sealed record StationStaffAccessStatusDto(Guid? OperationId, string Status, string? ErrorCode);
public sealed record StationStaffAccessOptionDto(Guid StaffMemberId, string FullName, string StationName, string RowVersion);

public static class StationStaffAccessPermissions
{
    public const string GrantStaffAccess = "masterdata.staff-members.grant-access";
}

public sealed record ConvertStationStaffAccessCommand(Guid UserId, Guid RoleId, Guid? StaffMemberId, byte[]? StaffRowVersion, byte[] RowVersion)
    : ICommand<StationStaffAccessStatusDto>;

public sealed class ConvertStationStaffAccessCommandValidator : AbstractValidator<ConvertStationStaffAccessCommand>
{
    public ConvertStationStaffAccessCommandValidator()
    {
        RuleFor(request => request.UserId).NotEmpty();
        RuleFor(request => request.RoleId).NotEmpty();
        RuleFor(request => request.RowVersion).Must(version => version is { Length: 8 });
    }
}

public sealed class ConvertStationStaffAccessCommandHandler(
    IIdentityDbContext db,
    IUserContext userContext,
    IPermissionRegistry permissions,
    TimeProvider timeProvider)
    : ICommandHandler<ConvertStationStaffAccessCommand, StationStaffAccessStatusDto>
{
    public async Task<Result<StationStaffAccessStatusDto>> Handle(ConvertStationStaffAccessCommand request, CancellationToken cancellationToken)
    {
        var claimAccess = StationStaffAccessRules.EnsureClaimAccess(userContext);
        if (claimAccess.IsFailure)
            return claimAccess.Error;

        if (userContext.UserId is not { } actorId)
            return StationStaffAccessRules.Forbidden;

        if (request.UserId == actorId)
            return Error.Conflict("You cannot change your own role or account type.", "Identity.User.CannotAssignRoleSelf");

        try
        {
            await using var transaction = await db.BeginAccessManagementTransactionAsync(cancellationToken);
            var now = timeProvider.GetUtcNow();
            var actorRole = await StationStaffAccessRules.GetLiveActorAsync(db, actorId, permissions, now, cancellationToken);
            if (actorRole.IsFailure)
                return actorRole.Error;

            var user = await db.Users.FirstOrDefaultAsync(candidate => candidate.Id == request.UserId, cancellationToken);
            if (user is null || user.DeletedAtUtc is not null)
                return StationStaffAccessRules.UserNotFound;

            var latest = await db.StationStaffAccessChanges.Where(change => change.UserId == user.Id)
                .OrderByDescending(change => change.Status == StationStaffAccessChangeStatus.AwaitingReservation ||
                    change.Status == StationStaffAccessChangeStatus.AwaitingMasterData)
                .ThenByDescending(change => change.CreatedAtUtc).ThenByDescending(change => change.Id)
                .FirstOrDefaultAsync(cancellationToken);
            if (latest is not null)
            {
                if (latest.Status != StationStaffAccessChangeStatus.Failed && latest.ActorId == actorId
                    && latest.TargetRoleId == request.RoleId && latest.ExpectedUserRowVersion.AsSpan().SequenceEqual(request.RowVersion)
                    && (latest.Attach ? request.StaffMemberId == latest.StaffMemberId : request.StaffMemberId is null))
                {
                    return StationStaffAccessRules.ToDto(latest);
                }

                if (latest.Status is StationStaffAccessChangeStatus.AwaitingReservation or StationStaffAccessChangeStatus.AwaitingMasterData)
                    return StationStaffAccessRules.AlreadyPending;
            }

            if (!user.RowVersion.AsSpan().SequenceEqual(request.RowVersion))
                return ConcurrencyErrors.Stale;

            var attach = user.UserType == UserType.SystemAdministrator;
            if (!attach && user.UserType != UserType.StationStaff)
                return StationStaffAccessRules.InvalidTransition;

            if (attach && (!userContext.HasPermission(StationStaffAccessPermissions.GrantStaffAccess) ||
                           !actorRole.Value.HasPermission(StationStaffAccessPermissions.GrantStaffAccess)))
            {
                return StationStaffAccessRules.GrantStaffAccessForbidden;
            }

            var staffMemberId = attach ? request.StaffMemberId : user.ExternalReferenceId;
            if (staffMemberId is null || staffMemberId == Guid.Empty ||
                (attach && request.StaffRowVersion is not { Length: 8 }) ||
                (!attach && (request.StaffMemberId is not null || request.StaffRowVersion is not null)))
            {
                return Error.Validation("A current staff member selection is required when assigning Station Staff access.",
                    "Identity.User.StationStaffSelectionRequired");
            }

            var roles = await StationStaffAccessRules.GetRolesAsync(db, user, request.RoleId, attach, permissions, cancellationToken);
            if (roles.IsFailure)
                return roles.Error;

            var (currentRole, targetRole) = roles.Value;
            var currentCeiling = RoleAssignmentAuthorization.EnsureWithinPermissionCeiling(userContext, actorRole.Value, currentRole, isCurrentRole: true);
            if (currentCeiling.IsFailure)
                return currentCeiling.Error;

            var targetCeiling = RoleAssignmentAuthorization.EnsureWithinPermissionCeiling(userContext, actorRole.Value, targetRole, isCurrentRole: false);
            if (targetCeiling.IsFailure)
                return targetCeiling.Error;

            var canChange = await StationStaffAccessRules.EnsureCanChangeAsync(db, user, attach, now, cancellationToken);
            if (canChange.IsFailure)
                return canChange.Error;

            var change = new StationStaffAccessChange(user.Id, staffMemberId.Value, actorId, targetRole.Id,
                user.RowVersion, StationStaffAccessRules.PermissionFingerprint(targetRole), attach, now);
            db.StationStaffAccessChanges.Add(change);
            db.Enqueue(new StationStaffAccessReservationRequested
            {
                OperationId = change.Id,
                UserId = user.Id,
                StaffMemberId = change.StaffMemberId,
                LoginEmail = user.Email.Value,
                Attach = attach,
                ExpectedStaffRowVersion = request.StaffRowVersion,
                LinkId = user.StationStaffLinkId
            });
            await db.SaveChangesAsync(cancellationToken);
            await transaction.CommitAsync(cancellationToken);
            return StationStaffAccessRules.ToDto(change);
        }
        catch (DbUpdateConcurrencyException)
        {
            return ConcurrencyErrors.Stale;
        }
    }
}

public sealed record GetStationStaffAccessStatusQuery(Guid UserId, Guid? OperationId)
    : IQuery<StationStaffAccessStatusDto>;

public sealed class GetStationStaffAccessStatusQueryHandler(IIdentityDbContext db)
    : IQueryHandler<GetStationStaffAccessStatusQuery, StationStaffAccessStatusDto>
{
    public async Task<Result<StationStaffAccessStatusDto>> Handle(GetStationStaffAccessStatusQuery request, CancellationToken cancellationToken)
    {
        if (!await db.Users.AnyAsync(user => user.Id == request.UserId && user.DeletedAtUtc == null, cancellationToken))
            return StationStaffAccessRules.UserNotFound;

        var query = db.StationStaffAccessChanges.AsNoTracking().Where(change => change.UserId == request.UserId);
        if (request.OperationId is { } id)
            query = query.Where(change => change.Id == id);

        var change = await query.OrderByDescending(operation => operation.CreatedAtUtc).ThenByDescending(operation => operation.Id)
            .FirstOrDefaultAsync(cancellationToken);
        return change is null
            ? new StationStaffAccessStatusDto(null, "None", null)
            : StationStaffAccessRules.ToDto(change);
    }
}

public sealed record GetStationStaffAccessOptionsQuery(Guid UserId) : IQuery<IReadOnlyList<StationStaffAccessOptionDto>>;

public sealed class GetStationStaffAccessOptionsQueryHandler(
    IIdentityDbContext db,
    IStationStaffAccessReader staffReader)
    : IQueryHandler<GetStationStaffAccessOptionsQuery, IReadOnlyList<StationStaffAccessOptionDto>>
{
    public async Task<Result<IReadOnlyList<StationStaffAccessOptionDto>>> Handle(GetStationStaffAccessOptionsQuery request, CancellationToken cancellationToken)
    {
        var user = await db.Users.AsNoTracking().FirstOrDefaultAsync(candidate =>
            candidate.Id == request.UserId && candidate.DeletedAtUtc == null, cancellationToken);
        if (user is null)
            return StationStaffAccessRules.UserNotFound;

        if (user.UserType != UserType.SystemAdministrator || user.LoginEmailReleased || user.Status == UserStatus.Deactivated)
            return StationStaffAccessRules.InvalidTransition;

        var candidates = await staffReader.GetEligibleStaffAsync(user.Email.Value, cancellationToken);
        return candidates.Select(candidate => new StationStaffAccessOptionDto(candidate.StaffMemberId, candidate.FullName,
            candidate.StationName, Convert.ToBase64String(candidate.RowVersion))).ToArray();
    }
}

internal static class StationStaffAccessRules
{
    public static readonly Error Forbidden = Error.Forbidden(
        "Changing station staff access requires role assignment and account-type permissions.",
        "Identity.User.StationAccessForbidden");

    public static readonly Error GrantStaffAccessForbidden = Error.Forbidden(
        "Linking a login to a staff member requires staff grant-access permission.", "Identity.User.StationAccessForbidden");

    public static readonly Error AlreadyPending = Error.Conflict(
        "This user's account type change is still being processed.", "Identity.User.StationAccessPending");

    public static readonly Error InvalidTransition = Error.Conflict(
        "Select a compatible role to convert between System Administrator and Station Staff.",
        "Identity.User.AccountTypeTransitionNotAllowed");

    public static readonly Error UserNotFound = Error.NotFound("User not found.", "Identity.User.NotFound");

    public static Task<bool> HasPendingAsync(IIdentityDbContext db, Guid userId, CancellationToken cancellationToken) =>
        PendingChanges(db, userId).AnyAsync(cancellationToken);

    public static IQueryable<StationStaffAccessChange> PendingChanges(IIdentityDbContext db, Guid userId) =>
        db.StationStaffAccessChanges.Where(change => change.UserId == userId &&
            (change.Status == StationStaffAccessChangeStatus.AwaitingReservation || change.Status == StationStaffAccessChangeStatus.AwaitingMasterData));

    public static StationStaffAccessStatusDto ToDto(StationStaffAccessChange change) => new(change.Id,
        change.Status switch
        {
            StationStaffAccessChangeStatus.Completed => "Completed",
            StationStaffAccessChangeStatus.Failed => "Failed",
            _ => "Pending"
        }, change.ErrorCode);

    public static Result EnsureClaimAccess(IUserContext actor) =>
        actor.UserType == UserType.SystemAdministrator && actor.HasPermission(IdentityPermissions.Users.AssignRole) &&
        actor.HasPermission(IdentityPermissions.Users.ChangeAccountType)
            ? Result.Success()
            : Forbidden;

    public static async Task<Result<Role>> GetLiveActorAsync(IIdentityDbContext db, Guid actorId, IPermissionRegistry permissions,
        DateTimeOffset now, CancellationToken cancellationToken)
    {
        var actorRole = await RoleAssignmentAuthorization.GetLiveActorRoleAsync(db, actorId, permissions,
            IdentityPermissions.Users.AssignRole, now, cancellationToken);
        if (actorRole.IsFailure || !actorRole.Value.HasPermission(IdentityPermissions.Users.ChangeAccountType))
        {
            return Forbidden;
        }

        return actorRole.Value;
    }

    public static byte[] PermissionFingerprint(Role role) =>
        SHA256.HashData(Encoding.UTF8.GetBytes(string.Join('\n', role.Permissions.Order(StringComparer.Ordinal))));

    public static async Task<Result<(Role CurrentRole, Role TargetRole)>> GetRolesAsync(IIdentityDbContext db, User user,
        Guid roleId, bool attach, IPermissionRegistry permissions, CancellationToken cancellationToken)
    {
        var current = await db.Roles.FirstOrDefaultAsync(role => role.Id == user.RoleId, cancellationToken);
        if (current is null || current.CompatibleUserType != user.UserType ||
            RolePermissionValidator.Validate(current.Permissions.ToList(), current.CompatibleUserType, permissions).IsFailure)
        {
            return Error.Conflict("The user's current role is missing or invalid.", "Identity.User.CurrentRoleInvalid");
        }

        var selected = await db.Roles.FirstOrDefaultAsync(role => role.Id == roleId, cancellationToken);
        if (selected is null)
            return Error.Validation("The selected role does not exist.", "Identity.User.RoleNotFound");

        var targetType = attach ? UserType.StationStaff : UserType.SystemAdministrator;
        if (selected.CompatibleUserType != targetType)
            return InvalidTransition;

        if (RolePermissionValidator.Validate(selected.Permissions.ToList(), selected.CompatibleUserType, permissions).IsFailure)
            return Error.Conflict("The selected role has an invalid permission configuration.", "Identity.User.SelectedRoleInvalid");

        return (current, selected);
    }

    public static async Task<Result> EnsureCanChangeAsync(IIdentityDbContext db, User user, bool attach, DateTimeOffset now,
        CancellationToken cancellationToken)
    {
        if (user.Status == UserStatus.Deactivated || user.LoginEmailReleased || user.StationStaffAccessPending)
            return Error.Conflict("The account cannot change type in its current state.", "Identity.User.StationAccessUnavailable");

        if (attach &&
            (await UserLifecycleGuards.IsLastLiveProtectedAdministratorAsync(db, user, cancellationToken) ||
             await UserLifecycleGuards.IsLastSignInCapableAdminAsync(db, user, now, cancellationToken)))
        {
            return Error.Conflict("Cannot remove access from the last protected System Administrator.", "Identity.User.LastAdmin");
        }

        return Result.Success();
    }
}
