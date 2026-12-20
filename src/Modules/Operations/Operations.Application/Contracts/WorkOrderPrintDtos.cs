namespace Operations.Application.Contracts;

public sealed record WorkOrderPrintFile(byte[] Content, string FileName);

public sealed record WorkOrderPrintDto(
    string StationIata, string StationName, string CustomerName, TimeZoneInfo StationTimeZone,
    WorkOrderPrintDetailsDto WorkOrder)
{
    public string? ApprovalNumber { get; init; }
    public string? FlightNumber { get; init; }
    public string? OperationTypeName { get; init; }
    public string? AircraftManufacturer { get; init; }
    public string? AircraftModel { get; init; }
    public string? AircraftTailNumber { get; init; }
    public DateTimeOffset? ScheduledArrivalUtc { get; init; }
    public DateTimeOffset? ScheduledDepartureUtc { get; init; }
    public IReadOnlyList<WorkOrderPrintDetailsDto> ReturnToRamps { get; init; } = [];
}

public sealed record WorkOrderPrintDetailsDto
{
    public int? ReturnToRampSequence { get; init; }
    public DateTimeOffset? ActualArrivalUtc { get; init; }
    public DateTimeOffset? ActualDepartureUtc { get; init; }
    public string? ArrivalRemarks { get; init; }
    public string? DepartureRemarks { get; init; }
    public IReadOnlyList<WorkOrderServiceLineDto> ServiceLines { get; init; } = [];
    public IReadOnlyList<WorkOrderTaskDto> Tasks { get; init; } = [];
    public IReadOnlyList<WorkOrderPrintResourceDto> Resources { get; init; } = [];
    public byte[]? CustomerSignatureContent { get; init; }
}

public sealed record WorkOrderServiceLineDto(
    string ServiceName, TimeSpan? Duration, IReadOnlyList<WorkOrderPrintPerformerDto> PerformedBy, string? Remarks);

public sealed record WorkOrderTaskDto(
    string TaskType, string? AtaChapterCode, string? AtaChapterTitle, TimeSpan? Duration,
    IReadOnlyList<WorkOrderPrintPerformerDto> PerformedBy, string? Remarks, IReadOnlyList<WorkOrderPrintResourceDto> Resources);

public sealed record WorkOrderPrintPerformerDto(string EmployeeName, string? ManpowerTypeName, TimeSpan? Duration);

public sealed record WorkOrderPrintResourceDto(
    string Type, string Name, decimal? Quantity, TimeSpan? Duration, string? Remarks);
