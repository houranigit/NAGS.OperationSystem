using System.Net;
using System.Net.Http.Json;
using ClosedXML.Excel;
using MasterData.Contracts.Seeding;
using Operations.Application.Contracts;
using PdfSharp.Pdf.IO;
using Shouldly;

namespace Operations.IntegrationTests;

public sealed partial class FlightVisibilityScopeTests
{
    [Fact]
    public async Task Flight_exports_preserve_filters_sort_and_visibility_across_all_pages()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var exporter = await CreateStaffLoginAsync(admin, refs, [.. RegularStaffPermissions, "operations.flights.export"]);
        var noExport = await CreateStaffLoginAsync(admin, refs, DispatcherPermissions);
        using var exportClient = exporter.Client;
        using var noExportClient = noExport.Client;

        await ScheduleFlightAsync(admin, refs.StationId, refs, "9301");
        await ScheduleFlightAsync(admin, refs.StationId, refs, "9302", arrivalHours: 3);
        await ScheduleFlightAsync(admin, refs.StationId, refs, "9303", perLanding: true, arrivalHours: 4);
        await ScheduleFlightAsync(admin, await CreateStationAsync(admin, refs.CountryId), refs, "9304");
        await SchedulePortalFlightAtAsync(admin, refs, "9305", DateTimeOffset.UtcNow.AddHours(13), []);

        var query = $"customerId={refs.CustomerId}&search=930&flightType=Scheduled&status=Scheduled&sort=flightNumber%20desc&page=1&pageSize=1";
        var page = await exportClient.GetFromJsonAsync<PagedList<FlightListItemDto>>($"{Base}/flights?{query}");
        page!.TotalCount.ShouldBe(2);
        var discovered = page.Items.ShouldHaveSingleItem();
        discovered.FlightNumber.ShouldBe("9302");
        discovered.IsDiscoveryOnly.ShouldBeTrue();

        using var denied = await noExportClient.GetAsync($"{Base}/flights/export?format=csv&{query}");
        denied.StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        using var csv = await exportClient.GetAsync($"{Base}/flights/export?format=csv&{query}");
        csv.StatusCode.ShouldBe(HttpStatusCode.OK);
        csv.Content.Headers.ContentType!.MediaType.ShouldBe("text/csv");
        csv.Content.Headers.ContentDisposition!.FileNameStar!.ShouldStartWith("flights-report-");
        var lines = (await csv.Content.ReadAsStringAsync()).Split('\n', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries);
        lines[0].ShouldContain("WO#,Flight#,WO Flight#,STA,STD");
        lines.Skip(1).Select(line => line.Split(',')[2].Trim('"')).ShouldBe(["9302", "9301"]);

        using var xlsx = await exportClient.GetAsync($"{Base}/flights/export?format=xlsx&{query}");
        xlsx.StatusCode.ShouldBe(HttpStatusCode.OK);
        xlsx.Content.Headers.ContentType!.MediaType.ShouldBe("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet");
        using var workbook = new XLWorkbook(new MemoryStream(await xlsx.Content.ReadAsByteArrayAsync()));
        var flightSheet = workbook.Worksheet("Flights");
        flightSheet.Cell(5, 3).GetString().ShouldBe("Flight#");
        flightSheet.Cell(6, 3).GetString().ShouldBe("9302");
        flightSheet.Cell(7, 3).GetString().ShouldBe("9301");

        using var pdf = await exportClient.GetAsync($"{Base}/flights/export?format=pdf&{query}");
        pdf.StatusCode.ShouldBe(HttpStatusCode.OK);
        pdf.Content.Headers.ContentType!.MediaType.ShouldBe("application/pdf");
        pdf.Content.Headers.ContentDisposition!.FileNameStar!.ShouldStartWith("flights-report-");
        using var report = PdfReader.Open(new MemoryStream(await pdf.Content.ReadAsByteArrayAsync()), PdfDocumentOpenMode.Import);
        report.PageCount.ShouldBe(2); // Dashboard plus both matching flights.

        var empty = await exportClient.GetByteArrayAsync($"{Base}/flights/export?format=pdf&customerId={refs.CustomerId}&status=Canceled");
        using var noMatches = PdfReader.Open(new MemoryStream(empty), PdfDocumentOpenMode.Import);
        noMatches.PageCount.ShouldBe(1);

        using var invalid = await exportClient.GetAsync($"{Base}/flights/export?format=csv&report=billing&{query}");
        invalid.StatusCode.ShouldBe(HttpStatusCode.BadRequest);
    }

    [Fact]
    public async Task Flight_export_keeps_separate_usages_of_the_same_material_on_a_flight_and_a_task()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var actor = await CreateStaffLoginAsync(admin, refs, PortalOperatorPermissions);
        using var client = actor.Client;
        var arrival = DateTimeOffset.UtcNow.AddHours(-1);
        var id = await SchedulePortalFlightAtAsync(admin, refs, "9306", arrival, [actor.StaffId]);
        var flight = await PortalOperationsDetailAsync(client, id);
        var taskId = Guid.NewGuid();
        var material = new SaveFlightTaskResourceRequest(Guid.NewGuid(), WellKnownMasterDataIds.UnknownMaterial, 2.5m, Notes: "Stock");
        var task = OperationsBatchClosedTask(actor.StaffId, arrival.AddMinutes(5), arrival.AddMinutes(25)) with
        {
            Materials = [material with { Id = Guid.NewGuid(), Quantity = 3m }]
        };
        var input = new SaveFlightOperationsBatchRequest(
            Arrival: new(arrival, await OperationsBatchAircraftAsync(admin), "HZ-EXPORT", null, null),
            TaskChanges: [new(taskId, task)], Materials: [material]);
        using var saved = await WritePortalOperationsAsync(client, id, HttpMethod.Put, "batch", input, flight.RowVersion);
        saved.StatusCode.ShouldBe(HttpStatusCode.OK);

        var bytes = await admin.GetByteArrayAsync($"{Base}/flights/export?format=xlsx&workOrdersOnly=true&customerId={refs.CustomerId}");
        using var workbook = new XLWorkbook(new MemoryStream(bytes));
        var rows = workbook.Worksheet("Flight Breakdown").RowsUsed().Where(row => row.Cell(29).GetString() == "Material").ToArray();
        rows.Length.ShouldBe(2);
        rows.Single(row => row.Cell(43).IsEmpty()).Cell(36).GetValue<decimal>().ShouldBe(2.5m);
        rows.Single(row => row.Cell(43).GetString() == taskId.ToString()).Cell(36).GetValue<decimal>().ShouldBe(3m);

        var pdf = await admin.GetByteArrayAsync($"{Base}/flights/export?format=pdf&workOrdersOnly=true&customerId={refs.CustomerId}");
        using var orders = PdfReader.Open(new MemoryStream(pdf), PdfDocumentOpenMode.Import);
        orders.PageCount.ShouldBe(1); // The Work Orders register retains its original layout.
    }

    [Fact]
    public async Task Flight_billing_export_bands_performed_services_by_flight_occurrence()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var operatorAccount = await CreateStaffLoginAsync(admin, refs, PortalOperatorPermissions);
        using var operatorClient = operatorAccount.Client;
        var arrival = DateTimeOffset.UtcNow.AddHours(-2);
        var aircraft = await OperationsBatchAircraftAsync(admin);
        foreach (var scheduledArrival in new[] { arrival, arrival.AddDays(-1) })
        {
            var id = await SchedulePortalFlightAtAsync(admin, refs, "9305", scheduledArrival, [operatorAccount.StaffId]);
            var flight = await PortalOperationsDetailAsync(operatorClient, id);
            var service = OperationsBatchClosedService(refs.ServiceId, operatorAccount.StaffId,
                scheduledArrival.AddMinutes(5), scheduledArrival.AddMinutes(25));
            using var saved = await WritePortalOperationsAsync(operatorClient, id, HttpMethod.Put, "batch",
                OperationsBatchInput(new(scheduledArrival, aircraft, "HZ-EXPORT", null, null),
                    new(scheduledArrival.AddHours(1), null, null, null), [new(Guid.NewGuid(), service)]), flight.RowVersion);
            saved.StatusCode.ShouldBe(HttpStatusCode.OK);
        }

        var scratch = AdHocDetails(refs);
        using var createScratch = await admin.PutAsJsonAsync($"{Base}/flights/adhoc/{Guid.NewGuid()}",
            new CreatePortalAdHocFlightRequest(refs.StationId, refs.CustomerId, scratch.CustomerCode, scratch.ArrivalFlightNumber, scratch.DepartureFlightNumber,
                scratch.ScheduledArrivalUtc, scratch.ScheduledDepartureUtc, AircraftTypeId: refs.AircraftTypeId));
        createScratch.StatusCode.ShouldBe(HttpStatusCode.OK);

        using var billing = await admin.GetAsync(
            $"{Base}/flights/export?format=xlsx&report=billing&workOrdersOnly=true&customerId={refs.CustomerId}");
        billing.StatusCode.ShouldBe(HttpStatusCode.OK);
        billing.Content.Headers.ContentDisposition!.FileNameStar!.ShouldStartWith("billing-report-");
        using var workbook = new XLWorkbook(new MemoryStream(await billing.Content.ReadAsByteArrayAsync()));
        var sheet = workbook.Worksheet("Billing Report");
        sheet.Cell(1, 15).GetString().ShouldBe("Area");
        sheet.Cell(2, 6).GetString().ShouldBe("9305");
        sheet.Cell(2, 15).GetString().ShouldBe("Service");
        sheet.Cell(2, 16).GetString().ShouldStartWith("Marshalling");
        sheet.Cell(4, 6).GetString().ShouldBe("9305");
        sheet.Cell(4, 7).GetDateTime().ShouldNotBe(sheet.Cell(2, 7).GetDateTime());
        sheet.LastRowUsed()!.RowNumber().ShouldBe(5);
        var firstFill = sheet.Cell(2, 1).Style.Fill.BackgroundColor;
        var secondFill = sheet.Cell(4, 1).Style.Fill.BackgroundColor;
        firstFill.ShouldNotBe(secondFill);
        sheet.Range(2, 1, 3, 20).Cells().ShouldAllBe(cell => cell.Style.Fill.BackgroundColor == firstFill);
        sheet.Range(4, 1, 5, 20).Cells().ShouldAllBe(cell => cell.Style.Fill.BackgroundColor == secondFill);
    }
}
