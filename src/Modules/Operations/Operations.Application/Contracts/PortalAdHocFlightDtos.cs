namespace Operations.Application.Contracts;

public sealed record CreatePortalAdHocFlightRequest(Guid StationId, Guid CustomerId,
    string? CustomerCode, string? ArrivalFlightNumber, string? DepartureFlightNumber,
    DateTimeOffset? ScheduledArrivalUtc, DateTimeOffset? ScheduledDepartureUtc, bool IsFlight = true,
    string? ArrivalWarningConfirmation = null, Guid? AircraftTypeId = null) : FlightNumberWriteRequest;

public sealed record CreatedAdHocFlightDto(Guid Id, string? FlightNumber, bool IsFlight = true,
    string? CustomerCode = null, string? ArrivalFlightNumber = null, string? DepartureFlightNumber = null);
