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
        var second = await SetupMasterDataAsync(admin, "YQ");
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
        sheet.Row(1).Cells(1, 12).Select(cell => cell.GetString()).ShouldBe([
            "Station", "Customer", "Customer Code", "Arrival Flight Number", "Departure Flight Number",
            "Operation Type", "Aircraft Type", "Arrival Date",
            "Arrival Time (24 format)", "Departure Date", "Departure Time (24 format)", "Scheduled Services"
        ]);
        sheet.Row(2).Cells(1, 12).ShouldAllBe(cell => cell.IsEmpty());
        foreach (var column in new[] { 1, 2, 6, 7, 12 })
            sheet.Cell(2, column).GetDataValidation().AllowedValues.ShouldBe(XLAllowedValues.List);
        foreach (var cell in sheet.Range("C2:E2").Cells())
            cell.Style.NumberFormat.Format.ShouldBe("@");
        var codeRule = sheet.Cell("C2").GetDataValidation();
        codeRule.AllowedValues.ShouldBe(XLAllowedValues.TextLength);
        codeRule.MaxValue.ShouldBe("2");
        codeRule.IgnoreBlanks.ShouldBeTrue();
        var serviceRule = sheet.Cell("L2").GetDataValidation();
        var stationRule = sheet.Cell("A2").GetDataValidation();
        serviceRule.ShowErrorMessage.ShouldBeTrue();
        serviceRule.ErrorStyle.ShouldBe(stationRule.ErrorStyle);
        workbook.Worksheet("_Lists").CellsUsed().Select(cell => cell.GetString()).ShouldContain(aircraftLabel);

        SetImportRow(sheet, 2, firstChoices with { AircraftType = aircraftLabel }, "0011");
        sheet.Cell("C2").Value = "a1";
        sheet.Cell("E2").Value = "0034";
        sheet.Cell(2, 9).Value = TimeSpan.Zero;
        sheet.Cell("M1").Value = "Scheduled Services";
        sheet.Cell("N1").Value = "Scheduled Services3";
        sheet.Cell("O1").Value = "Scheduled Services 4";
        sheet.Cell("M2").Value = extraServiceLabel;
        sheet.Cell("N2").Value = thirdServiceLabel;
        sheet.Cell("O2").Value = firstChoices.Service;
        SetImportRow(sheet, 4, secondChoices with { Service = "", OperationType = adHocType.Name }, "0012");
        sheet.Cell("C4").Clear(XLClearOptions.Contents);
        sheet.Cell(4, 8).Value = "2030-04-02";
        sheet.Cell(4, 9).Value = "23:50";
        sheet.Cell(4, 10).Value = "2030-04-03";
        sheet.Cell(4, 11).Value = "01:15";

        var bytes = SaveWorkbook(workbook);
        using var previewResponse = await UploadImportWorkbookAsync(admin, bytes, $"{ImportPath}/preview");
        var preview = await ReadPreviewAsync(previewResponse);
        preview.Rows.Select(row => row.CustomerCode).ShouldBe(["A1", "YQ"]);
        preview.Rows.Select(row => row.ArrivalFlightNumber).ShouldBe(["0011", "0012"]);
        preview.Rows.Select(row => row.DepartureFlightNumber).ShouldBe(["0034", ""]);

        using var imported = await UploadImportWorkbookAsync(admin, bytes);
        var result = await ReadImportResultAsync(imported, HttpStatusCode.OK);
        result.CreatedCount.ShouldBe(2);
        result.Issues.ShouldBeEmpty();

        var firstFlight = (await ImportedFlightsAsync(admin, first.CustomerId)).ShouldHaveSingleItem();
        firstFlight.FlightNumber.ShouldBe("A1 0011/0034");
        firstFlight.CustomerCode.ShouldBe("A1");
        firstFlight.ArrivalFlightNumber.ShouldBe("0011");
        firstFlight.DepartureFlightNumber.ShouldBe("0034");
        firstFlight.StationId.ShouldBe(first.StationId);
        firstFlight.ScheduledArrivalUtc.ShouldBe(new DateTimeOffset(2030, 4, 2, 0, 0, 0, TimeSpan.Zero));
        var firstDetail = await admin.GetFromJsonAsync<FlightDetailDto>($"{Base}/flights/{firstFlight.Id}");
        firstDetail!.OperationTypeId.ShouldBe(first.OperationTypeId);
        firstDetail.PlannedServices.Select(service => service.ServiceId).ShouldBe([first.ServiceId, extraService, thirdService], ignoreOrder: true);
        firstDetail.AircraftTypeId.ShouldBe(aircraftId);
        firstDetail.AircraftTypeModel.ShouldBe(aircraftModel);
        firstDetail.AssignedEmployees.ShouldBeEmpty();

        var overnight = (await ImportedFlightsAsync(admin, second.CustomerId)).ShouldHaveSingleItem();
        overnight.FlightNumber.ShouldBe("YQ 0012");
        overnight.DepartureFlightNumber.ShouldBeNull();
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
        SetImportRow(sheet, 2, choices, "3140");
        SetImportRow(sheet, 3, choices, "3141");
        sheet.Cell("K3").Value = TimeSpan.FromHours(13);
        SetImportRow(sheet, 4, choices, "3142");
        sheet.Cell(4, 9).Value = "24:01";
        sheet.Cell(4, 12).Value = $"{choices.Service}, {choices.Service}";
        sheet.Cell(4, 11).FormulaA1 = "TIME(13,0,0)";
        sheet.Cell("M1").Value = "Scheduled Services2";
        sheet.Cell("M3").FormulaA1 = "L3";
        sheet.Cell("M4").Value = "Unlisted service";
        SetImportRow(sheet, 5, choices, "3143");
        sheet.Cell("I5").Value = TimeSpan.FromHours(9);
        SetImportRow(sheet, 6, choices, "3144");
        sheet.Cell(6, 10).Value = new DateTime(2030, 4, 1);
        SetImportRow(sheet, 7, choices, "AB12");
        SetImportRow(sheet, 8, choices, "");
        SetImportRow(sheet, 9, choices, "3145");
        sheet.Cell("C9").Value = "ABC";
        SetImportRow(sheet, 10, choices, "3146");
        sheet.Cell("E10").Value = "12345";
        SetImportRow(sheet, 11, choices, "3147");
        sheet.Cell("C11").Clear(XLClearOptions.Contents);
        sheet.Cell("I11").Value = TimeSpan.FromHours(7);

        using var response = await UploadImportWorkbookAsync(admin, SaveWorkbook(workbook));
        var result = await ReadImportResultAsync(response, HttpStatusCode.UnprocessableEntity);
        result.CreatedCount.ShouldBe(0);
        result.Issues.Select(issue => issue.Row).Distinct().ShouldBe([2, 3, 4, 6, 7, 8, 9, 10]);
        result.Issues.ShouldContain(issue => issue.Row == 7 && issue.Column == "Arrival Flight Number");
        result.Issues.ShouldContain(issue => issue.Row == 8 && issue.Column == "Arrival Flight Number");
        result.Issues.ShouldContain(issue => issue.Row == 9 && issue.Column == "Customer Code" &&
            issue.Code == "Operations.CustomerCode.InvalidFormat");
        result.Issues.ShouldContain(issue => issue.Row == 10 && issue.Column == "Departure Flight Number");
        result.Issues.ShouldContain(issue => issue.Row == 4 && issue.Column == "Arrival Time (24 format)");
        result.Issues.ShouldContain(issue => issue.Row == 4 && issue.Column == "Departure Time (24 format)");
        result.Issues.ShouldContain(issue => issue.Row == 4 && issue.Column == "Scheduled Services");
        result.Issues.ShouldContain(issue => issue.Row == 4 && issue.Column == "Scheduled Services2 (M)");
        result.Issues.ShouldContain(issue => issue.Row == 3 && issue.Column == "Scheduled Services2 (M)" &&
            issue.Code == "Operations.FlightScheduleImport.FormulaNotAllowed");
        (await ImportedFlightsAsync(admin, refs.CustomerId)).ShouldBeEmpty();
    }

    [Fact]
    public async Task Flight_schedule_import_previews_without_writing_and_exports_correctable_failed_rows()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var choices = await ReadImportChoicesAsync(admin, refs);
        using var template = await DownloadImportWorkbookAsync(admin);
        using var workbook = new XLWorkbook(template);
        var sheet = workbook.Worksheet(ScheduleSheet);
        SetImportRow(sheet, 2, choices, "0011");
        SetImportRow(sheet, 4, choices, "BAD%");
        sheet.Cell("M1").Value = "Scheduled Services2";
        sheet.Cell("M4").Value = "Unlisted service";
        sheet.Cell("M2").Value = choices.Service;
        var original = SaveWorkbook(workbook);

        using var previewResponse = await UploadImportWorkbookAsync(admin, original, $"{ImportPath}/preview");
        var preview = await ReadPreviewAsync(previewResponse);
        preview.Rows.Select(row => row.Row).ShouldBe([2, 4]);
        var ready = preview.Rows[0];
        ready.ArrivalFlightNumber.ShouldBe("0011");
        ready.Station.ShouldBe(choices.Station);
        ready.Services.ShouldContain(choices.Service);
        ready.Issues.ShouldBeEmpty();
        var failed = preview.Rows[1];
        failed.ArrivalFlightNumber.ShouldBe("BAD%");
        failed.Services.ShouldContain("Unlisted service");
        failed.Issues.ShouldContain(issue => issue.Column == "Arrival Flight Number");
        failed.Issues.ShouldContain(issue => issue.Column == "Scheduled Services2 (M)");
        (await ImportedFlightsAsync(admin, refs.CustomerId)).ShouldBeEmpty();

        using var export = await UploadImportWorkbookAsync(admin, original, $"{ImportPath}/failed-rows");
        export.StatusCode.ShouldBe(HttpStatusCode.OK);
        export.Headers.CacheControl!.NoStore.ShouldBeTrue();
        export.Content.Headers.ContentType!.MediaType.ShouldBe(WorkbookMediaType);
        export.Content.Headers.ContentDisposition!.FileNameStar.ShouldBe("flight-schedule-failed-rows.xlsx");
        using var correction = new MemoryStream(await export.Content.ReadAsByteArrayAsync());
        using var failedRows = new XLWorkbook(correction);
        var failedSheet = failedRows.Worksheet(ScheduleSheet);
        failedSheet.Cell("D2").IsEmpty().ShouldBeTrue();
        failedSheet.Cell("M2").IsEmpty().ShouldBeTrue();
        failedSheet.Cell("D4").GetString().ShouldBe("BAD%");
        failedSheet.Cell("M4").GetString().ShouldBe("Unlisted service");
        failedSheet.Cell("M1").GetString().ShouldBe("Scheduled Services2");
        failedSheet.Cell("A4").GetDataValidation().AllowedValues.ShouldBe(XLAllowedValues.List);
        failedSheet.Cell("L4").GetDataValidation().ShowErrorMessage.ShouldBeTrue();
        (await ImportedFlightsAsync(admin, refs.CustomerId)).ShouldBeEmpty();

        failedSheet.Cell("D4").Value = "0014";
        failedSheet.Cell("M4").Clear(XLClearOptions.Contents);
        var corrected = SaveWorkbook(failedRows);
        using var correctedPreviewResponse = await UploadImportWorkbookAsync(admin, corrected, $"{ImportPath}/preview");
        var correctedRow = (await ReadPreviewAsync(correctedPreviewResponse)).Rows.ShouldHaveSingleItem();
        correctedRow.Row.ShouldBe(4);
        correctedRow.Issues.ShouldBeEmpty();
        using var noFailures = await UploadImportWorkbookAsync(admin, corrected, $"{ImportPath}/failed-rows");
        noFailures.StatusCode.ShouldBe(HttpStatusCode.BadRequest);
        (await ImportedFlightsAsync(admin, refs.CustomerId)).ShouldBeEmpty();

        using var saved = await UploadImportWorkbookAsync(admin, corrected);
        (await ReadImportResultAsync(saved, HttpStatusCode.OK)).CreatedCount.ShouldBe(1);
        using var duplicateResponse = await UploadImportWorkbookAsync(admin, corrected, $"{ImportPath}/preview");
        var duplicate = (await ReadPreviewAsync(duplicateResponse)).Rows.ShouldHaveSingleItem();
        var existing = (await ImportedFlightsAsync(admin, refs.CustomerId)).ShouldHaveSingleItem();
        duplicate.Issues.ShouldContain(issue => issue.Code == "Operations.FlightImport.DuplicateExisting" &&
            issue.ExistingFlightId == existing.Id && issue.ExistingFlightNumber == existing.FlightNumber);
    }

    [Fact]
    public async Task Flight_schedule_import_saves_ready_rows_and_accepts_corrected_failed_rows_separately()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var choices = await ReadImportChoicesAsync(admin, refs);
        using var template = await DownloadImportWorkbookAsync(admin);
        using var workbook = new XLWorkbook(template);
        var sheet = workbook.Worksheet(ScheduleSheet);
        SetImportRow(sheet, 2, choices, "0011");
        SetImportRow(sheet, 4, choices, "0014");
        sheet.Cell("C4").Value = "ab12";
        sheet.Cell("I2").Value = TimeSpan.FromHours(8);
        SetImportRow(sheet, 6, choices, "0016");
        var original = SaveWorkbook(workbook);

        using var previewResponse = await UploadImportWorkbookAsync(admin, original, $"{ImportPath}/preview");
        var preview = await ReadPreviewAsync(previewResponse);
        preview.Rows.Where(row => row.Issues.Count == 0).Select(row => row.Row).ShouldBe([2, 6]);
        var failed = preview.Rows.Single(row => row.Row == 4);
        failed.CustomerCode.ShouldBe("ab12");
        failed.Issues.ShouldContain(issue => issue.Column == "Customer Code" && issue.Code == "Operations.CustomerCode.InvalidFormat");
        preview.ReadyToken.ShouldNotBeNullOrWhiteSpace();
        var readyForm = new Dictionary<string, string> { ["readyToken"] = preview.ReadyToken! };

        using var modifiedSource = new MemoryStream(original);
        using var modifiedWorkbook = new XLWorkbook(modifiedSource);
        modifiedWorkbook.Worksheet(ScheduleSheet).Cell("D2").Value = "1234";
        var modified = SaveWorkbook(modifiedWorkbook);
        using var mismatched = await UploadImportWorkbookAsync(admin, modified, $"{ImportPath}/ready", readyForm);
        mismatched.StatusCode.ShouldBe(HttpStatusCode.BadRequest);
        (await ImportedFlightsAsync(admin, refs.CustomerId)).ShouldBeEmpty();

        // A flight becomes a duplicate between the read-only preview and the save.
        using var concurrentFlight = await admin.PostAsJsonAsync($"{Base}/flights", new
        {
            refs.CustomerId, refs.StationId, refs.OperationTypeId, refs.AircraftTypeId, CustomerCode = "SV", ArrivalFlightNumber = "0016",
            ScheduledArrivalUtc = new DateTimeOffset(2030, 4, 2, 10, 0, 0, TimeSpan.Zero),
            ScheduledDepartureUtc = new DateTimeOffset(2030, 4, 2, 13, 0, 0, TimeSpan.Zero),
            PlannedServiceIds = new[] { refs.ServiceId }
        });
        concurrentFlight.StatusCode.ShouldBe(HttpStatusCode.Created);

        using var savedReady = await UploadImportWorkbookAsync(admin, original, $"{ImportPath}/ready", readyForm);
        var ready = await ReadReadyImportAsync(savedReady);
        ready.CreatedCount.ShouldBe(1);
        ready.ImportedRows.ShouldBe([2]);
        ready.Issues.Select(issue => issue.Row).Distinct().ShouldBe([4, 6]);
        ready.Issues.ShouldContain(issue => issue.Row == 6 && issue.Code == "Operations.FlightImport.DuplicateExisting");

        using var retried = await UploadImportWorkbookAsync(admin, original, $"{ImportPath}/ready", readyForm);
        var replay = await ReadReadyImportAsync(retried);
        replay.CreatedCount.ShouldBe(0);
        replay.ImportedRows.ShouldBe([2]);
        replay.Issues.Select(issue => issue.Row).Distinct().ShouldBe([4, 6]);
        (await ImportedFlightsAsync(admin, refs.CustomerId)).Select(flight => flight.ArrivalFlightNumber).ShouldBe(["0011", "0016"], ignoreOrder: true);

        replay.FailedToken.ShouldNotBeNullOrWhiteSpace();
        var failedForm = new Dictionary<string, string> { ["failedToken"] = replay.FailedToken! };
        using var mismatchedDownload = await UploadImportWorkbookAsync(admin, modified, $"{ImportPath}/failed-rows", failedForm);
        mismatchedDownload.StatusCode.ShouldBe(HttpStatusCode.BadRequest);
        using var failedExport = await UploadImportWorkbookAsync(admin, original, $"{ImportPath}/failed-rows", failedForm);
        failedExport.StatusCode.ShouldBe(HttpStatusCode.OK);
        using var exportStream = new MemoryStream(await failedExport.Content.ReadAsByteArrayAsync());
        using var failedWorkbook = new XLWorkbook(exportStream);
        var failedSheet = failedWorkbook.Worksheet(ScheduleSheet);
        failedSheet.Cell("D2").IsEmpty().ShouldBeTrue();
        failedSheet.Cell("C4").GetString().ShouldBe("ab12");
        failedSheet.Cell("D6").GetString().ShouldBe("0016");

        failedSheet.Cell("C4").Value = "a";
        failedSheet.Cell("D6").Value = "0017";
        failedSheet.Cell("I4").Value = TimeSpan.FromHours(9);
        failedSheet.Cell("I6").Value = TimeSpan.FromHours(11);
        using var correctedImport = await UploadImportWorkbookAsync(admin, SaveWorkbook(failedWorkbook));
        var corrected = await ReadImportResultAsync(correctedImport, HttpStatusCode.OK);
        corrected.CreatedCount.ShouldBe(2);
        (await ImportedFlightsAsync(admin, refs.CustomerId)).Select(flight => flight.ArrivalFlightNumber)
            .ShouldBe(["0011", "0014", "0016", "0017"], ignoreOrder: true);
    }

    [Fact]
    public async Task Flight_schedule_import_rechecks_nearby_flights_on_confirmation_and_never_overrides_exact_arrivals()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var choices = await ReadImportChoicesAsync(admin, refs);
        using var template = await DownloadImportWorkbookAsync(admin);
        using var workbook = new XLWorkbook(template);
        SetImportRow(workbook.Worksheet(ScheduleSheet), 2, choices, "1123");
        var bytes = SaveWorkbook(workbook);
        var arrival = new DateTimeOffset(2030, 4, 2, 10, 0, 0, TimeSpan.Zero);
        var first = await SchedulePortalFlightAtAsync(admin, refs, "1122", arrival.AddMinutes(-30), []);

        using var response = await UploadImportWorkbookAsync(admin, bytes);
        var warning = await ReadImportResultAsync(response, HttpStatusCode.UnprocessableEntity);
        warning.CreatedCount.ShouldBe(0);
        var issue = warning.Issues.ShouldHaveSingleItem();
        issue.Code.ShouldBe("Operations.Flight.NearbyArrival");
        issue.ExistingFlightId.ShouldBe(first);
        warning.ArrivalWarningConfirmation.ShouldNotBeNullOrWhiteSpace();

        await SchedulePortalFlightAtAsync(admin, refs, "1124", arrival.AddMinutes(30), []);
        var fields = new Dictionary<string, string> { ["arrivalWarningConfirmation"] = warning.ArrivalWarningConfirmation! };
        using var stale = await UploadImportWorkbookAsync(admin, bytes, fields: fields);
        var changed = await ReadImportResultAsync(stale, HttpStatusCode.UnprocessableEntity);
        changed.ArrivalWarningConfirmation.ShouldNotBeNullOrWhiteSpace();
        changed.ArrivalWarningConfirmation.ShouldNotBe(warning.ArrivalWarningConfirmation);
        fields["arrivalWarningConfirmation"] = changed.ArrivalWarningConfirmation!;
        using var confirmed = await UploadImportWorkbookAsync(admin, bytes, fields: fields);
        (await ReadImportResultAsync(confirmed, HttpStatusCode.OK)).CreatedCount.ShouldBe(1);

        using var duplicate = await UploadImportWorkbookAsync(admin, bytes, fields: fields);
        var blocked = await ReadImportResultAsync(duplicate, HttpStatusCode.UnprocessableEntity);
        blocked.Issues.ShouldHaveSingleItem().Code.ShouldBe("Operations.FlightImport.DuplicateExisting");
        blocked.ArrivalWarningConfirmation.ShouldBeNull();
        (await ImportedFlightsAsync(admin, refs.CustomerId)).Count.ShouldBe(3);
    }

    [Fact]
    public async Task Flight_schedule_import_warns_across_rows_and_holds_ready_rows_for_new_matches_after_preview()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var choices = await ReadImportChoicesAsync(admin, refs);
        using var template = await DownloadImportWorkbookAsync(admin);
        using var workbook = new XLWorkbook(template);
        var sheet = workbook.Worksheet(ScheduleSheet);
        SetImportRow(sheet, 2, choices, "1130");
        SetImportRow(sheet, 3, choices, "1131");
        sheet.Cell("I3").Value = new TimeSpan(10, 30, 0);
        SetImportRow(sheet, 4, choices, "1132");
        sheet.Cell("I4").Value = TimeSpan.FromHours(8);
        SetImportRow(sheet, 5, choices, "BAD%");
        var bytes = SaveWorkbook(workbook);

        using var response = await UploadImportWorkbookAsync(admin, bytes, $"{ImportPath}/preview");
        var preview = await ReadPreviewAsync(response);
        preview.ArrivalWarningConfirmation.ShouldNotBeNullOrWhiteSpace();
        preview.ReadyToken.ShouldNotBeNullOrWhiteSpace();
        foreach (var row in preview.Rows.Take(2))
        {
            var issue = row.Issues.ShouldHaveSingleItem();
            issue.Code.ShouldBe("Operations.Flight.NearbyArrival");
            issue.ExistingFlightId.ShouldBeNull();
        }
        preview.Rows[2].Issues.ShouldBeEmpty();
        var fields = new Dictionary<string, string>
        {
            ["readyToken"] = preview.ReadyToken!,
            ["arrivalWarningConfirmation"] = preview.ArrivalWarningConfirmation!
        };
        var existing = await SchedulePortalFlightAtAsync(admin, refs, "1133",
            new DateTimeOffset(2030, 4, 2, 9, 55, 0, TimeSpan.Zero), []);
        using var changed = await UploadImportWorkbookAsync(admin, bytes, $"{ImportPath}/ready", fields);
        var held = await ReadReadyImportAsync(changed);
        held.CreatedCount.ShouldBe(0);
        held.ImportedRows.ShouldBeEmpty();
        held.ArrivalWarningConfirmation.ShouldNotBeNullOrWhiteSpace();
        held.Issues.ShouldContain(issue => issue.Row == 2 && issue.ExistingFlightId == existing);
        held.Issues.ShouldNotContain(issue => issue.Row == 4);
        held.Issues.ShouldContain(issue => issue.Row == 5 && issue.Column == "Arrival Flight Number");

        fields["arrivalWarningConfirmation"] = held.ArrivalWarningConfirmation!;
        using var confirmed = await UploadImportWorkbookAsync(admin, bytes, $"{ImportPath}/ready", fields);
        var saved = await ReadReadyImportAsync(confirmed);
        saved.ImportedRows.ShouldBe([2, 3, 4]);
        saved.Issues.ShouldHaveSingleItem().Row.ShouldBe(5);
        saved.ArrivalWarningConfirmation.ShouldBeNull();
        using var retry = await UploadImportWorkbookAsync(admin, bytes, $"{ImportPath}/ready", fields);
        (await ReadReadyImportAsync(retry)).CreatedCount.ShouldBe(0);
        (await ImportedFlightsAsync(admin, refs.CustomerId)).Count.ShouldBe(4);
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
        sheet.Cell("M1").Value = "Scheduled Services2";
        sheet.Cell("M2").Value = secondChoices.Service;
        var bytes = SaveWorkbook(workbook);
        using var deniedUpload = await UploadImportWorkbookAsync(scheduleOnly, bytes);
        deniedUpload.StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        using var anonymousPreview = await UploadImportWorkbookAsync(anonymous, bytes, $"{ImportPath}/preview");
        anonymousPreview.StatusCode.ShouldBe(HttpStatusCode.Unauthorized);
        using var deniedPreview = await UploadImportWorkbookAsync(scheduleOnly, bytes, $"{ImportPath}/preview");
        deniedPreview.StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        using var deniedFailedRows = await UploadImportWorkbookAsync(scheduleOnly, bytes, $"{ImportPath}/failed-rows");
        deniedFailedRows.StatusCode.ShouldBe(HttpStatusCode.Forbidden);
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
        staleResult.Issues.ShouldContain(issue => issue.Row == 2 && issue.Column == "Scheduled Services2 (M)");
        staleResult.Issues.ShouldContain(issue => issue.Row == 2 && issue.Column == "Aircraft Type");

        using var imitation = new XLWorkbook();
        var imitationSheet = imitation.Worksheets.Add(ScheduleSheet);
        for (var column = 1; column <= 12; column++)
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
        alteredHeader.Worksheet(ScheduleSheet).Cell(1, 6).Value = "Changed header";
        using var altered = await UploadImportWorkbookAsync(admin, SaveWorkbook(alteredHeader));
        altered.StatusCode.ShouldBe(HttpStatusCode.BadRequest);

        using var currentTemplate = new MemoryStream(bytes);
        using var obsoleteWorkbook = new XLWorkbook(currentTemplate);
        var protector = factory.Services.GetRequiredService<IDataProtectionProvider>()
            .CreateProtector("OperationsSystem.FlightScheduleImport.Template");
        var issuance = obsoleteWorkbook.Worksheet("_Lists").Cell("J1");
        var payload = protector.Unprotect(issuance.GetString());
        payload.ShouldStartWith("4:");
        issuance.Value = protector.Protect($"3{payload[1..]}");
        using var obsolete = await UploadImportWorkbookAsync(admin, SaveWorkbook(obsoleteWorkbook));
        obsolete.StatusCode.ShouldBe(HttpStatusCode.BadRequest);

        using var extensionTemplate = new MemoryStream(bytes);
        using var invalidExtension = new XLWorkbook(extensionTemplate);
        invalidExtension.Worksheet(ScheduleSheet).Cell("M1").Clear(XLClearOptions.Contents);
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

    private static void SetImportRow(IXLWorksheet sheet, int row, ImportChoices choices, string arrivalFlightNumber)
    {
        sheet.Cell(row, 1).Value = choices.Station;
        sheet.Cell(row, 2).Value = choices.Customer;
        sheet.Cell(row, 3).Value = "SV";
        sheet.Cell(row, 4).Value = arrivalFlightNumber;
        sheet.Cell(row, 6).Value = choices.OperationType;
        sheet.Cell(row, 7).Value = choices.AircraftType ?? string.Empty;
        sheet.Cell(row, 8).Value = new DateTime(2030, 4, 2);
        sheet.Cell(row, 9).Value = TimeSpan.FromHours(10);
        sheet.Cell(row, 10).Value = new DateTime(2030, 4, 2);
        sheet.Cell(row, 11).Value = TimeSpan.FromHours(12);
        sheet.Cell(row, 12).Value = choices.Service;
    }

    private static byte[] SaveWorkbook(XLWorkbook workbook)
    {
        using var stream = new MemoryStream();
        workbook.SaveAs(stream);
        return stream.ToArray();
    }

    private static async Task<HttpResponseMessage> UploadImportWorkbookAsync(HttpClient client, byte[] bytes, string path = ImportPath,
        IReadOnlyDictionary<string, string>? fields = null)
    {
        using var form = new MultipartFormDataContent();
        using var file = new ByteArrayContent(bytes);
        file.Headers.ContentType = new MediaTypeHeaderValue(WorkbookMediaType);
        form.Add(file, "file", "flights.xlsx");
        if (fields is not null)
        {
            foreach (var (name, value) in fields)
                form.Add(new StringContent(value), name);
        }
        return await client.PostAsync(path, form);
    }

    private static async Task<ImportResult> ReadImportResultAsync(HttpResponseMessage response, HttpStatusCode expectedStatus)
    {
        response.StatusCode.ShouldBe(expectedStatus, await response.Content.ReadAsStringAsync());
        return (await response.Content.ReadFromJsonAsync<ImportResult>())!;
    }

    private static async Task<ImportPreview> ReadPreviewAsync(HttpResponseMessage response)
    {
        response.StatusCode.ShouldBe(HttpStatusCode.OK, await response.Content.ReadAsStringAsync());
        return (await response.Content.ReadFromJsonAsync<ImportPreview>())!;
    }

    private static async Task<ReadyImport> ReadReadyImportAsync(HttpResponseMessage response)
    {
        response.StatusCode.ShouldBe(HttpStatusCode.OK, await response.Content.ReadAsStringAsync());
        return (await response.Content.ReadFromJsonAsync<ReadyImport>())!;
    }

    private static async Task<List<FlightListItemDto>> ImportedFlightsAsync(HttpClient client, Guid customerId)
    {
        var page = await client.GetFromJsonAsync<PagedList<FlightListItemDto>>($"{Base}/flights?customerId={customerId}");
        return page!.Items;
    }

    private sealed record ImportOption(Guid Id, string Name, string? IataCode);
    private sealed record ImportChoices(string Station, string Customer, string Service, string OperationType, string? AircraftType = null);
    private sealed record ImportResult(int CreatedCount, IReadOnlyList<ImportIssue> Issues, string? ArrivalWarningConfirmation);
    private sealed record ImportIssue(int Row, string? Column, string Code, string Message,
        Guid? ExistingFlightId, string? ExistingFlightNumber);
    private sealed record ImportPreview(IReadOnlyList<ImportPreviewRow> Rows, string? ReadyToken, string? ArrivalWarningConfirmation);
    private sealed record ImportPreviewRow(int Row, string? Station, string? CustomerCode, string? ArrivalFlightNumber,
        string? DepartureFlightNumber, IReadOnlyList<string> Services, IReadOnlyList<ImportIssue> Issues);
    private sealed record ReadyImport(int CreatedCount, IReadOnlyList<int> ImportedRows, IReadOnlyList<ImportIssue> Issues,
        string? FailedToken, string? ArrivalWarningConfirmation);
}
