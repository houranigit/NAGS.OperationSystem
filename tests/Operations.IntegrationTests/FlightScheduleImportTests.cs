using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using ClosedXML.Excel;
using MasterData.Contracts.Seeding;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.Extensions.DependencyInjection;
using Operations.Application.Contracts;
using Shouldly;

namespace Operations.IntegrationTests;

public sealed partial class FlightVisibilityScopeTests
{
    private const string ImportPath = Base + "/flights/import";
    private const string ScheduleSheet = "Flight Schedule";
    private const string WorkbookMediaType = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";

    [Fact]
    public async Task Flight_schedule_import_round_trips_mixed_rows_and_rejects_replay()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var first = await SetupMasterDataAsync(admin);
        var second = await SetupMasterDataAsync(admin);
        var riyadhStation = await PostForIdAsync(admin, $"{MasterDataBase}/stations", new
        {
            iataCode = NextThreeLetterCode(), name = "Import overnight station", city = "Riyadh",
            first.CountryId, timeZoneId = "Asia/Riyadh"
        });
        var extraServiceLabel = $"Fuel, oil {Guid.NewGuid():N}";
        var extraService = await PostForIdAsync(admin, $"{MasterDataBase}/services", new { name = extraServiceLabel });
        var thirdServiceLabel = $"Towing {Guid.NewGuid():N}";
        var thirdService = await PostForIdAsync(admin, $"{MasterDataBase}/services", new { name = thirdServiceLabel });
        var aircraftModel = $"737-{Guid.NewGuid():N}".ToUpperInvariant();
        var aircraftId = await PostForIdAsync(admin, $"{MasterDataBase}/aircraft-types", new { manufacturer = "Boeing", model = aircraftModel });
        var aircraftLabel = $"Boeing {aircraftModel}";
        var firstChoices = await ReadImportChoicesAsync(admin, first);
        var secondChoices = await ReadImportChoicesAsync(admin, second with { StationId = riyadhStation });
        var adHocType = await ReadImportOptionAsync(admin, "operation-types", WellKnownMasterDataIds.AdHocOperationType);

        using var template = await DownloadImportWorkbookAsync(admin);
        using var workbook = new XLWorkbook(template);
        var sheet = workbook.Worksheet(ScheduleSheet);
        sheet.Row(1).Cells(1, 10).Select(cell => cell.GetString()).ShouldBe([
            "Station", "Customer", "Flight Number", "Operation Type", "Aircraft Type", "Arrival Date",
            "Arrival Time (24 format)", "Departure Date", "Departure Time (24 format)", "Scheduled Services"
        ]);
        sheet.Row(2).Cells(1, 10).ShouldAllBe(cell => cell.IsEmpty());
        foreach (var column in new[] { 1, 2, 4, 5, 10 })
            sheet.Cell(2, column).GetDataValidation().AllowedValues.ShouldBe(XLAllowedValues.List);
        var serviceRule = sheet.Cell("J2").GetDataValidation();
        var stationRule = sheet.Cell("A2").GetDataValidation();
        serviceRule.ShowErrorMessage.ShouldBeTrue();
        serviceRule.ErrorStyle.ShouldBe(stationRule.ErrorStyle);
        workbook.Worksheet("_Lists").CellsUsed().Select(cell => cell.GetString()).ShouldContain(aircraftLabel);

        SetImportRow(sheet, 2, firstChoices with { AircraftType = aircraftLabel }, "0011");
        sheet.Cell(2, 7).Value = TimeSpan.Zero;
        sheet.Cell("K1").Value = "Scheduled Services";
        sheet.Cell("L1").Value = "Scheduled Services3";
        sheet.Cell("M1").Value = "Scheduled Services 4";
        sheet.Cell("K2").Value = extraServiceLabel;
        sheet.Cell("L2").Value = thirdServiceLabel;
        sheet.Cell("M2").Value = firstChoices.Service;
        SetImportRow(sheet, 4, secondChoices with { Service = "", OperationType = adHocType.Name }, "0012");
        sheet.Cell(4, 6).Value = "2030-04-02";
        sheet.Cell(4, 7).Value = "23:50";
        sheet.Cell(4, 8).Value = "2030-04-03";
        sheet.Cell(4, 9).Value = "01:15";

        var bytes = SaveWorkbook(workbook);
        using var imported = await UploadImportWorkbookAsync(admin, bytes);
        var result = await ReadImportResultAsync(imported, HttpStatusCode.OK);
        result.CreatedCount.ShouldBe(2);
        result.Issues.ShouldBeEmpty();

        var firstFlight = (await ImportedFlightsAsync(admin, first.CustomerId)).ShouldHaveSingleItem();
        firstFlight.FlightNumber.ShouldBe("0011");
        firstFlight.StationId.ShouldBe(first.StationId);
        firstFlight.ScheduledArrivalUtc.ShouldBe(new DateTimeOffset(2030, 4, 2, 0, 0, 0, TimeSpan.Zero));
        var firstDetail = await admin.GetFromJsonAsync<FlightDetailDto>($"{Base}/flights/{firstFlight.Id}");
        firstDetail!.OperationTypeId.ShouldBe(first.OperationTypeId);
        firstDetail.PlannedServices.Select(service => service.ServiceId).ShouldBe([first.ServiceId, extraService, thirdService], ignoreOrder: true);
        firstDetail.AircraftTypeId.ShouldBe(aircraftId);
        firstDetail.AircraftTypeModel.ShouldBe(aircraftModel);
        firstDetail.AssignedEmployees.ShouldBeEmpty();

        var overnight = (await ImportedFlightsAsync(admin, second.CustomerId)).ShouldHaveSingleItem();
        overnight.FlightNumber.ShouldBe("0012");
        overnight.StationId.ShouldBe(riyadhStation);
        overnight.ScheduledArrivalUtc.ShouldBe(new DateTimeOffset(2030, 4, 2, 20, 50, 0, TimeSpan.Zero));
        overnight.ScheduledDepartureUtc.ShouldBe(new DateTimeOffset(2030, 4, 2, 22, 15, 0, TimeSpan.Zero));
        var overnightDetail = await admin.GetFromJsonAsync<FlightDetailDto>($"{Base}/flights/{overnight.Id}");
        overnightDetail!.OperationTypeId.ShouldBe(WellKnownMasterDataIds.AdHocOperationType);
        overnightDetail.AircraftTypeId.ShouldBeNull();
        overnightDetail.PlannedServices.ShouldBeEmpty();

        using var replay = await UploadImportWorkbookAsync(admin, bytes);
        var replayResult = await ReadImportResultAsync(replay, HttpStatusCode.UnprocessableEntity);
        replayResult.CreatedCount.ShouldBe(0);
        replayResult.Issues.Select(issue => issue.Row).Distinct().ShouldBe([2, 4]);
        (await ImportedFlightsAsync(admin, first.CustomerId)).ShouldHaveSingleItem();
        (await ImportedFlightsAsync(admin, second.CustomerId)).ShouldHaveSingleItem();
    }

    [Fact]
    public async Task Flight_schedule_import_returns_mixed_errors_without_creating_valid_rows()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var choices = await ReadImportChoicesAsync(admin, refs);
        using var template = await DownloadImportWorkbookAsync(admin);
        using var workbook = new XLWorkbook(template);
        var sheet = workbook.Worksheet(ScheduleSheet);
        SetImportRow(sheet, 2, choices, "abc12");
        SetImportRow(sheet, 3, choices, "ABC12");
        SetImportRow(sheet, 4, choices, "3142");
        sheet.Cell(4, 7).Value = "24:01";
        sheet.Cell(4, 10).Value = $"{choices.Service}, {choices.Service}";
        sheet.Cell(4, 9).FormulaA1 = "TIME(13,0,0)";
        sheet.Cell("K1").Value = "Scheduled Services2";
        sheet.Cell("K3").FormulaA1 = "J3";
        sheet.Cell("K4").Value = "Unlisted service";
        SetImportRow(sheet, 5, choices, "3143");
        SetImportRow(sheet, 6, choices, "3144");
        sheet.Cell(6, 8).Value = new DateTime(2030, 4, 1);

        using var response = await UploadImportWorkbookAsync(admin, SaveWorkbook(workbook));
        var result = await ReadImportResultAsync(response, HttpStatusCode.UnprocessableEntity);
        result.CreatedCount.ShouldBe(0);
        result.Issues.Select(issue => issue.Row).Distinct().ShouldBe([2, 3, 4, 6]);
        result.Issues.ShouldContain(issue => issue.Row == 4 && issue.Column == "Arrival Time (24 format)");
        result.Issues.ShouldContain(issue => issue.Row == 4 && issue.Column == "Departure Time (24 format)");
        result.Issues.ShouldContain(issue => issue.Row == 4 && issue.Column == "Scheduled Services");
        result.Issues.ShouldContain(issue => issue.Row == 4 && issue.Column == "Scheduled Services2 (K)");
        result.Issues.ShouldContain(issue => issue.Row == 3 && issue.Column == "Scheduled Services2 (K)" &&
            issue.Code == "Operations.FlightScheduleImport.FormulaNotAllowed");
        (await ImportedFlightsAsync(admin, refs.CustomerId)).ShouldBeEmpty();
    }

    [Fact]
    public async Task Flight_schedule_import_enforces_catalog_permissions_station_scope_and_template_issuance()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        using var anonymous = factory.CreateClient();
        var first = await SetupMasterDataAsync(admin);
        var second = await SetupMasterDataAsync(admin);
        var aircraftModel = $"A-{Guid.NewGuid():N}".ToUpperInvariant();
        var aircraftId = await PostForIdAsync(admin, $"{MasterDataBase}/aircraft-types", new { manufacturer = "Airbus", model = aircraftModel });
        var aircraftLabel = $"Airbus {aircraftModel}";
        var allowed = await CreateStaffLoginAsync(admin, first, ["operations.flights.schedule", "masterdata.reference.view-options"]);
        var noCatalog = await CreateStaffLoginAsync(admin, first, ["operations.flights.schedule"]);
        using var scheduler = allowed.Client;
        using var scheduleOnly = noCatalog.Client;

        using var anonymousDownload = await anonymous.GetAsync($"{ImportPath}/template");
        anonymousDownload.StatusCode.ShouldBe(HttpStatusCode.Unauthorized);
        using var deniedDownload = await scheduleOnly.GetAsync($"{ImportPath}/template");
        deniedDownload.StatusCode.ShouldBe(HttpStatusCode.Forbidden);

        var firstChoices = await ReadImportChoicesAsync(admin, first);
        var secondChoices = await ReadImportChoicesAsync(admin, second);
        using var scopedTemplate = await DownloadImportWorkbookAsync(scheduler);
        using var scopedWorkbook = new XLWorkbook(scopedTemplate);
        var scopedLists = scopedWorkbook.Worksheet("_Lists").CellsUsed().Select(cell => cell.GetString()).ToHashSet();
        scopedLists.ShouldContain(firstChoices.Station);
        scopedLists.ShouldNotContain(secondChoices.Station);
        scopedLists.ShouldContain(aircraftLabel);

        using var template = await DownloadImportWorkbookAsync(admin);
        using var workbook = new XLWorkbook(template);
        var sheet = workbook.Worksheet(ScheduleSheet);
        SetImportRow(sheet, 2, secondChoices with { Service = "", AircraftType = aircraftLabel }, "3377");
        sheet.Cell("K1").Value = "Scheduled Services2";
        sheet.Cell("K2").Value = secondChoices.Service;
        var bytes = SaveWorkbook(workbook);
        using var deniedUpload = await UploadImportWorkbookAsync(scheduleOnly, bytes);
        deniedUpload.StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        using var foreignUpload = await UploadImportWorkbookAsync(scheduler, bytes);
        var result = await ReadImportResultAsync(foreignUpload, HttpStatusCode.UnprocessableEntity);
        result.Issues.ShouldContain(issue => issue.Row == 2 && issue.Column == "Station");

        var servicePath = $"{MasterDataBase}/services/{second.ServiceId}";
        var service = await admin.GetFromJsonAsync<ConcurrencyDetail>(servicePath);
        using var deactivate = new HttpRequestMessage(HttpMethod.Post, $"{servicePath}/deactivate");
        deactivate.Headers.TryAddWithoutValidation("If-Match", service!.RowVersion);
        using var deactivated = await admin.SendAsync(deactivate);
        deactivated.StatusCode.ShouldBe(HttpStatusCode.NoContent);

        var aircraftPath = $"{MasterDataBase}/aircraft-types/{aircraftId}";
        var aircraft = await admin.GetFromJsonAsync<ConcurrencyDetail>(aircraftPath);
        using var deactivateAircraft = new HttpRequestMessage(HttpMethod.Post, $"{aircraftPath}/deactivate");
        deactivateAircraft.Headers.TryAddWithoutValidation("If-Match", aircraft!.RowVersion);
        using var aircraftDeactivated = await admin.SendAsync(deactivateAircraft);
        aircraftDeactivated.StatusCode.ShouldBe(HttpStatusCode.NoContent);

        using var staleUpload = await UploadImportWorkbookAsync(admin, bytes);
        var staleResult = await ReadImportResultAsync(staleUpload, HttpStatusCode.UnprocessableEntity);
        staleResult.Issues.ShouldContain(issue => issue.Row == 2 && issue.Column == "Scheduled Services2 (K)");
        staleResult.Issues.ShouldContain(issue => issue.Row == 2 && issue.Column == "Aircraft Type");

        using var imitation = new XLWorkbook();
        var imitationSheet = imitation.Worksheets.Add(ScheduleSheet);
        for (var column = 1; column <= 10; column++)
            imitationSheet.Cell(1, column).Value = sheet.Cell(1, column).GetString();
        SetImportRow(imitationSheet, 2, firstChoices, "3378");
        using var unissued = await UploadImportWorkbookAsync(admin, SaveWorkbook(imitation));
        unissued.StatusCode.ShouldBe(HttpStatusCode.BadRequest);

        using var downloaded = new MemoryStream(bytes);
        using var alteredLookups = new XLWorkbook(downloaded);
        alteredLookups.Worksheet("_Lists").CellsUsed().Single(cell => cell.GetString() == secondChoices.Station).Value = "Changed station";
        using var tampered = await UploadImportWorkbookAsync(admin, SaveWorkbook(alteredLookups));
        tampered.StatusCode.ShouldBe(HttpStatusCode.BadRequest);

        using var originalHeader = new MemoryStream(bytes);
        using var alteredHeader = new XLWorkbook(originalHeader);
        alteredHeader.Worksheet(ScheduleSheet).Cell(1, 4).Value = "Changed header";
        using var altered = await UploadImportWorkbookAsync(admin, SaveWorkbook(alteredHeader));
        altered.StatusCode.ShouldBe(HttpStatusCode.BadRequest);

        using var currentTemplate = new MemoryStream(bytes);
        using var obsoleteWorkbook = new XLWorkbook(currentTemplate);
        var protector = factory.Services.GetRequiredService<IDataProtectionProvider>()
            .CreateProtector("OperationsSystem.FlightScheduleImport.Template");
        var issuance = obsoleteWorkbook.Worksheet("_Lists").Cell("J1");
        var payload = protector.Unprotect(issuance.GetString());
        payload.ShouldStartWith("3:");
        issuance.Value = protector.Protect($"2{payload[1..]}");
        using var obsolete = await UploadImportWorkbookAsync(admin, SaveWorkbook(obsoleteWorkbook));
        obsolete.StatusCode.ShouldBe(HttpStatusCode.BadRequest);

        using var extensionTemplate = new MemoryStream(bytes);
        using var invalidExtension = new XLWorkbook(extensionTemplate);
        invalidExtension.Worksheet(ScheduleSheet).Cell("K1").Clear(XLClearOptions.Contents);
        using var invalidColumns = await UploadImportWorkbookAsync(admin, SaveWorkbook(invalidExtension));
        invalidColumns.StatusCode.ShouldBe(HttpStatusCode.BadRequest);

        (await ImportedFlightsAsync(admin, first.CustomerId)).ShouldBeEmpty();
        (await ImportedFlightsAsync(admin, second.CustomerId)).ShouldBeEmpty();
    }

    [Fact]
    public async Task Flight_schedule_import_commits_only_one_of_two_simultaneous_matching_uploads()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var choices = await ReadImportChoicesAsync(admin, refs);
        using var template = await DownloadImportWorkbookAsync(admin);
        using var workbook = new XLWorkbook(template);
        SetImportRow(workbook.Worksheet(ScheduleSheet), 2, choices, "3840");
        var bytes = SaveWorkbook(workbook);

        var responses = await Task.WhenAll(UploadImportWorkbookAsync(admin, bytes), UploadImportWorkbookAsync(admin, bytes));
        using var first = responses[0];
        using var second = responses[1];
        responses.Select(response => response.StatusCode).ShouldBe([HttpStatusCode.OK, HttpStatusCode.UnprocessableEntity], ignoreOrder: true);
        var rejected = await ReadImportResultAsync(responses.Single(response => response.StatusCode != HttpStatusCode.OK),
            HttpStatusCode.UnprocessableEntity);
        rejected.Issues.ShouldContain(issue => issue.Row == 2);
        (await ImportedFlightsAsync(admin, refs.CustomerId)).ShouldHaveSingleItem();
    }

    private static async Task<ImportChoices> ReadImportChoicesAsync(HttpClient admin, MasterDataRefs refs)
    {
        var station = await ReadImportOptionAsync(admin, "stations", refs.StationId);
        var customer = await ReadImportOptionAsync(admin, "customers", refs.CustomerId);
        var service = await ReadImportOptionAsync(admin, "services", refs.ServiceId);
        var operationType = await ReadImportOptionAsync(admin, "operation-types", refs.OperationTypeId);
        return new(station.IataCode!, customer.Name, service.Name, operationType.Name);
    }

    private static async Task<ImportOption> ReadImportOptionAsync(HttpClient admin, string catalog, Guid id)
    {
        var options = await admin.GetFromJsonAsync<ImportOption[]>($"{MasterDataBase}/{catalog}/options");
        return options!.Single(option => option.Id == id);
    }

    private static async Task<MemoryStream> DownloadImportWorkbookAsync(HttpClient client)
    {
        using var response = await client.GetAsync($"{ImportPath}/template");
        response.StatusCode.ShouldBe(HttpStatusCode.OK);
        response.Headers.CacheControl!.NoStore.ShouldBeTrue();
        response.Content.Headers.ContentType!.MediaType.ShouldBe(WorkbookMediaType);
        response.Content.Headers.ContentDisposition!.FileNameStar.ShouldBe("flight-schedule-template.xlsx");
        return new MemoryStream(await response.Content.ReadAsByteArrayAsync());
    }

    private static void SetImportRow(IXLWorksheet sheet, int row, ImportChoices choices, string flightNumber)
    {
        sheet.Cell(row, 1).Value = choices.Station;
        sheet.Cell(row, 2).Value = choices.Customer;
        sheet.Cell(row, 3).Value = flightNumber;
        sheet.Cell(row, 4).Value = choices.OperationType;
        sheet.Cell(row, 5).Value = choices.AircraftType ?? string.Empty;
        sheet.Cell(row, 6).Value = new DateTime(2030, 4, 2);
        sheet.Cell(row, 7).Value = TimeSpan.FromHours(10);
        sheet.Cell(row, 8).Value = new DateTime(2030, 4, 2);
        sheet.Cell(row, 9).Value = TimeSpan.FromHours(12);
        sheet.Cell(row, 10).Value = choices.Service;
    }

    private static byte[] SaveWorkbook(XLWorkbook workbook)
    {
        using var stream = new MemoryStream();
        workbook.SaveAs(stream);
        return stream.ToArray();
    }

    private static async Task<HttpResponseMessage> UploadImportWorkbookAsync(HttpClient client, byte[] bytes)
    {
        using var form = new MultipartFormDataContent();
        using var file = new ByteArrayContent(bytes);
        file.Headers.ContentType = new MediaTypeHeaderValue(WorkbookMediaType);
        form.Add(file, "file", "flights.xlsx");
        return await client.PostAsync(ImportPath, form);
    }

    private static async Task<ImportResult> ReadImportResultAsync(HttpResponseMessage response, HttpStatusCode expectedStatus)
    {
        response.StatusCode.ShouldBe(expectedStatus, await response.Content.ReadAsStringAsync());
        return (await response.Content.ReadFromJsonAsync<ImportResult>())!;
    }

    private static async Task<List<FlightListItemDto>> ImportedFlightsAsync(HttpClient client, Guid customerId)
    {
        var page = await client.GetFromJsonAsync<PagedList<FlightListItemDto>>($"{Base}/flights?customerId={customerId}");
        return page!.Items;
    }

    private sealed record ImportOption(Guid Id, string Name, string? IataCode);
    private sealed record ImportChoices(string Station, string Customer, string Service, string OperationType, string? AircraftType = null);
    private sealed record ImportResult(int CreatedCount, IReadOnlyList<ImportIssue> Issues);
    private sealed record ImportIssue(int Row, string? Column, string Code, string Message);
}
