using BuildingBlocks.Application.Messaging;

namespace Operations.Application.Features.Flights;

public static class FlightScheduleImportColumns
{
    public const string Station = "Station";
    public const string Customer = "Customer";
    public const string FlightNumber = "Flight Number";
    public const string ArrivalDate = "Arrival Date";
    public const string ArrivalTime = "Arrival Time (24 format)";
    public const string DepartureDate = "Departure Date";
    public const string DepartureTime = "Departure Time (24 format)";
    public const string ScheduledServices = "Scheduled Services";
    public const string OperationType = "Operation Type";

    public static IReadOnlyList<string> Headers { get; } = Array.AsReadOnly(new[]
    {
        Station, Customer, FlightNumber, ArrivalDate, ArrivalTime, DepartureDate, DepartureTime, ScheduledServices, OperationType
    });
}

public sealed record FlightScheduleImportOption(Guid Id, string Label);

public sealed record FlightScheduleImportCatalog(
    IReadOnlyList<FlightScheduleImportOption> Stations,
    IReadOnlyList<FlightScheduleImportOption> Customers,
    IReadOnlyList<FlightScheduleImportOption> Services,
    IReadOnlyList<FlightScheduleImportOption> OperationTypes);

public sealed record CheckFlightScheduleImportAccessQuery : IQuery<bool>;

public sealed record GetFlightScheduleImportCatalogQuery : IQuery<FlightScheduleImportCatalog>;

public sealed record FlightScheduleImportRow(
    int RowNumber,
    Guid? StationId,
    Guid? CustomerId,
    string? FlightNumber,
    DateOnly? ArrivalDate,
    TimeOnly? ArrivalTime,
    DateOnly? DepartureDate,
    TimeOnly? DepartureTime,
    IReadOnlyList<Guid>? ServiceIds,
    Guid? OperationTypeId);

public sealed record FlightScheduleImportIssue(int Row, string Column, string Code, string Message);

public sealed record FlightScheduleImportResult(int CreatedCount, IReadOnlyList<FlightScheduleImportIssue> Issues);

public sealed record ImportFlightScheduleCommand(
    IReadOnlyList<FlightScheduleImportRow> Rows,
    IReadOnlyList<FlightScheduleImportIssue> Issues) : ICommand<FlightScheduleImportResult>;
