using MasterData.Domain.LegacySystem;
using BuildingBlocks.Domain.Aggregates;
using BuildingBlocks.Domain.Auditing;
using BuildingBlocks.Domain.Results;
using MasterData.Domain.Customers;

namespace MasterData.Domain.StaffMembers;

/// <summary>
/// An operational staff member assigned to a <see cref="Stations.Station"/> with a
/// <see cref="ManpowerTypes.ManpowerType"/>. Owns an optional employment contract, an optional working
/// schedule, and a reconciled-by-id collection of license assignments. Email is unique across staff.
/// A linked portal <c>User</c> is optional and assigned later via the portal-access workflow.
/// </summary>
public sealed class StaffMember : AggregateRoot<Guid>, ILegacySystemIdentified, IAuditable
{
    private readonly List<StaffMemberLicense> _licenses = [];

    private StaffMember() { }

    string IAuditable.AuditEntityType => "StaffMember";
    Guid IAuditable.AuditEntityId => Id;

    public string FullName { get; private set; } = null!;
    public string EmployeeId { get; private set; } = null!;
    public string Email { get; private set; } = null!;
    public Guid StationId { get; private set; }
    public Guid ManpowerTypeId { get; private set; }

    public DateOnly? EmploymentStartDate { get; private set; }
    public DateOnly? EmploymentEndDate { get; private set; }
    public int? WorkingScheduleMask { get; private set; }

    /// <summary>The provisioned portal user, set later via the portal-access workflow. Null until linked.</summary>
    public Guid? LinkedUserId { get; private set; }

    /// <summary>The requested login email awaiting Identity reverification for the linked user.</summary>
    public string? PendingLoginEmail { get; private set; }

    /// <summary>Safe, non-sensitive failure detail for the last linked login-email change attempt.</summary>
    public string? LoginEmailChangeFailureReason { get; private set; }

    /// <summary>Portal-access lifecycle state reflected from the Identity provisioning workflow.</summary>
    public PortalAccess.PortalAccessState PortalState { get; private set; } = PortalAccess.PortalAccessState.None;

    /// <summary>Correlates the latest provisioning request so stale replies cannot overwrite a newer one.</summary>
    public Guid? PortalCorrelationId { get; private set; }

    /// <summary>The reservation for an in-place change between a direct and staff account.</summary>
    public Guid? PortalConversionId { get; private set; }

    /// <summary>Distinguishes a converted link from earlier links to the same account.</summary>
    public Guid? PortalLinkId { get; private set; }

    /// <summary>Safe, non-sensitive failure detail when <see cref="PortalState"/> is Failed.</summary>
    public string? PortalFailureReason { get; private set; }

    public bool IsActive { get; private set; }
    public DateTimeOffset CreatedAtUtc { get; private set; }
    public DateTimeOffset? UpdatedAtUtc { get; private set; }

    /// <summary>Optimistic-concurrency token surfaced to clients as an ETag.</summary>
    public byte[] RowVersion { get; private set; } = [];
    public string? LegacySystemId { get; private set; }

    public Result SetLegacySystemId(string? value, DateTimeOffset now)
    {
        var normalized = LegacySystemIdRules.Normalize(value);
        if (normalized.IsFailure)
            return normalized.Error;

        if (LegacySystemId == normalized.Value)
            return Result.Success();

        LegacySystemId = normalized.Value;
        UpdatedAtUtc = now;
        return Result.Success();
    }

    public IReadOnlyList<StaffMemberLicense> Licenses => _licenses.AsReadOnly();

    public EmploymentContract? EmploymentContract =>
        EmploymentStartDate is { } start ? StaffMembers.EmploymentContract.Create(start, EmploymentEndDate).Value : null;

    public WorkingSchedule? WorkingSchedule =>
        WorkingScheduleMask is { } mask ? StaffMembers.WorkingSchedule.FromMask(mask) : null;

    public static Result<StaffMember> Create(
        string? fullName,
        string? employeeId,
        string? email,
        Guid stationId,
        Guid manpowerTypeId,
        EmploymentContract? employmentContract,
        WorkingSchedule? workingSchedule,
        DateTimeOffset now,
        Guid? id = null)
    {
        var nameCheck = ValidateName(fullName);
        if (nameCheck.IsFailure)
            return nameCheck.Error;

        var employeeIdCheck = NormalizeEmployeeId(employeeId);
        if (employeeIdCheck.IsFailure)
            return employeeIdCheck.Error;

        var emailCheck = NormalizeEmail(email);
        if (emailCheck.IsFailure)
            return emailCheck.Error;

        if (stationId == Guid.Empty)
            return Error.Validation("A station is required.", "MasterData.StaffMember.StationRequired");

        if (manpowerTypeId == Guid.Empty)
            return Error.Validation("A manpower type is required.", "MasterData.StaffMember.ManpowerTypeRequired");

        return new StaffMember
        {
            Id = id ?? Guid.NewGuid(),
            FullName = nameCheck.Value,
            EmployeeId = employeeIdCheck.Value,
            Email = emailCheck.Value,
            StationId = stationId,
            ManpowerTypeId = manpowerTypeId,
            EmploymentStartDate = employmentContract?.StartDate,
            EmploymentEndDate = employmentContract?.EndDate,
            WorkingScheduleMask = workingSchedule?.ToMask(),
            IsActive = true,
            CreatedAtUtc = now
        };
    }

    public Result Update(
        string? fullName,
        string? employeeId,
        string? email,
        Guid stationId,
        Guid manpowerTypeId,
        EmploymentContract? employmentContract,
        WorkingSchedule? workingSchedule,
        DateTimeOffset now)
    {
        var nameCheck = ValidateName(fullName);
        if (nameCheck.IsFailure)
            return nameCheck.Error;

        var employeeIdCheck = NormalizeEmployeeId(employeeId);
        if (employeeIdCheck.IsFailure)
            return employeeIdCheck.Error;

        var emailCheck = NormalizeEmail(email);
        if (emailCheck.IsFailure)
            return emailCheck.Error;

        if (stationId == Guid.Empty)
            return Error.Validation("A station is required.", "MasterData.StaffMember.StationRequired");

        if (manpowerTypeId == Guid.Empty)
            return Error.Validation("A manpower type is required.", "MasterData.StaffMember.ManpowerTypeRequired");

        if (PortalConversionId is not null && (StationId != stationId || Email != emailCheck.Value))
            return PortalConversionPending();

        FullName = nameCheck.Value;
        EmployeeId = employeeIdCheck.Value;
        Email = emailCheck.Value;
        StationId = stationId;
        ManpowerTypeId = manpowerTypeId;
        EmploymentStartDate = employmentContract?.StartDate;
        EmploymentEndDate = employmentContract?.EndDate;
        WorkingScheduleMask = workingSchedule?.ToMask();
        UpdatedAtUtc = now;
        return Result.Success();
    }

    /// <summary>
    /// Reassigns this staff member to another station without touching profile, schedule,
    /// manpower, license, or portal-access data.
    /// </summary>
    public Result ReassignStation(Guid stationId, DateTimeOffset now)
    {
        if (stationId == Guid.Empty)
            return Error.Validation("A station is required.", "MasterData.StaffMember.StationRequired");

        if (StationId == stationId)
            return Error.Validation("The staff member is already assigned to this station.", "MasterData.StaffMember.StationUnchanged");

        if (PortalConversionId is not null)
            return PortalConversionPending();

        StationId = stationId;
        UpdatedAtUtc = now;
        return Result.Success();
    }

    /// <summary>
    /// Reconciles license assignments by stable id: existing assignments are updated, missing ones are
    /// removed, and id-less ones are created. A staff member cannot hold the same License type twice.
    /// </summary>
    public Result ReconcileLicenses(IReadOnlyCollection<LicenseAssignmentItem> incoming, DateTimeOffset now)
    {
        var duplicateType = incoming
            .GroupBy(x => x.LicenseId)
            .FirstOrDefault(g => g.Count() > 1);
        if (duplicateType is not null)
            return Error.Conflict("A staff member cannot hold the same license type more than once.", "MasterData.StaffMemberLicense.DuplicateLicense");

        var keepIds = new HashSet<Guid>();
        foreach (var item in incoming)
        {
            if (item.Id is { } existingId && existingId != Guid.Empty)
            {
                var existing = _licenses.FirstOrDefault(l => l.Id == existingId);
                if (existing is null)
                    return Error.NotFound("A referenced license assignment does not exist.", "MasterData.StaffMemberLicense.NotFound");

                var updateResult = existing.Update(item.LicenseId, item.LicenseNumber);
                if (updateResult.IsFailure)
                    return updateResult.Error;

                keepIds.Add(existingId);
            }
            else
            {
                var createResult = StaffMemberLicense.Create(Id, item.LicenseId, item.LicenseNumber);
                if (createResult.IsFailure)
                    return createResult.Error;

                _licenses.Add(createResult.Value);
                keepIds.Add(createResult.Value.Id);
            }
        }

        foreach (var orphan in _licenses.Where(l => !keepIds.Contains(l.Id)).ToList())
            _licenses.Remove(orphan);

        UpdatedAtUtc = now;
        return Result.Success();
    }

    public Result Activate(DateTimeOffset now)
    {
        if (IsActive)
            return Result.Success();

        IsActive = true;
        UpdatedAtUtc = now;
        return Result.Success();
    }

    public Result Deactivate(DateTimeOffset now)
    {
        if (!IsActive)
            return Result.Success();

        IsActive = false;
        UpdatedAtUtc = now;
        return Result.Success();
    }

    /// <summary>Begins a portal-access request, recording the correlation id of this attempt.</summary>
    public void RequestPortalAccess(Guid correlationId, DateTimeOffset now)
    {
        PortalCorrelationId = correlationId;
        PortalState = PortalAccess.PortalAccessState.Provisioning;
        PortalFailureReason = null;
        PendingLoginEmail = null;
        LoginEmailChangeFailureReason = null;
        UpdatedAtUtc = now;
    }

    public Result ReservePortalConversion(Guid operationId, Guid userId, Guid? linkId, bool attach, string loginEmail, DateTimeOffset now)
    {
        if (PortalConversionId == operationId)
            return Result.Success();

        if (PortalConversionId is not null)
            return PortalConversionPending();

        if (attach)
        {
            if (!IsActive || !string.Equals(Email, loginEmail, StringComparison.Ordinal))
                return Error.Conflict("The staff member is no longer eligible to link.", "Identity.User.StaffMemberUnavailable");

            if (LinkedUserId is not null || PortalState == PortalAccess.PortalAccessState.Provisioning)
                return Error.Conflict("The staff member already has portal access or a pending invitation.", "Identity.User.StaffMemberAlreadyLinked");
        }
        else if (LinkedUserId != userId || PortalLinkId != linkId)
        {
            return Error.Conflict("The staff member's linked account has changed.", "Identity.User.StaffLinkChanged");
        }

        PortalConversionId = operationId;
        UpdatedAtUtc = now;
        return Result.Success();
    }

    public void CompletePortalAttachment(Guid operationId, Guid userId, bool invited, bool suspended, DateTimeOffset now)
    {
        LinkedUserId = userId;
        PortalLinkId = operationId;
        PortalCorrelationId = null;
        PortalFailureReason = null;
        PortalState = suspended ? PortalAccess.PortalAccessState.Suspended
            : invited ? PortalAccess.PortalAccessState.Invited : PortalAccess.PortalAccessState.Active;
        ClearPortalConversion(now);
    }

    public void ClearPortalConversion(DateTimeOffset now)
    {
        PortalConversionId = null;
        UpdatedAtUtc = now;
    }

    private static Error PortalConversionPending() => Error.Conflict(
        "A portal account type change is already in progress for this staff member.",
        "Identity.User.StaffConversionPending");

    /// <summary>
    /// Links the provisioned portal user when consuming the Identity reply. Ignores stale replies
    /// whose correlation id does not match the latest request.
    /// </summary>
    public void LinkUser(Guid userId, Guid? correlationId, DateTimeOffset now)
    {
        if (!MatchesProvisioningRequest(correlationId))
            return;

        LinkedUserId = userId;
        PortalState = PortalAccess.PortalAccessState.Invited;
        PortalFailureReason = null;
        UpdatedAtUtc = now;
    }

    /// <summary>Marks a linked login-email change as awaiting Identity verification.</summary>
    public void MarkLoginEmailChangePending(string pendingEmail, DateTimeOffset now)
    {
        if (LinkedUserId is null)
            return;

        PendingLoginEmail = pendingEmail;
        LoginEmailChangeFailureReason = null;
        UpdatedAtUtc = now;
    }

    /// <summary>Clears the pending marker after Identity confirms the linked login-email change.</summary>
    public void ConfirmLoginEmailChange(Guid userId, string confirmedEmail, DateTimeOffset now)
    {
        if (LinkedUserId != userId)
            return;

        if (PendingLoginEmail is null)
        {
            if (!string.Equals(Email, confirmedEmail, StringComparison.Ordinal))
                return;
        }
        else if (!string.Equals(PendingLoginEmail, confirmedEmail, StringComparison.Ordinal))
        {
            return;
        }

        PendingLoginEmail = null;
        LoginEmailChangeFailureReason = null;
        UpdatedAtUtc = now;
    }

    /// <summary>Clears a pending linked login-email change and stores a visible retry reason.</summary>
    public void MarkLoginEmailChangeFailed(Guid userId, string attemptedEmail, string reason, DateTimeOffset now)
    {
        if (LinkedUserId != userId)
            return;

        if (PendingLoginEmail is null)
        {
            if (!string.Equals(Email, attemptedEmail, StringComparison.Ordinal))
                return;
        }
        else if (!string.Equals(PendingLoginEmail, attemptedEmail, StringComparison.Ordinal))
        {
            return;
        }

        PendingLoginEmail = null;
        LoginEmailChangeFailureReason = reason;
        UpdatedAtUtc = now;
    }

    /// <summary>Marks the linked portal account active after the invited user completes activation.</summary>
    public void MarkPortalActive(Guid userId, DateTimeOffset now)
    {
        if (!IsActive || LinkedUserId != userId)
            return;

        PortalState = PortalAccess.PortalAccessState.Active;
        PortalFailureReason = null;
        UpdatedAtUtc = now;
    }

    /// <summary>Marks a restored linked portal account invited again when it has not activated yet.</summary>
    public void MarkPortalInvited(Guid userId, DateTimeOffset now)
    {
        if (!IsActive || LinkedUserId != userId)
            return;

        PortalState = PortalAccess.PortalAccessState.Invited;
        PortalFailureReason = null;
        UpdatedAtUtc = now;
    }

    /// <summary>Records a provisioning failure (visible, retryable) for the matching request.</summary>
    public void MarkPortalFailed(Guid? correlationId, string reason, DateTimeOffset now)
    {
        if (!MatchesProvisioningRequest(correlationId))
            return;

        PortalState = PortalAccess.PortalAccessState.Failed;
        PortalFailureReason = reason;
        UpdatedAtUtc = now;
    }

    /// <summary>Marks portal access suspended (record or parent deactivated). Keeps the User link.</summary>
    public void SuspendPortal(DateTimeOffset now)
    {
        if (PortalState is PortalAccess.PortalAccessState.None or PortalAccess.PortalAccessState.Suspended)
            return;

        PortalState = PortalAccess.PortalAccessState.Suspended;
        UpdatedAtUtc = now;
    }

    /// <summary>Clears the linked portal user (e.g. after a permanent removal that releases the login email).</summary>
    public void UnlinkUser(DateTimeOffset now)
    {
        LinkedUserId = null;
        PortalLinkId = null;
        PendingLoginEmail = null;
        LoginEmailChangeFailureReason = null;
        PortalState = PortalAccess.PortalAccessState.None;
        PortalCorrelationId = null;
        PortalFailureReason = null;
        UpdatedAtUtc = now;
    }

    public bool MatchesProvisioningRequest(Guid? correlationId) =>
        PortalState == PortalAccess.PortalAccessState.Provisioning && PortalCorrelationId == correlationId;

    private static Result<string> ValidateName(string? fullName)
    {
        if (string.IsNullOrWhiteSpace(fullName))
            return Error.Validation("Full name is required.", "MasterData.StaffMember.NameRequired");

        var trimmed = fullName.Trim();
        if (trimmed.Length > 200)
            return Error.Validation("Full name must be at most 200 characters.", "MasterData.StaffMember.NameTooLong");

        return trimmed;
    }

    private static Result<string> NormalizeEmail(string? email)
    {
        if (string.IsNullOrWhiteSpace(email))
            return Error.Validation("Email is required.", "MasterData.StaffMember.EmailRequired");

        var normalized = email.Trim().ToLowerInvariant();
        if (normalized.Length > 256 || !EmailValidation.IsValid(normalized))
            return Error.Validation("Email is invalid.", "MasterData.StaffMember.EmailInvalid");

        return normalized;
    }

    private static Result<string> NormalizeEmployeeId(string? employeeId)
    {
        if (string.IsNullOrWhiteSpace(employeeId))
            return Error.Validation("Employee ID is required.", "MasterData.StaffMember.EmployeeIdRequired");

        var normalized = employeeId.Trim().ToUpperInvariant();
        if (normalized.Length > 50)
            return Error.Validation("Employee ID must be at most 50 characters.", "MasterData.StaffMember.EmployeeIdTooLong");

        return normalized;
    }
}

/// <summary>An incoming license assignment for reconciliation. A null/empty <see cref="Id"/> creates a new assignment.</summary>
public sealed record LicenseAssignmentItem(Guid? Id, Guid LicenseId, string? LicenseNumber);
