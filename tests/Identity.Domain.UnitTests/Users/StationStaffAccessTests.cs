using BuildingBlocks.Contracts.Authorization;
using Identity.Domain.Users;
using Identity.Domain.Users.Events;
using Shouldly;

namespace Identity.Domain.UnitTests.Users;

public class StationStaffAccessTests
{
    private static readonly DateTimeOffset Now = new(2026, 12, 7, 12, 0, 0, TimeSpan.Zero);
    private static readonly Email LoginEmail = Email.Create("staff@example.test").Value;

    [Fact]
    public void Attach_and_detach_preserve_login_and_clear_previous_access_credentials()
    {
        var administratorRoleId = Guid.NewGuid();
        var staffRoleId = Guid.NewGuid();
        var staffMemberId = Guid.NewGuid();
        var attachId = Guid.NewGuid();
        var user = User.CreateActive(LoginEmail, "Staff Member", administratorRoleId, "password-hash", Now).Value;
        var userId = user.Id;
        var administratorStamp = user.SecurityStamp;
        user.RequestPasswordReset("reset-hash", Now.AddHours(1), Now).IsSuccess.ShouldBeTrue();

        user.ConvertStationStaffAccess(staffRoleId, staffMemberId, attachId, attach: true, Now).IsSuccess.ShouldBeTrue();

        user.Id.ShouldBe(userId);
        user.Email.ShouldBe(LoginEmail);
        user.PasswordHash.ShouldBe("password-hash");
        user.Status.ShouldBe(UserStatus.Active);
        user.UserType.ShouldBe(UserType.StationStaff);
        user.RoleId.ShouldBe(staffRoleId);
        user.ExternalReferenceId.ShouldBe(staffMemberId);
        user.StationStaffLinkId.ShouldBe(attachId);
        user.StationStaffAccessPending.ShouldBeTrue();
        user.PasswordResetToken.ShouldBeNull();
        user.SecurityStamp.ShouldNotBe(administratorStamp);
        user.CompleteStationStaffAccess(Now);

        var stationStaffStamp = user.SecurityStamp;
        user.RequestEmailChange(Email.Create("different@example.test").Value, "email-hash", Now.AddHours(1), Now)
            .IsSuccess.ShouldBeTrue();
        user.ConvertStationStaffAccess(administratorRoleId, staffMemberId, Guid.NewGuid(), attach: false, Now)
            .IsSuccess.ShouldBeTrue();

        user.Id.ShouldBe(userId);
        user.Email.ShouldBe(LoginEmail);
        user.UserType.ShouldBe(UserType.SystemAdministrator);
        user.RoleId.ShouldBe(administratorRoleId);
        user.ExternalReferenceId.ShouldBeNull();
        user.StationStaffLinkId.ShouldBeNull();
        user.PendingEmail.ShouldBeNull();
        user.SecurityStamp.ShouldNotBe(stationStaffStamp);
        user.StationStaffAccessPending.ShouldBeTrue();
        user.DomainEvents.OfType<UserAccessChangedEvent>().Count().ShouldBe(2);
    }

    [Fact]
    public void Invited_user_must_wait_for_conversion_to_finish_and_receive_a_new_invitation()
    {
        var user = User.Invite(LoginEmail, "Staff Member", Guid.NewGuid(), "old-hash", Now.AddHours(1), Now).Value;
        user.ConvertStationStaffAccess(Guid.NewGuid(), Guid.NewGuid(), Guid.NewGuid(), attach: true, Now).IsSuccess.ShouldBeTrue();

        user.Status.ShouldBe(UserStatus.Invited);
        user.ValidateInvitation("old-hash", Now).IsFailure.ShouldBeTrue();
        user.ResendInvitation("new-hash", Now.AddHours(1), Now).IsFailure.ShouldBeTrue();

        user.CompleteStationStaffAccess(Now);
        user.ResendInvitation("new-hash", Now.AddHours(1), Now).IsSuccess.ShouldBeTrue();
        user.ValidateInvitation("new-hash", Now).IsSuccess.ShouldBeTrue();
    }

    [Fact]
    public void Detach_requires_the_current_staff_member_link()
    {
        var staffMemberId = Guid.NewGuid();
        var roleId = Guid.NewGuid();
        var user = User.Invite(LoginEmail, "Staff Member", roleId, "old-hash", Now.AddHours(1), Now,
            UserType.StationStaff, staffMemberId).Value;

        var result = user.ConvertStationStaffAccess(Guid.NewGuid(), Guid.NewGuid(), Guid.NewGuid(), attach: false, Now);

        result.Error.Code.ShouldBe("Identity.User.AccountTypeTransitionNotAllowed");
        user.RoleId.ShouldBe(roleId);
        user.ExternalReferenceId.ShouldBe(staffMemberId);
        user.StationStaffAccessPending.ShouldBeFalse();
    }
}
