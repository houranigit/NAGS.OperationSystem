namespace Operations.Application.Contracts;

public sealed record CreatePortalAdHocFlightRequest(Guid StationId, Guid CustomerId, string? FlightNumber,
    DateTimeOffset? ScheduledArrivalUtc, DateTimeOffset? ScheduledDepartureUtc, bool IsFlight = true,
    string? ArrivalWarningConfirmation = null);

public sealed record CreatedAdHocFlightDto(Guid Id, string? FlightNumber, bool IsFlight = true);
