using BuildingBlocks.Contracts.Messaging;

namespace Identity.Contracts;

/// <summary>Identity accepted a request that needs to reserve a MasterData staff record.</summary>
public sealed record StationStaffAccessReservationRequested : IntegrationEvent
{
    public required Guid OperationId { get; init; }
    public required Guid UserId { get; init; }
    public required Guid StaffMemberId { get; init; }
    public required bool Attach { get; init; }
    public required string LoginEmail { get; init; }
    public byte[]? ExpectedStaffRowVersion { get; init; }
    public Guid? LinkId { get; init; }
}

public enum StationStaffAccessChangeAction
{
    Attach,
    Detach,
    Cancel
}

/// <summary>Identity committed the change or rejected it after MasterData reserved the record.</summary>
public sealed record StationStaffAccessChangeResolved : IntegrationEvent
{
    public required Guid OperationId { get; init; }
    public required Guid UserId { get; init; }
    public required Guid StaffMemberId { get; init; }
    public required StationStaffAccessChangeAction Action { get; init; }
    public bool IsInvited { get; init; }
    public bool IsSuspended { get; init; }
}
