using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Contracts.Authorization;
using Identity.Application;
using Identity.Application.Abstractions;
using Identity.Application.Features.Roles;
using Identity.Domain.Authorization;
using Identity.Domain.Roles;
using Identity.Domain.Users;
using Identity.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace Identity.Infrastructure.Seeding;

/// <summary>
/// Seeds the System Administrator role (all permissions) and the bootstrap admin account.
/// Idempotent: safe to run on every startup.
/// </summary>
public sealed class IdentityDataSeeder(
    IdentityDbContext db,
    IPasswordHasher passwordHasher,
    IPermissionRegistry permissionRegistry,
    ITokenService tokenService,
    IInvitationNotifier invitationNotifier,
    TimeProvider timeProvider,
    IOptions<IdentityModuleOptions> options,
    ILogger<IdentityDataSeeder> logger)
{
    private readonly IdentityModuleOptions _options = options.Value;

    public async Task SeedAsync(CancellationToken cancellationToken = default)
    {
        var now = timeProvider.GetUtcNow();
        var normalizedAdminRole = IdentitySeedIds.SystemAdminRoleName.ToUpperInvariant();
        var adminPermissions = AllKnownPermissions();

        Role adminRole;
        await using (var roleTransaction =
            await db.BeginAccessManagementTransactionAsync(cancellationToken))
        {
            // Read only after taking the shared access-management lock. Multiple host instances can
            // seed concurrently, and a pre-lock tracked role would otherwise overwrite the grant
            // synchronized by the instance that acquired the lock first.
            var existingAdminRole = await db.Roles.FirstOrDefaultAsync(
                role => role.NormalizedName == normalizedAdminRole,
                cancellationToken);
            if (existingAdminRole is null)
            {
                var roleResult = Role.Create(
                    IdentitySeedIds.SystemAdminRoleName,
                    "Full system access. Seeded and protected.",
                    adminPermissions,
                    UserType.SystemAdministrator,
                    now,
                    isSystem: true);

                if (roleResult.IsFailure)
                {
                    logger.LogError("Failed to seed System Administrator role: {Error}", roleResult.Error.Description);
                    return;
                }

                adminRole = roleResult.Value;
                db.Roles.Add(adminRole);
                await db.SaveChangesAsync(cancellationToken);
                logger.LogInformation("Seeded System Administrator role {RoleId}.", adminRole.Id);
            }
            else
            {
                adminRole = existingAdminRole;

                // Keep the system admin role's permissions in sync as the catalog grows, without
                // writing/auditing every startup when the set is already correct.
                if (!HasSamePermissions(adminRole, adminPermissions))
                {
                    adminRole.SetPermissions(adminPermissions, now);

                    // The role grant, credential generations, refresh sessions, and replacement
                    // invitations form one authorization change and must commit atomically.
                    var invalidation = await RoleHolderAccessInvalidation.InvalidateAsync(
                        db,
                        [adminRole.Id],
                        invitationNotifier,
                        tokenService,
                        _options.InvitationExpiryHours,
                        now,
                        cancellationToken);
                    if (invalidation.IsFailure)
                        throw new InvalidOperationException(invalidation.Error.Description);

                    await db.SaveChangesAsync(cancellationToken);
                    logger.LogInformation("Synchronized System Administrator role permissions with the composed catalog.");
                }
            }

            await roleTransaction.CommitAsync(cancellationToken);
        }

        await RemoveRetiredPermissionsFromCustomRolesAsync(now, cancellationToken);

        await SeedBootstrapAdminAsync(adminRole.Id, now, cancellationToken);
        if (!await HasRecoverableProtectedAdministratorAsync(now, cancellationToken))
        {
            throw new InvalidOperationException(
                $"Identity bootstrap invariant failed: no live or recoverable System Administrator " +
                $"holds a protected system role after seeding. Verify Identity:Admin configuration " +
                $"and assign a non-deactivated, non-released administrator to the seeded " +
                $"'{IdentitySeedIds.SystemAdminRoleName}' role before restarting.");
        }

        await SeedDemoDataAsync(cancellationToken);
    }

    private async Task RemoveRetiredPermissionsFromCustomRolesAsync(
        DateTimeOffset now,
        CancellationToken cancellationToken)
    {
        await using var transaction =
            await db.BeginAccessManagementTransactionAsync(cancellationToken);

        var customRoles = await db.Roles
            .Where(role => !role.IsSystem)
            .ToListAsync(cancellationToken);
        var changedRoleIds = new List<Guid>();
        var changedRoleCount = 0;
        var retiredPermissionCount = 0;

        foreach (var role in customRoles)
        {
            var retained = role.Permissions.Where(permissionRegistry.IsKnown).ToList();
            var removedCount = role.Permissions.Count - retained.Count;
            if (removedCount == 0)
                continue;

            var result = role.SetPermissions(retained, now);
            if (result.IsFailure)
            {
                logger.LogWarning(
                    "Could not remove retired permissions from role {RoleId}: {Error}",
                    role.Id,
                    result.Error.Description);
                continue;
            }

            changedRoleCount++;
            changedRoleIds.Add(role.Id);
            retiredPermissionCount += removedCount;
        }

        if (changedRoleCount == 0)
        {
            await transaction.CommitAsync(cancellationToken);
            return;
        }

        var invalidation = await RoleHolderAccessInvalidation.InvalidateAsync(
            db,
            changedRoleIds,
            invitationNotifier,
            tokenService,
            _options.InvitationExpiryHours,
            now,
            cancellationToken);
        if (invalidation.IsFailure)
            throw new InvalidOperationException(invalidation.Error.Description);

        await db.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken);
        logger.LogInformation(
            "Removed {PermissionCount} retired permission assignments from {RoleCount} custom roles.",
            retiredPermissionCount,
            changedRoleCount);
    }

    private async Task SeedBootstrapAdminAsync(Guid adminRoleId, DateTimeOffset now, CancellationToken cancellationToken)
    {
        await using var transaction =
            await db.BeginAccessManagementTransactionAsync(cancellationToken);

        await SeedBootstrapAdminUnderAccessLockAsync(
            adminRoleId,
            now,
            cancellationToken);

        // Do not rely on a notifier implementation to persist the User/token. The production
        // notifier writes an outbox row, but logging/test implementations are intentionally no-op.
        await db.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken);
    }

    private async Task SeedBootstrapAdminUnderAccessLockAsync(
        Guid adminRoleId,
        DateTimeOffset now,
        CancellationToken cancellationToken)
    {
        var emailResult = Email.Create(_options.Admin.Email);
        if (emailResult.IsFailure)
        {
            logger.LogError("Cannot seed admin user: invalid configured email '{Email}'.", _options.Admin.Email);
            return;
        }

        var email = emailResult.Value;
        var existing = await db.Users.FirstOrDefaultAsync(
            u => u.Email.Value == email.Value && !u.LoginEmailReleased,
            cancellationToken);

        if (existing is not null)
        {
            // The same DbContext participated in earlier seeding transactions. Identity resolution
            // can return a tracked holder changed by another host between phases; refresh it after
            // acquiring this phase's access lock before making bootstrap/recovery decisions.
            await db.Entry(existing).ReloadAsync(cancellationToken);

            if (existing.UserType != UserType.SystemAdministrator)
            {
                await EnsureRecoverableProtectedAdministratorAsync(
                    email.Value,
                    now,
                    cancellationToken);
                logger.LogWarning(
                    "Configured bootstrap admin email {Email} belongs to a {UserType} account; seeding will not elevate it.",
                    email.Value, existing.UserType);
                return;
            }

            SecureToken? invitation = null;

            if (existing.RoleId != adminRoleId)
            {
                // Bootstrap is an initial-provisioning concern. Once administrators deliberately
                // change this user's role, startup must not silently undo that access decision.
                logger.LogInformation(
                    "Configured bootstrap administrator {Email} now uses role {RoleId}; preserving the assigned role.",
                    email.Value,
                    existing.RoleId);
            }

            if (ShouldRequeueBootstrapInvitation(existing, now))
            {
                invitation = tokenService.CreateSecureToken();
                var resendResult = existing.ResendInvitation(
                    invitation.Hash,
                    now.AddHours(_options.InvitationExpiryHours),
                    now);

                if (resendResult.IsFailure)
                {
                    logger.LogError("Failed to refresh bootstrap admin invitation for {Email}: {Error}", email.Value, resendResult.Error.Description);
                    return;
                }
            }

            if (invitation is not null)
            {
                // Commit the refreshed token and durable email outbox row together. If email
                // queueing fails, the old/expired invitation state remains retryable on startup.
                await invitationNotifier.SendInvitationAsync(
                    email.Value, existing.DisplayName, existing.Id, invitation.Value, cancellationToken);
                logger.LogInformation("Refreshed expired bootstrap admin invitation for {Email}. Activate via the emailed link.", email.Value);
            }

            // The recoverability predicate executes in SQL. Persist a freshly requeued invitation
            // inside this still-uncommitted transaction so that predicate observes the new token.
            await db.SaveChangesAsync(cancellationToken);
            await EnsureRecoverableProtectedAdministratorAsync(
                email.Value,
                now,
                cancellationToken);
            return;
        }

        // A deleted bootstrap account is an intentional administrative decision. The configured
        // email is reusable without startup silently provisioning another protected account.
        var wasDeleted = await db.Users.AnyAsync(
            u => u.Email.Value == email.Value && u.DeletedAtUtc != null,
            cancellationToken);
        if (wasDeleted)
        {
            await EnsureRecoverableProtectedAdministratorAsync(email.Value, now, cancellationToken);
            return;
        }

        if (string.IsNullOrWhiteSpace(_options.Admin.Password))
        {
            // Production posture: no default password. Bootstrap the administrator as an invitation;
            // the activation token is delivered by email (never logged or defaulted).
            var token = tokenService.CreateSecureToken();
            var inviteResult = User.Invite(
                email,
                _options.Admin.DisplayName,
                adminRoleId,
                token.Hash,
                now.AddHours(_options.InvitationExpiryHours),
                now);

            if (inviteResult.IsFailure)
            {
                logger.LogError("Failed to seed bootstrap admin invitation: {Error}", inviteResult.Error.Description);
                return;
            }

            db.Users.Add(inviteResult.Value);
            // Commit the first administrator and durable email outbox row together. The raw token is
            // never logged/stored; a queueing failure must not leave a stranded invited admin.
            await invitationNotifier.SendInvitationAsync(
                email.Value, _options.Admin.DisplayName, inviteResult.Value.Id, token.Value, cancellationToken);
            logger.LogInformation("Seeded bootstrap admin invitation for {Email}. Activate via the emailed link.", email.Value);
        }
        else
        {
            // Explicit password configured (development/test): create an already-active admin.
            var userResult = User.CreateActive(
                email,
                _options.Admin.DisplayName,
                adminRoleId,
                passwordHasher.Hash(_options.Admin.Password),
                now);

            if (userResult.IsFailure)
            {
                logger.LogError("Failed to seed admin user: {Error}", userResult.Error.Description);
                return;
            }

            db.Users.Add(userResult.Value);
            await db.SaveChangesAsync(cancellationToken);
            logger.LogInformation("Seeded bootstrap admin user {Email}.", email.Value);
        }
    }

    private async Task SeedDemoDataAsync(CancellationToken cancellationToken)
    {
        var demo = _options.DemoData;
        if (!demo.Enabled || (demo.RoleCount <= 0 && demo.UserCount <= 0))
            return;

        var now = timeProvider.GetUtcNow();
        var rolesCreated = 0;

        if (demo.RoleCount > 0)
        {
            var existingDemoRoleNames = await db.Roles
                .Where(r => r.Name.StartsWith("Demo Role "))
                .Select(r => r.NormalizedName)
                .ToHashSetAsync(cancellationToken);

            for (var i = 1; i <= demo.RoleCount; i++)
            {
                var roleName = $"Demo Role {i:000}";
                if (existingDemoRoleNames.Contains(roleName.ToUpperInvariant()))
                    continue;

                var roleResult = Role.Create(
                    roleName,
                    $"Pagination demo role {i}",
                    [IdentityPermissions.Roles.View],
                    UserType.SystemAdministrator,
                    now);

                if (roleResult.IsFailure)
                {
                    logger.LogWarning("Skipped demo role {Index}: {Error}", i, roleResult.Error.Description);
                    continue;
                }

                db.Roles.Add(roleResult.Value);
                rolesCreated++;
            }
        }

        Guid demoUserRoleId;
        const string demoUserRoleName = "Demo User Role";
        var demoUserRole = await db.Roles.FirstOrDefaultAsync(
            r => r.NormalizedName == demoUserRoleName.ToUpperInvariant(),
            cancellationToken);

        if (demoUserRole is null)
        {
            var demoUserRoleResult = Role.Create(
                demoUserRoleName,
                "Shared role for pagination demo users.",
                [IdentityPermissions.Users.View],
                UserType.SystemAdministrator,
                now);

            if (demoUserRoleResult.IsFailure)
            {
                logger.LogWarning("Failed to seed demo user role: {Error}", demoUserRoleResult.Error.Description);
                return;
            }

            demoUserRole = demoUserRoleResult.Value;
            db.Roles.Add(demoUserRole);
            rolesCreated++;
        }

        demoUserRoleId = demoUserRole.Id;

        if (rolesCreated > 0)
            await db.SaveChangesAsync(cancellationToken);

        if (demo.UserCount <= 0)
            return;

        var existingDemoUserEmails = await db.Users
            .Where(u => u.Email.Value.StartsWith("demo-user-"))
            .Select(u => u.Email.Value)
            .ToHashSetAsync(StringComparer.OrdinalIgnoreCase);

        var usersCreated = 0;
        for (var i = 1; i <= demo.UserCount; i++)
        {
            var email = $"demo-user-{i:000}@nags.sa";
            if (existingDemoUserEmails.Contains(email))
                continue;

            var emailResult = Email.Create(email);
            if (emailResult.IsFailure)
                continue;

            var userResult = User.CreateActive(
                emailResult.Value,
                $"Demo User {i:000}",
                demoUserRoleId,
                passwordHasher.Hash("Demo#12345"),
                now);

            if (userResult.IsFailure)
            {
                logger.LogWarning("Skipped demo user {Index}: {Error}", i, userResult.Error.Description);
                continue;
            }

            db.Users.Add(userResult.Value);
            usersCreated++;
        }

        if (usersCreated > 0)
        {
            await db.SaveChangesAsync(cancellationToken);
            logger.LogInformation(
                "Seeded pagination demo data: {RoleCount} roles and {UserCount} users.",
                rolesCreated,
                usersCreated);
        }
    }

    private List<string> AllKnownPermissions() => permissionRegistry.All.Select(p => p.Code).ToList();

    private static bool HasSamePermissions(Role role, IReadOnlyCollection<string> permissions)
    {
        if (role.Permissions.Count != permissions.Count)
            return false;

        return role.Permissions.ToHashSet(StringComparer.Ordinal).SetEquals(permissions);
    }

    /// <summary>
    /// Suspended and locked protected administrators remain recoverable. An active holder must
    /// have a password, and an invited holder must have a currently usable activation credential.
    /// Deactivated or login-email-released identities never satisfy the invariant.
    /// </summary>
    private Task<bool> HasRecoverableProtectedAdministratorAsync(
        DateTimeOffset now,
        CancellationToken cancellationToken) =>
        db.Users.AnyAsync(user =>
            user.UserType == UserType.SystemAdministrator
            && user.Status != UserStatus.Deactivated
            && !user.LoginEmailReleased
            && (user.Status == UserStatus.Suspended
                || (user.Status == UserStatus.Active && user.PasswordHash != null)
                || (user.Status == UserStatus.Invited
                    && user.InvitationToken != null
                    && user.InvitationExpiresAtUtc != null
                    && user.InvitationExpiresAtUtc > now))
            && db.Roles.Any(role =>
                role.Id == user.RoleId
                && role.IsSystem
                && role.CompatibleUserType == UserType.SystemAdministrator),
            cancellationToken);

    private async Task EnsureRecoverableProtectedAdministratorAsync(
        string configuredEmail,
        DateTimeOffset now,
        CancellationToken cancellationToken)
    {
        if (await HasRecoverableProtectedAdministratorAsync(now, cancellationToken))
            return;

        throw new InvalidOperationException(
            $"Identity bootstrap invariant failed: the configured bootstrap identity " +
            $"'{configuredEmail}' already exists, but no live or recoverable System Administrator " +
            $"holds a protected system role. Assign a non-deactivated, non-released System " +
            $"Administrator to the seeded '{IdentitySeedIds.SystemAdminRoleName}' role before " +
            $"restarting. Startup will not silently elevate the configured account.");
    }

    private static bool ShouldRequeueBootstrapInvitation(User user, DateTimeOffset now) =>
        user.Status == UserStatus.Invited
        && !user.StationStaffAccessPending
        && (user.InvitationToken is null
            || user.InvitationExpiresAtUtc is null
            || user.InvitationExpiresAtUtc <= now);
}
