using System.Net;
using System.Net.Http.Json;
using System.Text;
using MasterData.Contracts.Readers;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using MigraDoc.DocumentObjectModel;
using MigraDoc.DocumentObjectModel.Visitors;
using Operations.Api.Exports;
using Operations.Application.Contracts;
using Operations.Application.Features.Flights;
using Operations.Infrastructure.Persistence;
using PdfSharp.Pdf.IO;
using Shouldly;

namespace Operations.IntegrationTests;

public sealed partial class FlightVisibilityScopeTests
{
    [Fact]
    public async Task Work_order_print_uses_portal_and_mobile_read_scopes_before_and_after_work_is_recorded()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var viewer = await CreateStaffLoginAsync(admin, refs, ["operations.flights.view"]);
        var operatorAccount = await CreateStaffLoginAsync(admin, refs, PortalOperatorPermissions);
        using var viewerClient = viewer.Client;
        using var operatorClient = operatorAccount.Client;
        var arrivalTime = DateTimeOffset.UtcNow.AddHours(-2);
        var flight = await SchedulePortalFlightAtAsync(admin, refs, "8799", arrivalTime, [viewer.StaffId, operatorAccount.StaffId]);
        var otherFlight = await SchedulePortalFlightAtAsync(admin, refs, "8798", arrivalTime.AddHours(1), [operatorAccount.StaffId]);
        var outsideWindow = await SchedulePortalFlightAtAsync(admin, refs, "8797", arrivalTime.AddHours(25), [viewer.StaffId]);
        var discoveryOutsideWindow = await SchedulePortalFlightAtAsync(admin, refs, "8796", arrivalTime.AddHours(26), []);
        var path = $"{Base}/flights/{flight}/operations/print";
        var mobilePath = $"{Base}/flights/mobile/{flight}/print";

        await AssertWorkOrderPdfAsync(viewerClient, path, "8799", expectedMinPages: 1);
        await AssertWorkOrderPdfAsync(viewerClient, mobilePath, "8799", expectedMinPages: 1);
        await AssertWorkOrderPdfAsync(viewerClient, $"{Base}/flights/{otherFlight}/operations/print", "8798", expectedMinPages: 1);
        await AssertWorkOrderPdfAsync(viewerClient, $"{Base}/flights/mobile/{otherFlight}/print", "8798", expectedMinPages: 1);
        await AssertWorkOrderPdfAsync(viewerClient, $"{Base}/flights/{outsideWindow}/operations/print", "8797", expectedMinPages: 1);
        using var hidden = await viewerClient.GetAsync($"{Base}/flights/{discoveryOutsideWindow}/operations/print");
        hidden.StatusCode.ShouldBe(HttpStatusCode.NotFound);
        using var notYetVisible = await viewerClient.GetAsync($"{Base}/flights/mobile/{outsideWindow}/print");
        notYetVisible.StatusCode.ShouldBe(HttpStatusCode.NotFound);
        using var missingStaffLink = await admin.GetAsync(mobilePath);
        missingStaffLink.StatusCode.ShouldBe(HttpStatusCode.Forbidden);

        var detail = await PortalOperationsDetailAsync(operatorClient, flight);
        var aircraft = await OperationsBatchAircraftAsync(admin);
        var arrival = new SaveFlightArrivalRequest(arrivalTime, aircraft, "HZ-PRINT", "PRINT-REF", "Arrival on stand");
        var normalWork = OperationsBatchClosedService(refs.ServiceId, operatorAccount.StaffId,
            arrivalTime.AddMinutes(5), arrivalTime.AddMinutes(20));
        var departureTime = arrivalTime.AddMinutes(45);
        using var saved = await WritePortalOperationsAsync(operatorClient, flight, HttpMethod.Put, "batch",
            OperationsBatchInput(arrival, new SaveFlightDepartureRequest(departureTime, ServicePng(), departureTime, "Departure complete"),
                [new(Guid.NewGuid(), normalWork)]), detail.RowVersion);
        saved.StatusCode.ShouldBe(HttpStatusCode.OK, await saved.Content.ReadAsStringAsync());
        var savedDetail = (await saved.Content.ReadFromJsonAsync<FlightDetailDto>())!;
        var returnArrival = departureTime.AddMinutes(9);
        var returnWork = OperationsBatchClosedService(refs.ServiceId, operatorAccount.StaffId,
            returnArrival.AddMinutes(5), returnArrival.AddMinutes(20));
        var returnInput = new SaveFlightReturnToRampRequest(
            new(returnArrival, "Returned to stand"),
            new(returnArrival.AddMinutes(30), "Released from stand"),
            [new(Guid.NewGuid(), returnWork)], []);
        using var returned = await WritePortalOperationsAsync(operatorClient, flight, HttpMethod.Put,
            $"returns-to-ramp/{Guid.NewGuid()}", returnInput, savedDetail.RowVersion);
        returned.StatusCode.ShouldBe(HttpStatusCode.OK, await returned.Content.ReadAsStringAsync());
        var afterReturn = (await returned.Content.ReadFromJsonAsync<FlightDetailDto>())!;
        afterReturn.WorkOrderNumber.ShouldBeNull();
        await AssertWorkOrderPdfAsync(viewerClient, path, "8799", expectedMinPages: 2);
        await AssertWorkOrderPdfAsync(viewerClient, mobilePath, "8799", expectedMinPages: 2);
        (await PortalOperationsDetailAsync(operatorClient, flight)).RowVersion.ShouldBe(afterReturn.RowVersion);

        await AssertCustomerCopyAsync(flight, refs.ManpowerTypeId, operatorAccount.StaffId, afterReturn.AssignedEmployees);
    }

    private async Task AssertCustomerCopyAsync(Guid flight, Guid manpowerTypeId, Guid performerId, IReadOnlyList<AssignedEmployeeDto> employees)
    {
        await using var scope = factory.Services.CreateAsyncScope();
        var db = scope.ServiceProvider.GetRequiredService<OperationsDbContext>();
        var savedFlight = await db.Flights.AsNoTracking().AsSplitQuery()
            .Include(f => f.PlannedServices).Include(f => f.AssignedEmployees)
            .Include(f => f.ArrivalSubmissions).Include(f => f.DepartureSubmissions).Include(f => f.ReturnToRamps)
            .Include(f => f.ServiceRecords).ThenInclude(service => service.Performers)
            .SingleAsync(f => f.Id == flight);
        var source = scope.ServiceProvider.GetRequiredService<FlightWorkOrderPrintSource>();
        var print = (await source.BuildAsync(savedFlight, CancellationToken.None)).Value;
        var masterData = scope.ServiceProvider.GetRequiredService<IMasterDataReader>();
        var type = (await masterData.GetManpowerTypeAsync(manpowerTypeId, CancellationToken.None)).ShouldNotBeNull();
        var performer = employees.Single(employee => employee.StaffMemberId == performerId);
        var ramp = print.ReturnToRamps.ShouldHaveSingleItem();
        foreach (var work in new[] { print.WorkOrder, ramp })
        {
            var service = work.ServiceLines.ShouldHaveSingleItem();
            service.Duration.ShouldBe(TimeSpan.FromMinutes(15));
            service.PerformedBy.ShouldHaveSingleItem().ShouldBe(
                new WorkOrderPrintPerformerDto(performer.FullName, type.Name, TimeSpan.FromMinutes(5)));
        }
        ramp.ArrivalRemarks.ShouldBe("Returned to stand");
        ramp.DepartureRemarks.ShouldBe("Released from stand");
        var text = WorkOrderPrintDocumentFactory.BuildDocument(print)
            .GetElementsRecursively<Paragraph>(includeHeaderFooter: true).GetText();
        text.ShouldContain(performer.FullName);
        foreach (var employee in employees)
        {
            if (employee.StaffMemberId != performerId)
                text.ShouldNotContain(employee.FullName);
            text.ShouldNotContain(employee.EmployeeId);
        }
    }

    private static async Task AssertWorkOrderPdfAsync(HttpClient client, string path, string flightNumber, int expectedMinPages)
    {
        using var response = await client.GetAsync(path);
        response.StatusCode.ShouldBe(HttpStatusCode.OK);
        response.Content.Headers.ContentType?.MediaType.ShouldBe("application/pdf");
        response.Content.Headers.ContentDisposition?.DispositionType.ShouldBe("inline");
        response.Content.Headers.ContentDisposition?.FileNameStar.ShouldEndWith($"-{flightNumber}.pdf");
        response.Headers.CacheControl?.Private.ShouldBeTrue();
        response.Headers.CacheControl?.NoStore.ShouldBeTrue();
        var content = await response.Content.ReadAsByteArrayAsync();
        Encoding.ASCII.GetString(content, 0, 5).ShouldBe("%PDF-");
        using var file = PdfReader.Open(new MemoryStream(content));
        file.Info.Title.ShouldContain(flightNumber);
        file.PageCount.ShouldBeGreaterThanOrEqualTo(expectedMinPages);
    }
}
