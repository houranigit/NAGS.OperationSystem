namespace Identity.Domain.Users;

public enum StationStaffAccessChangeStatus
{
    AwaitingReservation,
    AwaitingMasterData,
    Completed,
    Failed
}

/// <summary>Tracks an in-place account conversion across the Identity and MasterData outboxes.</summary>
public sealed class StationStaffAccessChange
{
    private StationStaffAccessChange() { }

    public StationStaffAccessChange(
        Guid userId,
        Guid staffMemberId,
        Guid actorId,
        Guid targetRoleId,
        byte[] expectedUserRowVersion,
        byte[] expectedTargetRolePermissions,
        bool attach,
        DateTimeOffset createdAtUtc)
    {
        Id = Guid.NewGuid();
        UserId = userId;
        StaffMemberId = staffMemberId;
        ActorId = actorId;
        TargetRoleId = targetRoleId;
        ExpectedUserRowVersion = expectedUserRowVersion;
        ExpectedTargetRolePermissions = expectedTargetRolePermissions;
        Attach = attach;
        CreatedAtUtc = createdAtUtc;
    }

    public Guid Id { get; private set; }
    public Guid UserId { get; private set; }
    public Guid StaffMemberId { get; private set; }
    public Guid ActorId { get; private set; }
    public Guid TargetRoleId { get; private set; }
    public byte[] ExpectedUserRowVersion { get; private set; } = [];
    public byte[] ExpectedTargetRolePermissions { get; private set; } = [];
    public bool Attach { get; private set; }
    public DateTimeOffset CreatedAtUtc { get; private set; }
    public StationStaffAccessChangeStatus Status { get; private set; }
    public string? ErrorCode { get; private set; }

    public void AwaitMasterData(string? errorCode = null)
    {
        Status = StationStaffAccessChangeStatus.AwaitingMasterData;
        ErrorCode = errorCode;
    }

    public void Complete(string? errorCode = null)
    {
        ErrorCode = errorCode ?? ErrorCode;
        Status = ErrorCode is null
            ? StationStaffAccessChangeStatus.Completed
            : StationStaffAccessChangeStatus.Failed;
    }
}
