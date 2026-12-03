namespace Operations.Application.Contracts;

public sealed record CreatePortalAdHocFlightRequest(Guid StationId, Guid CustomerId, string FlightNumber,
    DateTimeOffset ScheduledArrivalUtc, DateTimeOffset ScheduledDepartureUtc);

public sealed record CreatedAdHocFlightDto(Guid Id, string FlightNumber);
