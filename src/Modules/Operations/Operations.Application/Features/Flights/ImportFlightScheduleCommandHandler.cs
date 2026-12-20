using System.Buffers.Binary;
using System.Security.Cryptography;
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
    IOperationsDbContext db,
    TimeProvider clock,
    IMobileSyncBroadcaster mobileSync) : ICommandHandler<ImportFlightScheduleCommand, FlightScheduleImportResult>,
    IQueryHandler<PreviewFlightScheduleQuery, FlightSchedulePreviewResult>,
    ICommandHandler<ImportReadyFlightScheduleCommand, FlightScheduleReadyImportResult>
{
    public async Task<Result<FlightScheduleImportResult>> Handle(
        ImportFlightScheduleCommand request,
        CancellationToken cancellationToken) =>
        ToImportResult(await ProcessAsync(request, save: true, readyImport: null, cancellationToken));

    public async Task<Result<FlightSchedulePreviewResult>> Handle(
        PreviewFlightScheduleQuery request,
        CancellationToken cancellationToken)
    {
        var codes = new Dictionary<int, string>();
        var result = await ProcessAsync(request.Import, save: false, readyImport: null, cancellationToken, codes);
        return result.IsFailure ? result.Error :
            new FlightSchedulePreviewResult(result.Value.Issues, result.Value.ArrivalWarningConfirmation, codes);
    }

    public Task<Result<FlightScheduleReadyImportResult>> Handle(
        ImportReadyFlightScheduleCommand request,
        CancellationToken cancellationToken) => ProcessAsync(request.Import, save: true, request, cancellationToken);

    private async Task<Result<FlightScheduleReadyImportResult>> ProcessAsync(
        ImportFlightScheduleCommand request,
        bool save,
        ImportReadyFlightScheduleCommand? readyImport,
        CancellationToken cancellationToken,
        Dictionary<int, string>? previewCodes = null)
    {
        var catalog = await FlightScheduleImportCatalogHandler.ReadCatalogAsync(user, scope, masterData, cancellationToken);
        if (catalog.IsFailure)
            return catalog.Error;

        if (request.Rows.Count == 0 && request.Issues.Count == 0)
            return Error.Validation("The workbook does not contain any flights to import.", "Operations.FlightImport.Empty");
        if (readyImport is { AttemptId: var attemptId } && attemptId == Guid.Empty)
            return Error.Validation("Review the workbook again before importing.", "Operations.FlightImport.InvalidAttempt");

        var attemptFlightIds = readyImport is null ? null : request.Rows
            .Where(row => readyImport.ReadyRows.Contains(row.RowNumber))
            .ToDictionary(row => row.RowNumber, row => AttemptFlightId(readyImport.AttemptId, row.RowNumber));

        var references = new ReferenceOptions(catalog.Value);
        var issues = request.Issues.ToList();
        var parserIssueColumns = request.Issues.ToLookup(issue => issue.Row, issue => issue.Column);
        var serviceColumns = request.AdditionalServiceColumns.ToHashSet(StringComparer.Ordinal);
        serviceColumns.Add(Columns.ScheduledServices);
        var keysByRow = new List<(int Row, FlightScheduleImportKey Key)>(request.Rows.Count);
        var candidates = new List<FlightScheduleImportCandidate>();
        var now = clock.GetUtcNow();
        foreach (var row in request.Rows)
        {
            cancellationToken.ThrowIfCancellationRequested();
            var flightId = attemptFlightIds is not null && attemptFlightIds.TryGetValue(row.RowNumber, out var id) ? id : (Guid?)null;
            var (key, flight) = BuildRow(row, references, parserIssueColumns[row.RowNumber], serviceColumns,
                issues, user.UserId ?? Guid.Empty, now, flightId, previewCodes);
            if (key is not null)
                keysByRow.Add((row.RowNumber, key));
            if (key is not null && flight is not null && (attemptFlightIds is null || flightId.HasValue))
                candidates.Add(new(row.RowNumber, key, flight));
        }

        var groups = keysByRow.ToLookup(item => item.Key, item => item.Row);
        foreach (var group in groups.Where(group => group.Count() > 1))
        {
            foreach (var row in group)
                issues.Add(new(row, Columns.ArrivalTime, "Operations.FlightImport.DuplicateWorkbook",
                    "Another row in this workbook has the same customer, station and scheduled arrival time."));
        }

        var createdCount = 0;
        var importedRows = new HashSet<int>();
        string? confirmation = null;
        if (groups.Count > 0 || attemptFlightIds is { Count: > 0 })
        {
            if (!save || readyImport is not null)
            {
                var rowsWithIssues = issues.Select(issue => issue.Row).ToHashSet();
                candidates.RemoveAll(candidate => rowsWithIssues.Contains(candidate.Row));
            }
            else if (issues.Count > 0)
                candidates.Clear();

            var saved = await store.CheckAndSaveAsync(groups.Select(group => group.Key).ToArray(), candidates,
                attemptFlightIds, save, request.ArrivalWarningConfirmation, cancellationToken);
            if (saved.IsFailure)
                return saved.Error;

            createdCount = saved.Value.SavedRows.Count;
            confirmation = saved.Value.ArrivalWarningConfirmation;
            importedRows.UnionWith(saved.Value.SavedRows);
            importedRows.UnionWith(saved.Value.PreviouslyImportedRows);
            if (saved.Value.Matches.Count > 0)
            {
                var access = await scope.ResolveAsync(cancellationToken);
                if (access.IsFailure) return access.Error;
                var ids = saved.Value.Matches.Values.SelectMany(match => match.FlightIds).Distinct().ToArray();
                var links = await FlightArrivalConflicts.VisibleLinksAsync(db, ids, access.Value, user, now,
                    mobile: false, cancellationToken);
                foreach (var (key, match) in saved.Value.Matches)
                {
                    var link = match.FlightIds.Select(id => links.GetValueOrDefault(id)).FirstOrDefault(item => item is not null);
                    var code = match.IsWarning ? FlightArrivalWarning.Code : "Operations.FlightImport.DuplicateExisting";
                    var message = match.NearbyRow is { } nearbyRow
                        ? $"Row {nearbyRow} has the same customer and station with an arrival within {FlightArrivalWarning.WindowMinutes} minutes."
                        : match.IsWarning ? FlightArrivalWarning.Message : FlightArrivalConflicts.Message;
                    foreach (var row in groups[key].Where(row => !importedRows.Contains(row)))
                        issues.Add(new(row, Columns.ArrivalTime, code, message, link?.Id, link?.Number, link?.DiscoveryOnly ?? false));
                }
            }
        }

        if (readyImport is not null)
        {
            issues.RemoveAll(issue => importedRows.Contains(issue.Row));
            var rowsWithIssues = issues.Select(issue => issue.Row).ToHashSet();
            foreach (var row in request.Rows)
            {
                if (!importedRows.Contains(row.RowNumber) && !rowsWithIssues.Contains(row.RowNumber) &&
                    (confirmation is null || !readyImport.ReadyRows.Contains(row.RowNumber)))
                    issues.Add(new(row.RowNumber, string.Empty, "Operations.FlightImport.ReviewRequired",
                        "Review this row again before importing."));
            }
        }

        if (createdCount > 0)
            mobileSync.Enqueue(new MobileSyncChange(MobileSyncTables.Flights, MobileSyncOps.Refresh, null,
                MobileSyncAudience.AllStations, now));

        var columnOrder = Columns.Headers.Concat(request.AdditionalServiceColumns)
            .Distinct(StringComparer.Ordinal)
            .Select((column, index) => (column, index))
            .ToDictionary(item => item.column, item => item.index, StringComparer.Ordinal);
        return new FlightScheduleReadyImportResult(createdCount, importedRows.Order().ToArray(),
            issues.OrderBy(issue => issue.Row)
                .ThenBy(issue => columnOrder.GetValueOrDefault(issue.Column, int.MaxValue))
                .ToArray(), confirmation);
    }

    private static Result<FlightScheduleImportResult> ToImportResult(Result<FlightScheduleReadyImportResult> outcome) =>
        outcome.IsFailure ? outcome.Error : new FlightScheduleImportResult(outcome.Value.CreatedCount, outcome.Value.Issues,
            outcome.Value.ArrivalWarningConfirmation);

    private static Guid AttemptFlightId(Guid attemptId, int row)
    {
        Span<byte> input = stackalloc byte[20];
        attemptId.TryWriteBytes(input);
        BinaryPrimitives.WriteInt32LittleEndian(input[16..], row);

        Span<byte> hash = stackalloc byte[SHA256.HashSizeInBytes];
        SHA256.HashData(input, hash);
        return new Guid(hash[..16]);
    }

    private static (FlightScheduleImportKey? Key, Flight? Flight) BuildRow(
        FlightScheduleImportRow row,
        ReferenceOptions references,
        IEnumerable<string> parserIssueColumns,
        IReadOnlySet<string> serviceColumns,
        List<FlightScheduleImportIssue> issues,
        Guid userId,
        DateTimeOffset now,
        Guid? flightId,
        Dictionary<int, string>? previewCodes)
    {
        var invalidColumns = parserIssueColumns.ToHashSet(StringComparer.Ordinal);
        var station = RequiredOption(row.StationId, references.Stations, Columns.Station);
        var customer = RequiredOption(row.CustomerId, references.Customers, Columns.Customer);
        var operationType = RequiredOption(row.OperationTypeId, references.OperationTypes, Columns.OperationType);

        AircraftTypeSnapshot? aircraftType = null;
        if (row.AircraftTypeId is { } aircraftTypeId)
        {
            if (references.AircraftTypes.TryGetValue(aircraftTypeId, out var aircraft))
                aircraftType = new AircraftTypeSnapshot(aircraft.Id, aircraft.Manufacturer, aircraft.Model);
            else
                OptionUnavailable(Columns.AircraftType);
        }

        var customerCode = row.CustomerCode ?? customer?.IataCode;
        if (previewCodes is not null && customerCode is { Length: <= 4 } && !invalidColumns.Contains(Columns.CustomerCode))
            previewCodes[row.RowNumber] = customerCode.ToUpperInvariant();

        var parsedNumber = FlightNumber.Create(customerCode, row.ArrivalFlightNumber, row.DepartureFlightNumber);
        if (parsedNumber.IsFailure)
        {
            var column = parsedNumber.Error.Code switch
            {
                "Operations.CustomerCode.InvalidFormat" => Columns.CustomerCode,
                "Operations.DepartureFlightNumber.InvalidFormat" => Columns.DepartureFlightNumber,
                _ => Columns.ArrivalFlightNumber
            };
            AddIssue(column, parsedNumber.Error.Code, parsedNumber.Error.Description);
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
        var uniqueServiceIds = new HashSet<Guid>();
        foreach (var selection in row.Services ?? [])
        {
            if (!references.Services.TryGetValue(selection.Id, out var service))
                OptionUnavailable(selection.Column);
            else if (uniqueServiceIds.Add(selection.Id))
                services.Add(new ServiceSnapshot(service.Id, service.Name));
        }

        if (services.Count > 0 || operationType is not null && !invalidColumns.Any(serviceColumns.Contains))
        {
            var serviceCheck = PerLandingPolicy.ValidatePlannedServices(services,
                allowEmpty: operationType?.Id == WellKnownMasterDataIds.AdHocOperationType);
            if (serviceCheck.IsFailure)
                AddIssue(Columns.ScheduledServices, serviceCheck.Error.Code, serviceCheck.Error.Description);
        }

        if (station is null || customer is null || parsedNumber.IsFailure || schedule is null)
            return (null, null);

        var key = new FlightScheduleImportKey(station.Id, customer.Id, arrivalUtc!.Value);
        if (invalidColumns.Count > 0 || operationType is null)
            return (key, null);

        var flight = Flight.ScheduleNew(new CustomerSnapshot(customer.Id, customer.IataCode, customer.Name),
            new StationSnapshot(station.Id, station.IataCode, station.Name), new OperationTypeSnapshot(operationType.Id, operationType.Name),
            parsedNumber.Value, schedule, aircraftType, services, assignedEmployees: [], createdByUserId: userId, now: now, id: flightId);
        if (flight.IsSuccess)
            return (key, flight.Value);

        AddIssue(Columns.ArrivalFlightNumber, flight.Error.Code, flight.Error.Description);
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
        public IReadOnlyDictionary<Guid, FlightSchedulingAircraftType> AircraftTypes { get; } = catalog.AircraftTypes.ToDictionary(type => type.Id);
    }
}
