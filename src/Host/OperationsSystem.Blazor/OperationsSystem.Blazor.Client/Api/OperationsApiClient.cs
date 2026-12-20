using System.Globalization;
using System.Text.Json;

namespace OperationsSystem.Blazor.Client.Api;

public sealed class OperationsApiClient(BrowserApiClient api)
{
    private const string FlightScheduleImportPath = "/operations/flights/import";
    private const string ExcelContentType = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";

    public Task<OperationsDashboard> GetOperationsDashboardAsync(
        DateTimeOffset? fromUtc,
        DateTimeOffset? toUtc,
        IReadOnlyList<Guid>? stationIds = null,
        IReadOnlyList<Guid>? customerIds = null,
        IReadOnlyList<Guid>? serviceIds = null,
        int topCount = 4,
        bool includeOptions = true,
        CancellationToken ct = default,
        string? timeZoneId = null)
    {
        var query = new QueryBuilder()
            .Add("fromUtc", fromUtc)
            .Add("toUtc", toUtc)
            .Add("stationIds", JoinIds(stationIds))
            .Add("customerIds", JoinIds(customerIds))
            .Add("serviceIds", JoinIds(serviceIds))
            .Add("topCount", topCount)
            .Add("includeOptions", includeOptions ? "true" : "false")
            .Add("timeZoneId", timeZoneId)
            .Build();
        return api.GetAsync<OperationsDashboard>($"/operations/analytics-dashboard{query}", ct);
    }

    public Task<PagedResult<DashboardFlightRow>> GetOperationsDashboardFlightsAsync(
        int page,
        int pageSize,
        DateTimeOffset? fromUtc,
        DateTimeOffset? toUtc,
        IReadOnlyList<Guid>? stationIds = null,
        IReadOnlyList<Guid>? customerIds = null,
        IReadOnlyList<Guid>? serviceIds = null,
        string? sort = null,
        CancellationToken ct = default)
    {
        var query = new QueryBuilder()
            .Add("page", page)
            .Add("pageSize", pageSize)
            .Add("fromUtc", fromUtc)
            .Add("toUtc", toUtc)
            .Add("stationIds", JoinIds(stationIds))
            .Add("customerIds", JoinIds(customerIds))
            .Add("serviceIds", JoinIds(serviceIds))
            .Add("sort", sort)
            .Build();
        return api.GetAsync<PagedResult<DashboardFlightRow>>($"/operations/analytics-dashboard/flights{query}", ct);
    }

    public Task ExportOperationsDashboardFlightsAsync(
        string format,
        DateTimeOffset? fromUtc,
        DateTimeOffset? toUtc,
        IReadOnlyList<Guid>? stationIds = null,
        IReadOnlyList<Guid>? customerIds = null,
        IReadOnlyList<Guid>? serviceIds = null,
        string? sort = null,
        CancellationToken ct = default,
        string? timeZoneId = null)
    {
        var query = new QueryBuilder()
            .Add("format", format)
            .Add("fromUtc", fromUtc)
            .Add("toUtc", toUtc)
            .Add("stationIds", JoinIds(stationIds))
            .Add("customerIds", JoinIds(customerIds))
            .Add("serviceIds", JoinIds(serviceIds))
            .Add("sort", sort)
            .Add("timeZoneId", timeZoneId)
            .Build();
        return api.DownloadFileAsync(
            $"/operations/analytics-dashboard/flights/export{query}",
            fallbackFileName: $"flights-report.{format}",
            cancellationToken: ct);
    }

    private static string? JoinIds(IReadOnlyList<Guid>? ids) => ids is { Count: > 0 } ? string.Join(',', ids) : null;

    public Task<IReadOnlyList<FlightCreatorOption>> GetFlightCreatorOptionsAsync(CancellationToken ct = default) =>
        api.GetAsync<IReadOnlyList<FlightCreatorOption>>("/operations/flights/creator-options", ct);

    internal Task<IReadOnlyList<DuplicateFlightStation>> GetDuplicateFlightStationsAsync(CancellationToken ct = default) =>
        api.GetAsync<IReadOnlyList<DuplicateFlightStation>>("/operations/flights/duplicates/stations", ct);

    internal Task<PagedResult<DuplicateFlightGroup>> GetDuplicateFlightsAsync(int page, int pageSize, string? search,
        Guid? stationId, DuplicateStaFilter filter, CancellationToken ct = default)
    {
        var query = new QueryBuilder().Add("page", page).Add("pageSize", pageSize)
            .Add("search", search?.Trim()).Add("stationId", stationId)
            .Add("exactSta", filter == DuplicateStaFilter.Exact ? "true" : null)
            .Add("nearbySta", filter == DuplicateStaFilter.Nearby ? "true" : null).Build();
        // The page size counts findings, each of which contains multiple full flight rows.
        return api.GetStreamedAsync<PagedResult<DuplicateFlightGroup>>($"/operations/flights/duplicates{query}",
            maximumResponseBytes: 16 * 1024 * 1024, ct);
    }

    public Task<PagedResult<FlightListItem>> GetFlightsAsync(
        int page, int pageSize, string? search = null, Guid? stationId = null, Guid? customerId = null,
        Guid? operationTypeId = null, DateTimeOffset? fromUtc = null, DateTimeOffset? toUtc = null,
        string? sort = null, CancellationToken ct = default, IReadOnlyList<string>? statuses = null, string? flightType = null,
        bool workOrdersOnly = false, string? workOrderStatus = null, Guid? createdByUserId = null)
    {
        var query = WithFlightFilters(new QueryBuilder().Add("page", page).Add("pageSize", pageSize),
            search, stationId, customerId, operationTypeId, fromUtc, toUtc, sort, statuses, flightType,
            workOrdersOnly, workOrderStatus, createdByUserId).Build();
        return api.GetAsync<PagedResult<FlightListItem>>($"/operations/flights{query}", ct);
    }

    public Task DownloadFlightsExportAsync(string format, string? search, Guid? stationId, Guid? customerId,
        Guid? operationTypeId, DateTimeOffset? fromUtc, DateTimeOffset? toUtc, string? sort,
        IReadOnlyList<string>? statuses, string? flightType, string? report = null, CancellationToken ct = default,
        bool workOrdersOnly = false, string? workOrderStatus = null, Guid? createdByUserId = null)
    {
        var query = WithFlightFilters(new QueryBuilder().Add("format", format),
            search, stationId, customerId, operationTypeId, fromUtc, toUtc, sort, statuses, flightType,
            workOrdersOnly, workOrderStatus, createdByUserId)
            .Add("report", report).Build();
        return api.DownloadFileAsync($"/operations/flights/export{query}", cancellationToken: ct);
    }

    private static QueryBuilder WithFlightFilters(QueryBuilder query, string? search, Guid? stationId, Guid? customerId,
        Guid? operationTypeId, DateTimeOffset? fromUtc, DateTimeOffset? toUtc, string? sort,
        IReadOnlyList<string>? statuses, string? flightType, bool workOrdersOnly, string? workOrderStatus, Guid? createdByUserId) => query
            .Add("search", search)
            .Add("stationId", stationId).Add("customerId", customerId).Add("operationTypeId", operationTypeId)
            .Add("createdByUserId", createdByUserId)
            .Add("status", statuses is { Count: > 0 } ? string.Join(',', statuses) : null)
            .Add("flightType", flightType)
            .Add("workOrdersOnly", workOrdersOnly ? "true" : null)
            .Add("workOrderStatus", workOrderStatus)
            .Add("fromUtc", fromUtc).Add("toUtc", toUtc).Add("sort", sort);

    public Task<IReadOnlyList<CalendarFlight>> GetCalendarAsync(DateTimeOffset fromUtc, DateTimeOffset toUtc,
        Guid? stationId = null, Guid? customerId = null, CancellationToken ct = default)
    {
        var query = new QueryBuilder()
            .Add("fromUtc", fromUtc).Add("toUtc", toUtc)
            .Add("stationId", stationId).Add("customerId", customerId).Build();
        return api.GetStreamedAsync<IReadOnlyList<CalendarFlight>>($"/operations/flights/calendar{query}",
            maximumResponseBytes: 16 * 1024 * 1024, ct);
    }

    public Task<FlightDetail> GetFlightAsync(Guid id, CancellationToken ct = default) =>
        api.GetAsync<FlightDetail>($"/operations/flights/{id}", ct);

    internal Task<AdHocFlightCreationContext> GetAdHocFlightCreationContextAsync(CancellationToken ct) =>
        api.GetAsync<AdHocFlightCreationContext>("/operations/flights/mobile/adhoc/context", ct);

    internal Task<CreatedAdHocFlight> CreateAdHocFlightAsync(Guid id, AdHocFlightDetails request, CancellationToken ct) =>
        api.PutAsync<AdHocFlightDetails, CreatedAdHocFlight>($"/operations/flights/mobile/adhoc/{id}?portal=true", request, ifMatch: null, ct);

    internal Task<CreatedAdHocFlight> CreateAdministratorAdHocFlightAsync(Guid id, Guid stationId, AdHocFlightDetails request,
        CancellationToken ct) =>
        api.PutAsync<object, CreatedAdHocFlight>($"/operations/flights/adhoc/{id}",
            new { stationId, request.CustomerId, request.CustomerCode, request.ArrivalFlightNumber, request.DepartureFlightNumber,
                request.ScheduledArrivalUtc, request.ScheduledDepartureUtc, request.IsFlight, request.AircraftTypeId,
                request.ArrivalWarningConfirmation },
            ifMatch: null, ct);

    internal Task UpdateAdHocFlightDetailsAsync(Guid id, AdHocFlightDetails request, string rowVersion, CancellationToken ct) =>
        api.PutAsync($"/operations/flights/adhoc/{id}/details", request, rowVersion, ct);

    public Task DeleteFlightAsync(Guid id, string rowVersion, CancellationToken ct = default) =>
        api.DeleteAsync($"/operations/flights/{id}", rowVersion, ct);

    internal Task DeleteFlightsAsync(IReadOnlyList<FlightListItem> rows, CancellationToken ct = default) =>
        api.PostAsync("/operations/flights/bulk-delete", new
        {
            flights = rows.Select(row => new { flightId = row.Id, row.RowVersion }).ToArray()
        }, ct);

    public Task<PortalFlightOperations> GetPortalFlightOperationsAsync(Guid id, CancellationToken ct = default) =>
        api.GetAsync<PortalFlightOperations>(PortalOperationsPath(id), ct);

    public Task DownloadPortalWorkOrderAsync(Guid id, CancellationToken ct = default) =>
        api.DownloadFileAsync($"{PortalOperationsPath(id)}/print", "work-order.pdf", ct);

    public Task<PortalFlightOperations> ApprovePortalFlightAsync(Guid id, string rowVersion, CancellationToken ct = default) =>
        api.PutAsync<object, PortalFlightOperations>($"{PortalOperationsPath(id)}/approval", new { }, rowVersion, ct);

    public Task<PortalFlightOperations> UnlockPortalFlightAsync(Guid id, string rowVersion, CancellationToken ct = default) =>
        api.DeleteAsync<PortalFlightOperations>($"{PortalOperationsPath(id)}/approval", rowVersion, ct);

    internal Task DeletePortalOrderAsync(Guid id, PortalFlightOrderKind kind, string rowVersion, CancellationToken ct = default)
    {
        var order = kind == PortalFlightOrderKind.WorkOrder ? "work-order" : "cancellation-order";
        return api.DeleteAsync($"{PortalOperationsPath(id)}/{order}", rowVersion, ct);
    }

    public Task<PortalFlightOperations> SavePortalFlightWorkAsync(Guid id, PortalWorkBatchRequest request,
        string rowVersion, CancellationToken ct = default) =>
        PutPortalWorkAsync(
            $"{PortalOperationsPath(id)}/batch", request, rowVersion, ct);

    public Task<PortalFlightOperations> SavePortalReturnToRampAsync(Guid id, Guid occurrenceId,
        PortalReturnToRampRequest request, string rowVersion, CancellationToken ct = default) =>
        PutPortalWorkAsync(
            $"{PortalOperationsPath(id)}/returns-to-ramp/{occurrenceId}", request, rowVersion, ct);

    // Serialize media before JS interop converts nested byte arrays to typed arrays.
    private Task<PortalFlightOperations> PutPortalWorkAsync<TRequest>(string path, TRequest request, string rowVersion,
        CancellationToken ct) => api.PutAsync<JsonElement, PortalFlightOperations>(
            path, JsonSerializer.SerializeToElement(request, JsonSerializerOptions.Web), rowVersion, ct);

    public Task SavePortalCancellationAsync(Guid id, PortalFlightCancellationRequest request, string rowVersion,
        CancellationToken ct = default) =>
        api.PutAsync($"{PortalOperationsPath(id)}/cancellation", request, rowVersion, ct);

    public Task UpdatePortalCancellationAsync(Guid id, Guid submissionId, PortalFlightCancellationRequest request,
        string rowVersion, CancellationToken ct = default) =>
        api.PutAsync($"{PortalOperationsPath(id)}/cancellation/{submissionId}", request, rowVersion, ct);

    public Task UndoPortalCancellationAsync(Guid id, Guid submissionId, string rowVersion, CancellationToken ct = default) =>
        api.DeleteAsync($"{PortalOperationsPath(id)}/cancellation/{submissionId}", rowVersion, ct);

    public Task DownloadPortalFlightMediaAsync(Guid id, string relativePath, string? fallbackFileName = null,
        CancellationToken ct = default) =>
        api.DownloadFileAsync($"{PortalOperationsPath(id)}/{relativePath}", fallbackFileName, ct);

    public Task<string> GetPortalFlightMediaPreviewUrlAsync(Guid id, string relativePath, CancellationToken ct = default) =>
        api.GetFilePreviewUrlAsync($"{PortalOperationsPath(id)}/{relativePath}", ct);

    public Task<IReadOnlyList<Guid>> GetNotificationTargetsAsync(IReadOnlyList<Guid> flightIds, CancellationToken ct = default) =>
        api.PostAsync<object, IReadOnlyList<Guid>>("/operations/flights/notification-targets", new { flightIds }, ct);

    public Task<Guid> ScheduleFlightAsync(ScheduleFlightRequestModel request, CancellationToken ct = default) =>
        api.PostAsync<ScheduleFlightRequestModel, Guid>("/operations/flights", request, ct);

    public Task<IReadOnlyList<Guid>> ScheduleFlightsAsync(ScheduleFlightsRequestModel request, CancellationToken ct = default) =>
        api.PostAsync<ScheduleFlightsRequestModel, IReadOnlyList<Guid>>("/operations/flights/bulk", request, ct);

    internal Task DownloadFlightScheduleTemplateAsync(CancellationToken ct) =>
        api.DownloadFileAsync($"{FlightScheduleImportPath}/template", "flight-schedule-template.xlsx", ct);

    internal Task<FlightScheduleImportResult> ImportFlightScheduleAsync(byte[] content, string fileName,
        string? arrivalWarningConfirmation, CancellationToken ct) =>
        api.UploadFileWithValidationAsync<FlightScheduleImportResult>(FlightScheduleImportPath, content, fileName,
            ExcelContentType, maximumResponseBytes: 16 * 1024 * 1024, ct,
            arrivalWarningConfirmation is null ? null : new Dictionary<string, string> { ["arrivalWarningConfirmation"] = arrivalWarningConfirmation });

    internal Task<FlightSchedulePreviewResult> PreviewFlightScheduleAsync(byte[] content, string fileName, CancellationToken ct) =>
        api.UploadFileWithValidationAsync<FlightSchedulePreviewResult>($"{FlightScheduleImportPath}/preview", content, fileName,
            ExcelContentType, maximumResponseBytes: 16 * 1024 * 1024, ct);

    internal Task<FlightScheduleReadyImportResult> ImportReadyFlightScheduleRowsAsync(byte[] content, string fileName,
        string readyToken, string? arrivalWarningConfirmation, CancellationToken ct)
    {
        var fields = new Dictionary<string, string> { ["readyToken"] = readyToken };
        if (arrivalWarningConfirmation is not null)
            fields["arrivalWarningConfirmation"] = arrivalWarningConfirmation;
        return api.UploadFileWithValidationAsync<FlightScheduleReadyImportResult>($"{FlightScheduleImportPath}/ready", content, fileName,
            ExcelContentType, maximumResponseBytes: 16 * 1024 * 1024, ct, fields);
    }

    internal Task DownloadFailedFlightScheduleRowsAsync(byte[] content, string fileName, string? failedToken, CancellationToken ct) =>
        api.UploadFileForDownloadAsync($"{FlightScheduleImportPath}/failed-rows", content, fileName, ExcelContentType,
            "flight-schedule-failed-rows.xlsx", ct,
            failedToken is null ? null : new Dictionary<string, string> { ["failedToken"] = failedToken });

    public Task UpdateFlightAsync(Guid id, UpdateScheduledFlightRequestModel request, string rowVersion, CancellationToken ct = default) =>
        api.PutAsync($"/operations/flights/{id}", request, rowVersion, ct);

    public Task ChangeFlightNumberAsync(Guid id, ChangeFlightNumberRequestModel request, string rowVersion, CancellationToken ct = default) =>
        api.PostAsync($"/operations/flights/{id}/change-number", request, rowVersion, ct);

    public Task AssignFlightEmployeesAsync(Guid id, IReadOnlyList<Guid> staffMemberIds, string rowVersion, CancellationToken ct = default) =>
        api.PostAsync($"/operations/flights/{id}/assign", new AssignFlightEmployeesRequestModel(staffMemberIds), rowVersion, ct);

    private static string PortalOperationsPath(Guid id) => $"/operations/flights/{id}/operations";

    private sealed class QueryBuilder
    {
        private readonly List<string> _parts = [];

        public QueryBuilder Add(string key, int value)
        {
            _parts.Add($"{key}={value.ToString(CultureInfo.InvariantCulture)}");
            return this;
        }

        public QueryBuilder Add(string key, string? value)
        {
            if (!string.IsNullOrWhiteSpace(value))
                _parts.Add($"{key}={Uri.EscapeDataString(value)}");
            return this;
        }

        public QueryBuilder Add(string key, Guid? value)
        {
            if (value is { } v)
                _parts.Add($"{key}={v}");
            return this;
        }

        public QueryBuilder Add(string key, DateTimeOffset? value)
        {
            if (value is { } v)
                _parts.Add($"{key}={Uri.EscapeDataString(v.ToString("O", CultureInfo.InvariantCulture))}");
            return this;
        }

        public string Build() => _parts.Count == 0 ? string.Empty : "?" + string.Join('&', _parts);
    }
}
