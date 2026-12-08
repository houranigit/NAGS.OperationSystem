using BuildingBlocks.Contracts.Messaging;

namespace MasterData.Contracts;

public sealed record StationStaffAccessReservationResolved : IntegrationEvent
{
    public required Guid OperationId { get; init; }
    public required Guid UserId { get; init; }
    public required Guid StaffMemberId { get; init; }
    public string? ErrorCode { get; init; }
}

public sealed record StationStaffAccessChangeApplied : IntegrationEvent
{
    public required Guid OperationId { get; init; }
    public required Guid UserId { get; init; }
    public required Guid StaffMemberId { get; init; }
    public bool StaffUnavailable { get; init; }
}
