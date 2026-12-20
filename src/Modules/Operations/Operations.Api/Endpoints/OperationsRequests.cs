using Operations.Application.Contracts;

namespace Operations.Api.Endpoints;

public sealed record FlightNotificationTargetsRequest(IReadOnlyList<Guid>? FlightIds);

public sealed record BulkDeleteFlightsRequest(IReadOnlyList<BulkDeleteFlightItem?>? Flights);

public sealed record BulkDeleteFlightItem(Guid FlightId, string? RowVersion);

public sealed record ScheduleFlightRequest(
    Guid CustomerId,
    Guid StationId,
    Guid? OperationTypeId,
    string? CustomerCode,
    string? ArrivalFlightNumber,
    string? DepartureFlightNumber,
    DateTimeOffset? ScheduledArrivalUtc,
    DateTimeOffset? ScheduledDepartureUtc,
    Guid? AircraftTypeId,
    IReadOnlyList<Guid>? PlannedServiceIds,
    IReadOnlyList<Guid>? AssignedStaffMemberIds,
    bool IsFlight = true,
    string? ArrivalWarningConfirmation = null) : FlightNumberWriteRequest;

public sealed record ScheduleFlightsRequest(
    Guid CustomerId,
    Guid StationId,
    Guid? OperationTypeId,
    string? CustomerCode,
    string? ArrivalFlightNumber,
    string? DepartureFlightNumber,
    TimeOnly? ScheduledArrivalTimeUtc,
    TimeOnly? ScheduledDepartureTimeUtc,
    IReadOnlyList<DateOnly>? SelectedDates,
    Guid? AircraftTypeId,
    IReadOnlyList<Guid>? PlannedServiceIds,
    IReadOnlyList<Guid>? AssignedStaffMemberIds,
    string? TimeZoneId = null,
    bool IsFlight = true,
    string? ArrivalWarningConfirmation = null) : FlightNumberWriteRequest;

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
    string? CustomerCode = null,
    string? ArrivalFlightNumber = null,
    string? DepartureFlightNumber = null,
    string? ArrivalWarningConfirmation = null,
    bool FlightNumbersChanged = false) : FlightNumberWriteRequest;

public sealed record ChangeFlightNumberRequest(string? CustomerCode, string? ArrivalFlightNumber, string? DepartureFlightNumber) : FlightNumberWriteRequest;

public sealed record AssignEmployeesRequest(IReadOnlyList<Guid>? StaffMemberIds);
