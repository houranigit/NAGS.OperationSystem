using BuildingBlocks.Contracts.Authorization;
using BuildingBlocks.Domain.Results;
using Identity.Domain.Users.Events;

namespace Identity.Domain.Users;

public sealed partial class User
{
    /// <summary>Identifies the current station staff link. Previously provisioned links have no generation.</summary>
    public Guid? StationStaffLinkId { get; private set; }

    /// <summary>Blocks sign-in while MasterData finalizes a committed account conversion.</summary>
    public bool StationStaffAccessPending { get; private set; }

    public Result ConvertStationStaffAccess(
        Guid roleId,
        Guid staffMemberId,
        Guid operationId,
        bool attach,
        DateTimeOffset now)
    {
        if (roleId == Guid.Empty || staffMemberId == Guid.Empty || operationId == Guid.Empty)
            return Error.Validation("A role, staff member and operation are required.", "Identity.User.StationAccessInvalid");

        if (Status == UserStatus.Deactivated || LoginEmailReleased || StationStaffAccessPending)
            return Error.Conflict("The account cannot change type in its current state.", "Identity.User.StationAccessUnavailable");

        var targetType = attach ? UserType.StationStaff : UserType.SystemAdministrator;
        var validSource = attach
            ? UserType == UserType.SystemAdministrator && ExternalReferenceId is null
            : UserType == UserType.StationStaff && ExternalReferenceId == staffMemberId;
        if (!validSource)
            return Error.Conflict("The user's current account type or staff link has changed.", "Identity.User.AccountTypeTransitionNotAllowed");

        var previousRoleId = RoleId;
        var previousUserType = UserType;
        RoleId = roleId;
        UserType = targetType;
        ExternalReferenceId = attach ? staffMemberId : null;
        StationStaffLinkId = attach ? operationId : null;
        StationStaffAccessPending = true;
        InvitationToken = null;
        InvitationExpiresAtUtc = null;
        InvalidateAccessCredentials(now);
        RaiseDomainEvent(new UserAccessChangedEvent(Id, previousRoleId, roleId, previousUserType, targetType));
        return Result.Success();
    }

    public void CompleteStationStaffAccess(DateTimeOffset now)
    {
        StationStaffAccessPending = false;
        UpdatedAtUtc = now;
    }
}
