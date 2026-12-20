using BuildingBlocks.Api.Authorization;
using BuildingBlocks.Api.Results;
using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Domain.Results;
using MediatR;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Routing;
using Microsoft.Net.Http.Headers;
using Operations.Api.Imports;
using Operations.Application.Features.Flights;
using Operations.Domain.Authorization;

namespace Operations.Api.Endpoints;

internal static class FlightScheduleImportEndpoints
{
    private const int MaxRequestBytes = FlightScheduleImportWorkbook.MaxFileBytes + 64 * 1024;

    public static void Map(RouteGroupBuilder flights)
    {
        var import = flights.MapGroup("/import").RequirePermission(OperationsPermissions.Flights.Schedule);
        import.MapGet("/template", DownloadTemplateAsync);
        MapUpload(import, "", UploadAction.Import);
        MapUpload(import, "/preview", UploadAction.Preview);
        MapUpload(import, "/ready", UploadAction.Ready);
        MapUpload(import, "/failed-rows", UploadAction.FailedRows);
    }

    private static void MapUpload(RouteGroupBuilder import, string path, UploadAction action)
    {
        import.MapPost(path, (HttpRequest request, ISender sender, IUserContext user,
                FlightScheduleImportWorkbook workbook, FlightScheduleImportTokens tokens, CancellationToken cancellationToken) =>
            ProcessWorkbookAsync(request, sender, user, workbook, tokens, action, cancellationToken))
            .DisableAntiforgery()
            .WithMetadata(
                new RequestSizeLimitAttribute(MaxRequestBytes),
                new RequestFormLimitsAttribute { MultipartBodyLengthLimit = MaxRequestBytes });
    }

    private static async Task<IResult> DownloadTemplateAsync(HttpResponse response, ISender sender,
        FlightScheduleImportWorkbook workbook, CancellationToken cancellationToken)
    {
        response.Headers.CacheControl = "private, no-store";
        var catalog = await sender.Send(new GetFlightScheduleImportCatalogQuery(), cancellationToken);
        if (catalog.IsFailure)
            return ApiResults.Problem(catalog.Error);

        return Results.File(workbook.Create(catalog.Value), FlightScheduleImportWorkbook.ContentType,
            "flight-schedule-template.xlsx");
    }

    private static async Task<IResult> ProcessWorkbookAsync(HttpRequest request, ISender sender, IUserContext user,
        FlightScheduleImportWorkbook workbook, FlightScheduleImportTokens tokens, UploadAction action, CancellationToken cancellationToken)
    {
        request.HttpContext.Response.Headers.CacheControl = "private, no-store";
        var access = await sender.Send(new CheckFlightScheduleImportAccessQuery(), cancellationToken);
        if (access.IsFailure)
            return ApiResults.Problem(access.Error);

        if (request.ContentLength > MaxRequestBytes)
            return TooLarge(FlightScheduleImportWorkbook.UploadTooLarge);

        if (!MediaTypeHeaderValue.TryParse(request.ContentType, out var contentType) ||
            !string.Equals(contentType.MediaType.Value, "multipart/form-data", StringComparison.OrdinalIgnoreCase))
        {
            return MissingWorkbook();
        }

        IFormCollection form;
        try
        {
            form = await request.ReadFormAsync(cancellationToken);
        }
        catch (BadHttpRequestException ex) when (ex.StatusCode == StatusCodes.Status413PayloadTooLarge)
        {
            return TooLarge(FlightScheduleImportWorkbook.UploadTooLarge);
        }
        catch (InvalidDataException)
        {
            return MissingWorkbook();
        }

        if (form.Files.Count != 1 || form.Files.GetFile("file") is not { } file)
            return MissingWorkbook();
        if (file.Length == 0)
            return ApiResults.Problem(Error.Validation("The uploaded workbook is empty.",
                "Operations.FlightScheduleImport.EmptyWorkbook"));
        if (file.Length > FlightScheduleImportWorkbook.MaxFileBytes)
            return TooLarge(FlightScheduleImportWorkbook.UploadTooLarge);
        if (!string.Equals(Path.GetExtension(file.FileName), ".xlsx", StringComparison.OrdinalIgnoreCase))
            return ApiResults.Problem(FlightScheduleImportWorkbook.InvalidTemplate);

        using var stream = new MemoryStream((int)file.Length);
        await file.CopyToAsync(stream, cancellationToken);
        stream.Position = 0;

        var read = workbook.Read(stream, includePreview: action == UploadAction.Preview, cancellationToken);
        if (read.IsFailure)
        {
            return read.Error == FlightScheduleImportWorkbook.ExpandedWorkbookTooLarge
                ? TooLarge(read.Error)
                : ApiResults.Problem(read.Error);
        }

        var userId = user.UserId.GetValueOrDefault();
        var useFailedToken = action == UploadAction.FailedRows && form.ContainsKey("failedToken");
        if (userId == Guid.Empty && (action is UploadAction.Preview or UploadAction.Ready || useFailedToken))
        {
            return ApiResults.Problem(Error.Forbidden("The request requires an authenticated user.",
                "Operations.FlightScheduleImport.UserRequired"));
        }

        var command = read.Value.Command with { ArrivalWarningConfirmation = ReadToken(form, "arrivalWarningConfirmation") };
        if (action == UploadAction.Ready)
        {
            if (ReadToken(form, "readyToken") is not { } readyToken ||
                tokens.ReadReady(readyToken, userId, stream) is not { AttemptId: { } attemptId } readySelection)
            {
                return ApiResults.Problem(Error.Validation("Preview this workbook again before importing ready rows.",
                    "Operations.FlightScheduleImport.InvalidReadyToken"));
            }

            var readyResult = await sender.Send(new ImportReadyFlightScheduleCommand(
                command, readySelection.Rows.ToHashSet(), attemptId), cancellationToken);
            if (readyResult.IsFailure)
                return ApiResults.Problem(readyResult.Error);

            var failedRows = readyResult.Value.Issues.Where(issue => issue.Code != FlightArrivalWarning.Code)
                .Select(issue => issue.Row).Distinct().ToArray();
            var failedToken = failedRows.Length > 0 ? tokens.IssueFailed(userId, stream, failedRows) : null;
            return Results.Ok(new
            {
                readyResult.Value.CreatedCount,
                readyResult.Value.ImportedRows,
                readyResult.Value.Issues,
                readyResult.Value.ArrivalWarningConfirmation,
                FailedToken = failedToken
            });
        }

        if (useFailedToken)
        {
            if (ReadToken(form, "failedToken") is not { } failedToken ||
                tokens.ReadFailed(failedToken, userId, stream) is not { } failedSelection)
            {
                return ApiResults.Problem(Error.Validation("The failed rows selection does not match this workbook or account.",
                    "Operations.FlightScheduleImport.InvalidFailedToken"));
            }

            return DownloadFailedRows(workbook, stream, failedSelection.Rows.ToHashSet(), cancellationToken);
        }

        if (action == UploadAction.Import)
        {
            var imported = await sender.Send(command, cancellationToken);
            if (imported.IsFailure)
                return ApiResults.Problem(imported.Error);

            return imported.Value.Issues.Count == 0
                ? Results.Ok(imported.Value)
                : Results.UnprocessableEntity(imported.Value);
        }

        var result = await sender.Send(new PreviewFlightScheduleQuery(command), cancellationToken);
        if (result.IsFailure)
            return ApiResults.Problem(result.Error);

        if (action == UploadAction.Preview)
        {
            var issues = result.Value.Issues.ToLookup(issue => issue.Row);
            var rows = read.Value.PreviewRows.Select(row => row with
            {
                CustomerCode = result.Value.CustomerCodes.GetValueOrDefault(row.Row, row.CustomerCode),
                Issues = issues[row.Row].ToArray()
            }).ToArray();
            var readyRows = rows.Where(row => row.Issues.All(issue => issue.Code == FlightArrivalWarning.Code))
                .Select(row => row.Row).ToArray();
            var readyToken = readyRows.Length > 0 ? tokens.IssueReady(userId, stream, readyRows) : null;
            return Results.Ok(new { Rows = rows, ReadyToken = readyToken, result.Value.ArrivalWarningConfirmation });
        }

        var failedRowNumbers = result.Value.Issues.Where(issue => issue.Code != FlightArrivalWarning.Code)
            .Select(issue => issue.Row).ToHashSet();
        if (failedRowNumbers.Count == 0)
        {
            return ApiResults.Problem(Error.Validation("This workbook has no failed rows to download.",
                "Operations.FlightScheduleImport.NoFailedRows"));
        }

        return DownloadFailedRows(workbook, stream, failedRowNumbers, cancellationToken);
    }

    private static string? ReadToken(IFormCollection form, string field) =>
        form.TryGetValue(field, out var values) && values.Count == 1 && !string.IsNullOrWhiteSpace(values[0]) ? values[0] : null;

    private static IResult DownloadFailedRows(FlightScheduleImportWorkbook workbook, Stream stream,
        IReadOnlySet<int> failedRows, CancellationToken cancellationToken) =>
        Results.File(workbook.WriteFailedRows(stream, failedRows, cancellationToken),
            FlightScheduleImportWorkbook.ContentType, "flight-schedule-failed-rows.xlsx");

    private static IResult MissingWorkbook() => ApiResults.Problem(Error.Validation(
        "Upload one system-issued .xlsx workbook in the file field.", "Operations.FlightScheduleImport.MissingWorkbook"));

    private static IResult TooLarge(Error error) => Results.Problem(
        detail: error.Description,
        statusCode: StatusCodes.Status413PayloadTooLarge,
        extensions: new Dictionary<string, object?> { ["code"] = error.Code });

    private enum UploadAction
    {
        Import,
        Preview,
        Ready,
        FailedRows
    }
}
