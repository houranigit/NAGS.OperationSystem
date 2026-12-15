namespace Operations.Api.Endpoints;

public sealed record FlightNotificationTargetsRequest(IReadOnlyList<Guid>? FlightIds);

public sealed record BulkDeleteFlightsRequest(IReadOnlyList<BulkDeleteFlightItem?>? Flights);

public sealed record BulkDeleteFlightItem(Guid FlightId, string? RowVersion);

public sealed record ScheduleFlightRequest(
    Guid CustomerId,
    Guid StationId,
    Guid? OperationTypeId,
    string? FlightNumber,
    DateTimeOffset? ScheduledArrivalUtc,
    DateTimeOffset? ScheduledDepartureUtc,
    Guid? AircraftTypeId,
    IReadOnlyList<Guid>? PlannedServiceIds,
    IReadOnlyList<Guid>? AssignedStaffMemberIds,
    bool IsFlight = true,
    string? ArrivalWarningConfirmation = null);

public sealed record ScheduleFlightsRequest(
    Guid CustomerId,
    Guid StationId,
    Guid? OperationTypeId,
    string? FlightNumber,
    TimeOnly? ScheduledArrivalTimeUtc,
    TimeOnly? ScheduledDepartureTimeUtc,
    IReadOnlyList<DateOnly>? SelectedDates,
    Guid? AircraftTypeId,
    IReadOnlyList<Guid>? PlannedServiceIds,
    IReadOnlyList<Guid>? AssignedStaffMemberIds,
    string? TimeZoneId = null,
    bool IsFlight = true,
    string? ArrivalWarningConfirmation = null);

public sealed record UpdateScheduledFlightRequest(
    Guid CustomerId,
    Guid StationId,
    Guid? OperationTypeId,
    DateTimeOffset? ScheduledArrivalUtc,
    DateTimeOffset? ScheduledDepartureUtc,
    Guid? AircraftTypeId,
    IReadOnlyList<Guid>? PlannedServiceIds,
    IReadOnlyList<Guid>? AssignedStaffMemberIds = null,
    bool? IsFlight = null,
    string? FlightNumber = null,
    string? ArrivalWarningConfirmation = null);

public sealed record ChangeFlightNumberRequest(string FlightNumber);

public sealed record AssignEmployeesRequest(IReadOnlyList<Guid>? StaffMemberIds);
