using BuildingBlocks.Application.Messaging;

namespace Operations.Application.Features.Flights;

public static class FlightScheduleImportColumns
{
    public const string Station = "Station";
    public const string Customer = "Customer";
    public const string CustomerCode = "Customer Code";
    public const string ArrivalFlightNumber = "Arrival Flight Number";
    public const string DepartureFlightNumber = "Departure Flight Number";
    public const string OperationType = "Operation Type";
    public const string AircraftType = "Aircraft Type";
    public const string ArrivalDate = "Arrival Date";
    public const string ArrivalTime = "Arrival Time (24 format)";
    public const string DepartureDate = "Departure Date";
    public const string DepartureTime = "Departure Time (24 format)";
    public const string ScheduledServices = "Scheduled Services";

    public static IReadOnlyList<string> Headers { get; } = Array.AsReadOnly(new[]
    {
        Station, Customer, CustomerCode, ArrivalFlightNumber, DepartureFlightNumber, OperationType, AircraftType,
        ArrivalDate, ArrivalTime, DepartureDate, DepartureTime, ScheduledServices
    });
}

public sealed record FlightScheduleImportOption(Guid Id, string Label);

public sealed record FlightScheduleImportCatalog(
    IReadOnlyList<FlightScheduleImportOption> Stations,
    IReadOnlyList<FlightScheduleImportOption> Customers,
    IReadOnlyList<FlightScheduleImportOption> Services,
    IReadOnlyList<FlightScheduleImportOption> OperationTypes,
    IReadOnlyList<FlightScheduleImportOption> AircraftTypes);

public sealed record CheckFlightScheduleImportAccessQuery : IQuery<bool>;

public sealed record GetFlightScheduleImportCatalogQuery : IQuery<FlightScheduleImportCatalog>;

public sealed record FlightScheduleImportService(Guid Id, string Column);

public sealed record FlightScheduleImportRow(
    int RowNumber,
    Guid? StationId,
    Guid? CustomerId,
    string? CustomerCode,
    string? ArrivalFlightNumber,
    string? DepartureFlightNumber,
    DateOnly? ArrivalDate,
    TimeOnly? ArrivalTime,
    DateOnly? DepartureDate,
    TimeOnly? DepartureTime,
    IReadOnlyList<FlightScheduleImportService>? Services,
    Guid? OperationTypeId,
    Guid? AircraftTypeId);

public sealed record FlightScheduleImportIssue(int Row, string Column, string Code, string Message,
    Guid? ExistingFlightId = null, string? ExistingFlightNumber = null, bool ExistingFlightIsDiscoveryOnly = false);

public sealed record FlightScheduleImportResult(int CreatedCount, IReadOnlyList<FlightScheduleImportIssue> Issues,
    string? ArrivalWarningConfirmation);

public sealed record ImportFlightScheduleCommand(
    IReadOnlyList<FlightScheduleImportRow> Rows,
    IReadOnlyList<FlightScheduleImportIssue> Issues,
    IReadOnlyList<string> AdditionalServiceColumns,
    string? ArrivalWarningConfirmation = null) : ICommand<FlightScheduleImportResult>;

public sealed record PreviewFlightScheduleQuery(ImportFlightScheduleCommand Import) : IQuery<FlightSchedulePreviewResult>;

public sealed record FlightSchedulePreviewResult(
    IReadOnlyList<FlightScheduleImportIssue> Issues,
    string? ArrivalWarningConfirmation,
    IReadOnlyDictionary<int, string> CustomerCodes);

public sealed record FlightScheduleReadyImportResult(
    int CreatedCount,
    IReadOnlyList<int> ImportedRows,
    IReadOnlyList<FlightScheduleImportIssue> Issues,
    string? ArrivalWarningConfirmation);

public sealed record ImportReadyFlightScheduleCommand(
    ImportFlightScheduleCommand Import,
    IReadOnlySet<int> ReadyRows,
    Guid AttemptId) : ICommand<FlightScheduleReadyImportResult>;
