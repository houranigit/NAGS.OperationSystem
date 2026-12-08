using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Application.Mobile;
using BuildingBlocks.Domain.Results;
using MasterData.Contracts.Readers;
using MasterData.Contracts.Seeding;
using Operations.Application.Abstractions;
using Operations.Application.Authorization;
using Operations.Domain.Flights;
using Operations.Domain.ValueObjects;
using Columns = Operations.Application.Features.Flights.FlightScheduleImportColumns;

namespace Operations.Application.Features.Flights;

public sealed class ImportFlightScheduleCommandHandler(
    IUserContext user,
    IOperationsScope scope,
    IFlightSchedulingCatalogReader masterData,
    IFlightScheduleImportStore store,
    TimeProvider clock,
    IMobileSyncBroadcaster mobileSync) : ICommandHandler<ImportFlightScheduleCommand, FlightScheduleImportResult>
{
    private static readonly IReadOnlyDictionary<string, int> ColumnOrder = Columns.Headers
        .Select((column, index) => (column, index)).ToDictionary(item => item.column, item => item.index);

    public async Task<Result<FlightScheduleImportResult>> Handle(
        ImportFlightScheduleCommand request,
        CancellationToken cancellationToken)
    {
        var catalog = await FlightScheduleImportCatalogHandler.ReadCatalogAsync(user, scope, masterData, cancellationToken);
        if (catalog.IsFailure)
            return catalog.Error;

        if (request.Rows.Count == 0 && request.Issues.Count == 0)
            return Error.Validation("The workbook does not contain any flights to import.", "Operations.FlightImport.Empty");

        var references = new ReferenceOptions(catalog.Value);
        var issues = request.Issues.ToList();
        var parserIssueColumns = request.Issues.ToLookup(issue => issue.Row, issue => issue.Column);
        var keysByRow = new List<(int Row, FlightScheduleImportKey Key)>(request.Rows.Count);
        var flights = new List<Flight>(request.Rows.Count);
        var now = clock.GetUtcNow();
        foreach (var row in request.Rows)
        {
            cancellationToken.ThrowIfCancellationRequested();
            var (key, flight) = BuildRow(row, references, parserIssueColumns[row.RowNumber], issues, user.UserId ?? Guid.Empty, now);
            if (key is not null)
                keysByRow.Add((row.RowNumber, key));
            if (flight is not null)
                flights.Add(flight);
        }

        var groups = keysByRow.ToLookup(item => item.Key, item => item.Row);
        foreach (var group in groups.Where(group => group.Count() > 1))
        {
            foreach (var row in group)
                issues.Add(new(row, Columns.FlightNumber, "Operations.FlightImport.DuplicateWorkbook",
                    "Another row in this workbook has the same station, customer, flight number, arrival and departure."));
        }

        if (groups.Count > 0)
        {
            var matches = await store.CheckAndSaveAsync(groups.Select(group => group.Key).ToArray(),
                issues.Count == 0 ? flights : [], cancellationToken);
            if (matches.IsFailure)
                return matches.Error;

            foreach (var key in matches.Value)
            {
                foreach (var row in groups[key])
                    issues.Add(new(row, Columns.FlightNumber, "Operations.FlightImport.DuplicateExisting",
                        "A flight already exists with this station, customer, flight number, arrival and departure."));
            }
        }

        if (issues.Count > 0)
        {
            return new FlightScheduleImportResult(0,
                issues.OrderBy(issue => issue.Row)
                    .ThenBy(issue => ColumnOrder.GetValueOrDefault(issue.Column, -1))
                    .ToArray());
        }

        mobileSync.Enqueue(new MobileSyncChange(MobileSyncTables.Flights, MobileSyncOps.Refresh, null,
            MobileSyncAudience.AllStations, now));
        return new FlightScheduleImportResult(flights.Count, []);
    }

    private static (FlightScheduleImportKey? Key, Flight? Flight) BuildRow(
        FlightScheduleImportRow row,
        ReferenceOptions references,
        IEnumerable<string> parserIssueColumns,
        List<FlightScheduleImportIssue> issues,
        Guid userId,
        DateTimeOffset now)
    {
        var invalidColumns = parserIssueColumns.ToHashSet(StringComparer.Ordinal);
        var station = RequiredOption(row.StationId, references.Stations, Columns.Station);
        var customer = RequiredOption(row.CustomerId, references.Customers, Columns.Customer);
        var operationType = RequiredOption(row.OperationTypeId, references.OperationTypes, Columns.OperationType);

        FlightNumber? number = null;
        if (string.IsNullOrWhiteSpace(row.FlightNumber))
            Required(Columns.FlightNumber);
        else if (customer is not null)
        {
            var parsedNumber = FlightNumber.Create(row.FlightNumber, customer.IataCode);
            if (parsedNumber.IsSuccess)
                number = parsedNumber.Value;
            else
                AddIssue(Columns.FlightNumber, parsedNumber.Error.Code, parsedNumber.Error.Description);
        }

        TimeZoneInfo? timeZone = null;
        if (station is not null &&
            (!TimeZoneInfo.TryFindSystemTimeZoneById(station.TimeZoneId, out timeZone) ||
             station.TimeZoneId != "UTC" && !timeZone.HasIanaId))
        {
            timeZone = null;
            AddIssue(Columns.Station, "Operations.Ref.StationTimeZoneInvalid", "This station requires a valid IANA time zone.");
        }

        var arrivalUtc = ScheduledInstant(row.ArrivalDate, row.ArrivalTime, Columns.ArrivalDate, Columns.ArrivalTime);
        var departureUtc = ScheduledInstant(row.DepartureDate, row.DepartureTime, Columns.DepartureDate, Columns.DepartureTime);
        ScheduledTime? schedule = null;
        if (arrivalUtc is not null && departureUtc is not null)
        {
            var scheduleResult = ScheduledTime.Create(arrivalUtc, departureUtc);
            if (scheduleResult.IsSuccess)
                schedule = scheduleResult.Value;
            else
                AddIssue(Columns.DepartureTime, scheduleResult.Error.Code, scheduleResult.Error.Description);
        }

        var services = new List<ServiceSnapshot>();
        foreach (var serviceId in (row.ServiceIds ?? []).Distinct())
        {
            if (references.Services.TryGetValue(serviceId, out var service))
                services.Add(new ServiceSnapshot(service.Id, service.Name));
            else
                OptionUnavailable(Columns.ScheduledServices);
        }

        if (operationType is not null || services.Count > 0)
        {
            var serviceCheck = PerLandingPolicy.ValidatePlannedServices(services,
                allowEmpty: operationType?.Id == WellKnownMasterDataIds.AdHocOperationType);
            if (serviceCheck.IsFailure)
                AddIssue(Columns.ScheduledServices, serviceCheck.Error.Code, serviceCheck.Error.Description);
        }

        if (station is null || customer is null || number is null || schedule is null)
            return (null, null);

        var key = new FlightScheduleImportKey(station.Id, customer.Id, number.Value, arrivalUtc!.Value, departureUtc!.Value);
        if (invalidColumns.Count > 0 || operationType is null)
            return (key, null);

        var flight = Flight.ScheduleNew(new CustomerSnapshot(customer.Id, customer.IataCode, customer.Name),
            new StationSnapshot(station.Id, station.IataCode, station.Name), new OperationTypeSnapshot(operationType.Id, operationType.Name),
            number, schedule, aircraftType: null, services, assignedEmployees: [], createdByUserId: userId, now: now);
        if (flight.IsSuccess)
            return (key, flight.Value);

        AddIssue(Columns.FlightNumber, flight.Error.Code, flight.Error.Description);
        return (key, null);

        DateTimeOffset? ScheduledInstant(DateOnly? date, TimeOnly? time, string dateColumn, string timeColumn)
        {
            if (date is null)
                Required(dateColumn);
            if (time is null)
                Required(timeColumn);
            if (date is null || time is null || timeZone is null)
                return null;

            try
            {
                if (ScheduleFlightsCommandHandler.TryCombineUtc(date.Value, time.Value, timeZone, out var utc, out var error))
                    return utc;
                AddIssue(timeColumn, "Operations.Flight.BatchLocalTimeInvalid", error);
            }
            catch (ArgumentException)
            {
                AddIssue(dateColumn, "Operations.Flight.BatchLocalTimeInvalid", "This date and time are outside the supported range for the station.");
            }
            return null;
        }

        T? RequiredOption<T>(Guid? id, IReadOnlyDictionary<Guid, T> options, string column) where T : class
        {
            if (id is null)
                Required(column);
            else if (options.TryGetValue(id.Value, out var option))
                return option;
            else
                OptionUnavailable(column);
            return null;
        }

        void Required(string column) => AddIssue(column, "Operations.FlightImport.Required", "This field is required.");

        void OptionUnavailable(string column) => AddIssue(column, "Operations.FlightImport.OptionUnavailable",
            "This option is inactive or outside your current access. Download a fresh template for the available options.");

        void AddIssue(string column, string code, string message)
        {
            if (invalidColumns.Add(column))
                issues.Add(new(row.RowNumber, column, code, message));
        }
    }

    private sealed class ReferenceOptions(FlightSchedulingCatalog catalog)
    {
        public IReadOnlyDictionary<Guid, FlightSchedulingStation> Stations { get; } = catalog.Stations.ToDictionary(station => station.Id);
        public IReadOnlyDictionary<Guid, FlightSchedulingCustomer> Customers { get; } = catalog.Customers.ToDictionary(customer => customer.Id);
        public IReadOnlyDictionary<Guid, FlightSchedulingOption> Services { get; } = catalog.Services.ToDictionary(service => service.Id);
        public IReadOnlyDictionary<Guid, FlightSchedulingOption> OperationTypes { get; } = catalog.OperationTypes.ToDictionary(type => type.Id);
    }
}
