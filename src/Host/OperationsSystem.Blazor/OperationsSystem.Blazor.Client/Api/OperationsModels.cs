using System.Text.Json;
using OperationsSystem.Blazor.Client.Localization;

namespace OperationsSystem.Blazor.Client.Api;

// Client-side mirrors of flight scheduling API contracts.

public sealed record OperationsDashboard(
    DateTimeOffset GeneratedAtUtc,
    DateTimeOffset? FromUtc,
    DateTimeOffset? ToUtc,
    long TotalFlights,
    long FlightsWithPerformedServices,
    IReadOnlyList<DashboardStatusItem> Statuses,
    IReadOnlyList<DashboardBreakdownItem> Stations,
    IReadOnlyList<DashboardBreakdownItem> Customers,
    IReadOnlyList<DashboardBreakdownItem> Services,
    IReadOnlyList<DashboardBreakdownItem> OperationTypes,
    IReadOnlyList<DashboardBreakdownItem> ServiceCategories,
    IReadOnlyList<DashboardTimelinePoint> Timeline,
    string TimelineGranularity,
    IReadOnlyList<DashboardTrendPoint> Hourly,
    IReadOnlyList<DashboardTrendPoint> Monthly,
    IReadOnlyList<DashboardTrendPoint> Yearly,
    IReadOnlyList<DashboardFilterOption> StationOptions,
    IReadOnlyList<DashboardFilterOption> CustomerOptions,
    IReadOnlyList<DashboardFilterOption> ServiceOptions);

public sealed record DashboardStatusItem(string Status, long FlightCount, double Percentage);

public sealed record DashboardBreakdownItem(
    Guid? Id,
    string Label,
    string? Code,
    long FlightCount,
    double Percentage,
    bool IsOther,
    int GroupedItemCount);

public sealed record DashboardTrendPoint(string Key, string Label, int SortOrder, long FlightCount);

public sealed record DashboardTimelinePoint(DateTimeOffset BucketUtc, long FlightCount)
{
    public DateTime BucketDateUtc => BucketUtc.UtcDateTime;
}

public sealed record DashboardFilterOption(Guid Id, string Label, string? Code);

public sealed record DashboardFlightRow(
    Guid Id,
    string FlightNumber,
    string? CustomerIataCode,
    string CustomerName,
    Guid StationId,
    string StationIata,
    string StationName,
    string OperationTypeName,
    DateTimeOffset ScheduledArrivalUtc,
    DateTimeOffset ScheduledDepartureUtc,
    string Status,
    IReadOnlyList<string> PerformedServiceNames,
    string? WorkOrderNumber = null,
    string? WorkOrderStatus = null);

public sealed record FlightCreatorOption(Guid Id, string DisplayName);

internal enum DuplicateStaFilter { All, Exact, Nearby }

internal sealed record DuplicateFlightGroup(IReadOnlyList<FlightListItem> Flights);

internal sealed record DuplicateFlightStation(Guid Id, string IataCode, string Name)
{
    public string Label => $"{IataCode} · {Name}";
}

public sealed record FlightListItem(
    Guid Id,
    string? FlightNumber,
    string? CustomerIataCode,
    string CustomerName,
    string StationIataCode,
    string? OperationTypeName,
    DateTimeOffset? ScheduledArrivalUtc,
    DateTimeOffset? ScheduledDepartureUtc,
    bool IsPerLanding,
    string StationTimeZoneId,
    Guid? StationId = null,
    string? Status = null,
    string ApprovalStatus = FlightApprovalStatuses.NotApproved,
    string? ApprovedByDisplayName = null,
    DateTimeOffset? ApprovedAtUtc = null,
    int ApprovedReturnToRampSequence = 0,
    string? WorkOrderNumber = null,
    bool IsAdHocFlight = false,
    DateTimeOffset? ActualArrivalUtc = null,
    DateTimeOffset? ReturnedToRampUtc = null,
    bool IsOnCall = false,
    bool HasOperationalRecords = false,
    bool HasCancellationSubmission = false,
    DateTimeOffset? ActualDepartureUtc = null,
    DateTimeOffset? CanceledAtUtc = null,
    bool HasWorkOrderRecords = false,
    string? CancellationType = null,
    int ServiceRecordCount = 0,
    int TaskRecordCount = 0,
    bool HasOpenServiceRecords = false,
    bool HasOpenTaskRecords = false,
    bool CanDelete = false,
    IReadOnlyList<string>? AssignedEmployeeNames = null,
    bool IsDiscoveryOnly = false,
    bool IsFlight = true,
    int ToolCount = 0,
    int MaterialCount = 0,
    int GeneralSupportCount = 0,
    DateOnly? ScheduledLocalDate = null,
    string? CreatedByDisplayName = null,
    DateTimeOffset? CreatedAtUtc = null,
    string? RowVersion = null,
    string? CustomerCode = null,
    string? ArrivalFlightNumber = null,
    string? DepartureFlightNumber = null)
{
    internal const string AutoClosedStatus = "AutoClosed";

    internal bool IsApprovalLocked => FlightApprovalStatuses.IsLocked(ApprovalStatus);
    internal bool IsAutoClosed => Status == AutoClosedStatus;
    internal string DisplayName => FlightNumber ?? (IsFlight ? UiStrings.Flights.Flight : UiStrings.Flights.NonFlight);
}

public sealed record CalendarFlight(
    Guid Id,
    string FlightNumber,
    string CustomerName,
    string StationIata,
    string StationName,
    string StationTimeZoneId,
    string Status,
    bool IsAdHocFlight,
    bool IsPerLanding,
    bool IsOnCall,
    DateTimeOffset ScheduledArrivalUtc,
    DateTimeOffset ScheduledDepartureUtc,
    string ApprovalStatus = FlightApprovalStatuses.NotApproved,
    DateTimeOffset? ActualArrivalUtc = null,
    DateTimeOffset? ActualDepartureUtc = null);

internal static class FlightApprovalStatuses
{
    public const string NotApproved = "NotApproved";
    public const string Approved = "Approved";
    public const string Unlocked = "Unlocked";
    public const string PendingRtr = "PendingRtr";

    public static bool IsLocked(string? status) => status is Approved or PendingRtr;
}

public sealed record PlannedServiceModel(Guid ServiceId, string Name, bool IsAircraftPerLanding);
public sealed record AssignedEmployeeModel(Guid StaffMemberId, string FullName, string EmployeeId);

public sealed record PortalFlightCancellationRequest(DateTimeOffset CanceledAtUtc, string? Remarks,
    bool AcknowledgeConflictingSubmission = false, PortalCancellationType CancellationType = PortalCancellationType.Unplanned);

public sealed record FlightDetail(
    Guid Id,
    string? FlightNumber,
    Guid CustomerId,
    string? CustomerIataCode,
    string CustomerName,
    Guid StationId,
    string StationIata,
    string StationName,
    Guid? OperationTypeId,
    string? OperationTypeName,
    Guid? AircraftTypeId,
    string? AircraftTypeModel,
    DateTimeOffset? ScheduledArrivalUtc,
    DateTimeOffset? ScheduledDepartureUtc,
    bool IsPerLanding,
    IReadOnlyList<PlannedServiceModel> PlannedServices,
    IReadOnlyList<AssignedEmployeeModel> AssignedEmployees,
    DateTimeOffset CreatedAtUtc,
    DateTimeOffset? UpdatedAtUtc,
    string RowVersion,
    string StationTimeZoneId,
    bool IsAdHocFlight = false,
    bool CanEditSchedule = false,
    string ApprovalStatus = FlightApprovalStatuses.NotApproved,
    bool IsFlight = true,
    DateOnly? ScheduledLocalDate = null,
    string? CustomerCode = null,
    string? ArrivalFlightNumber = null,
    string? DepartureFlightNumber = null);

internal sealed record AdHocFlightCreationContext(string StationIata, string StationName, string StationTimeZoneId, bool CanCreate);

internal sealed record AdHocFlightDetails(Guid CustomerId, string? CustomerCode, string? ArrivalFlightNumber, string? DepartureFlightNumber,
    DateTimeOffset? ScheduledArrivalUtc, DateTimeOffset? ScheduledDepartureUtc, bool IsFlight = true,
    string? ArrivalWarningConfirmation = null, Guid? AircraftTypeId = null, bool AircraftTypeChanged = false);

internal sealed record CreatedAdHocFlight(Guid Id, string? FlightNumber, bool IsFlight = true);

public sealed record ScheduleFlightRequestModel(
    Guid CustomerId,
    Guid StationId,
    Guid? OperationTypeId,
    string? CustomerCode,
    string? ArrivalFlightNumber,
    string? DepartureFlightNumber,
    DateTimeOffset? ScheduledArrivalUtc,
    DateTimeOffset? ScheduledDepartureUtc,
    Guid? AircraftTypeId,
    IReadOnlyList<Guid> PlannedServiceIds,
    IReadOnlyList<Guid> AssignedStaffMemberIds,
    bool IsFlight = true,
    string? ArrivalWarningConfirmation = null);

public sealed record ScheduleFlightsRequestModel(
    Guid CustomerId,
    Guid StationId,
    Guid? OperationTypeId,
    string? CustomerCode,
    string? ArrivalFlightNumber,
    string? DepartureFlightNumber,
    TimeOnly? ScheduledArrivalTimeUtc,
    TimeOnly? ScheduledDepartureTimeUtc,
    IReadOnlyList<DateOnly> SelectedDates,
    Guid? AircraftTypeId,
    IReadOnlyList<Guid> PlannedServiceIds,
    IReadOnlyList<Guid> AssignedStaffMemberIds,
    string? TimeZoneId = null,
    bool IsFlight = true,
    string? ArrivalWarningConfirmation = null);

internal sealed record FlightScheduleImportResult(int CreatedCount, IReadOnlyList<FlightScheduleImportIssue> Issues,
    string? ArrivalWarningConfirmation = null);

internal sealed record FlightScheduleImportIssue(int? Row, string? Column, string Code, string Message,
    Guid? ExistingFlightId = null, string? ExistingFlightNumber = null, bool ExistingFlightIsDiscoveryOnly = false)
{
    internal bool IsArrivalWarning => Code == DuplicateFlight.NearbyArrivalCode;
    internal DuplicateFlight? ExistingFlight =>
        (IsArrivalWarning || Code == "Operations.FlightImport.DuplicateExisting") && ExistingFlightId is { } id && id != Guid.Empty
            ? new(id, ExistingFlightNumber, ExistingFlightIsDiscoveryOnly)
            : null;
}

public sealed record DuplicateFlight(Guid ExistingFlightId, string? ExistingFlightNumber, bool ExistingFlightIsDiscoveryOnly = false)
{
    internal const string NearbyArrivalCode = "Operations.Flight.NearbyArrival";

    internal static DuplicateFlight? From(ApiException error, out string? warningConfirmation)
    {
        warningConfirmation = null;
        if (error is not { StatusCode: 409, ProblemCode: "Operations.Flight.DuplicateArrival" or NearbyArrivalCode })
            return null;

        try
        {
            using var document = JsonDocument.Parse(error.ResponseBody);
            var problem = document.RootElement;
            if (error.ProblemCode == NearbyArrivalCode &&
                problem.TryGetProperty("arrivalWarningConfirmation", out var confirmation) &&
                confirmation.ValueKind == JsonValueKind.String && !string.IsNullOrWhiteSpace(confirmation.GetString()))
                warningConfirmation = confirmation.GetString();

            var flight = problem.Deserialize<DuplicateFlight>(JsonSerializerOptions.Web);
            return flight is not null && flight.ExistingFlightId != Guid.Empty ? flight : null;
        }
        catch (JsonException)
        {
            return null;
        }
    }
}

internal sealed record FlightSchedulePreviewResult(IReadOnlyList<FlightSchedulePreviewRow> Rows, string? ReadyToken,
    string? ArrivalWarningConfirmation = null);

internal sealed record FlightScheduleReadyImportResult(
    int CreatedCount, IReadOnlyList<int> ImportedRows, IReadOnlyList<FlightScheduleImportIssue> Issues, string? FailedToken,
    string? ArrivalWarningConfirmation = null);

internal sealed record FlightSchedulePreviewRow(
    int Row, string Station, string Customer, string CustomerCode, string ArrivalFlightNumber, string DepartureFlightNumber,
    string OperationType, string AircraftType,
    string ArrivalDate, string ArrivalTime, string DepartureDate, string DepartureTime, IReadOnlyList<string> Services,
    IReadOnlyList<FlightScheduleImportIssue> Issues)
{
    internal bool NeedsCorrection => Issues.Any(issue => !issue.IsArrivalWarning);
}

public sealed record UpdateScheduledFlightRequestModel(
    Guid CustomerId,
    Guid StationId,
    Guid? OperationTypeId,
    DateTimeOffset? ScheduledArrivalUtc,
    DateTimeOffset? ScheduledDepartureUtc,
    Guid? AircraftTypeId,
    IReadOnlyList<Guid> PlannedServiceIds,
    IReadOnlyList<Guid>? AssignedStaffMemberIds = null,
    bool IsFlight = true,
    string? CustomerCode = null,
    string? ArrivalFlightNumber = null,
    string? DepartureFlightNumber = null,
    string? ArrivalWarningConfirmation = null,
    bool FlightNumbersChanged = false);

public sealed record ChangeFlightNumberRequestModel(string? CustomerCode, string? ArrivalFlightNumber, string? DepartureFlightNumber);

public sealed record AssignFlightEmployeesRequestModel(IReadOnlyList<Guid> StaffMemberIds);
