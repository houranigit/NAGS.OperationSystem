using BuildingBlocks.Api.Authorization;
using BuildingBlocks.Api.Results;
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
        import.MapPost("", ImportAsync)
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

    private static async Task<IResult> ImportAsync(HttpRequest request, ISender sender,
        FlightScheduleImportWorkbook workbook, CancellationToken cancellationToken)
    {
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

        var read = workbook.Read(stream, cancellationToken);
        if (read.IsFailure)
        {
            return read.Error == FlightScheduleImportWorkbook.ExpandedWorkbookTooLarge
                ? TooLarge(read.Error)
                : ApiResults.Problem(read.Error);
        }

        var result = await sender.Send(read.Value, cancellationToken);
        if (result.IsFailure)
            return ApiResults.Problem(result.Error);

        return result.Value.Issues.Count == 0
            ? Results.Ok(result.Value)
            : Results.UnprocessableEntity(result.Value);
    }

    private static IResult MissingWorkbook() => ApiResults.Problem(Error.Validation(
        "Upload one system-issued .xlsx workbook in the file field.", "Operations.FlightScheduleImport.MissingWorkbook"));

    private static IResult TooLarge(Error error) => Results.Problem(
        detail: error.Description,
        statusCode: StatusCodes.Status413PayloadTooLarge,
        extensions: new Dictionary<string, object?> { ["code"] = error.Code });
}
