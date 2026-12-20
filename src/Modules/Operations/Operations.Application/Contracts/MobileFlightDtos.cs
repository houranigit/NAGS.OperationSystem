using System.Text.Json.Serialization;
using Operations.Domain.Flights;

namespace Operations.Application.Contracts;

public sealed record MobileFlightListItemDto(
    Guid Id,
    string? FlightNumber,
    string? CustomerIataCode,
    string CustomerName,
    string StationIataCode,
    string? OperationTypeName,
    DateTimeOffset? ScheduledArrivalUtc,
    DateTimeOffset? ScheduledDepartureUtc,
    bool IsPerLanding,
    string? AircraftTypeModel,
    Guid CustomerId,
    string? CustomerLogoVersion,
    Guid StationId,
    bool IsMyFlight,
    bool IsMyAdHocFlight,
    string StationTimeZoneId,
    bool HasArrivalSubmission = false,
    bool HasDepartureSubmission = false,
    bool HasCancellationSubmission = false,
    bool HasOpenReturnToRamp = false,
    int? LatestReturnToRampSequence = null,
    int ActiveWorkCount = 0,
    int CompletedWorkCount = 0,
    DateTimeOffset? LatestCancellationAtUtc = null,
    Guid? CreatedByUserId = null,
    DateTimeOffset? CreatedAtUtc = null,
    string? CreatedByDisplayName = null,
    bool IsAdHocFlight = false,
    DateTimeOffset? LastInteractionAtUtc = null,
    DateTimeOffset? LatestDepartureAtUtc = null,
    DateTimeOffset? LatestReturnToRampDepartureAtUtc = null,
    int VisibilityPolicyVersion = 1,
    [property: JsonConverter(typeof(JsonStringEnumConverter<FlightApprovalStatus>))]
    FlightApprovalStatus ApprovalStatus = FlightApprovalStatus.NotApproved,
    string? ApprovedByDisplayName = null,
    DateTimeOffset? ApprovedAtUtc = null,
    int ApprovedReturnToRampSequence = 0,
    bool IsFlight = true,
    DateOnly? ScheduledLocalDate = null,
    string? ArrivalAircraftTypeModel = null,
    string? CustomerCode = null,
    string? ArrivalFlightNumber = null,
    string? DepartureFlightNumber = null);

public sealed record MobileFlightDetailsBatchRequest(IReadOnlyList<Guid>? FlightIds);

public sealed record MobileFlightDetailsBatchDto(IReadOnlyList<FlightDetailDto> Items, IReadOnlyList<Guid> MissingFlightIds);

/// <summary>A station-scoped page: WindowStartUtc is the terminal-record cutoff and WindowEndUtc the pending-arrival lookahead.</summary>
public sealed record MobileFlightPageDto(
    IReadOnlyList<MobileFlightListItemDto> Items,
    int Page,
    int PageSize,
    long TotalCount,
    Guid StationId,
    DateTimeOffset AsOfUtc,
    DateTimeOffset WindowStartUtc,
    DateTimeOffset WindowEndUtc)
{
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)]
    public bool SearchBrowse { get; init; }

    public int TotalPages => PageSize <= 0 || TotalCount <= 0
        ? 0
        : (int)Math.Min(int.MaxValue, ((TotalCount - 1) / PageSize) + 1);

    public bool HasPreviousPage => Page > 1;
    public bool HasNextPage => Page < TotalPages;
}
