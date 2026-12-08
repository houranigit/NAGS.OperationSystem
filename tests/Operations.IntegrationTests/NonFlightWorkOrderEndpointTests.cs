using System.Net;
using System.Net.Http.Json;
using MasterData.Contracts.Seeding;
using Operations.Application.Contracts;
using Shouldly;

namespace Operations.IntegrationTests;

public sealed partial class FlightVisibilityScopeTests
{
    [Fact]
    public async Task Non_flight_can_be_scheduled_and_submitted_with_only_customer_and_station()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var id = await PostForIdAsync(admin, $"{Base}/flights", new { refs.CustomerId, refs.StationId, IsFlight = false });
        var detail = await PortalOperationsDetailAsync(admin, id);
        detail.IsFlight.ShouldBeFalse();
        detail.FlightNumber.ShouldBeNull();
        detail.ScheduledArrivalUtc.ShouldBeNull();
        detail.ScheduledDepartureUtc.ShouldBeNull();
        detail.OperationTypeId.ShouldBeNull();
        detail.PlannedServices.ShouldBeEmpty();
        detail.AssignedEmployees.ShouldBeEmpty();

        var listUrl = $"{Base}/flights?flightType=NonFlights&customerId={refs.CustomerId}";
        var planned = (await admin.GetFromJsonAsync<PagedList<FlightListItemDto>>(listUrl))!.Items.ShouldHaveSingleItem();
        planned.Id.ShouldBe(id);
        planned.HasWorkOrderRecords.ShouldBeFalse();
        var ordersUrl = listUrl + "&workOrdersOnly=true";
        (await admin.GetFromJsonAsync<PagedList<FlightListItemDto>>(ordersUrl))!.Items.ShouldBeEmpty();

        using var submitted = await WritePortalOperationsAsync(admin, id, HttpMethod.Put, "batch", new SaveFlightOperationsBatchRequest(), detail.RowVersion);
        submitted.StatusCode.ShouldBe(HttpStatusCode.OK);
        var saved = (await submitted.Content.ReadFromJsonAsync<FlightDetailDto>())!;
        saved.RowVersion.ShouldNotBe(detail.RowVersion);
        using var retry = await WritePortalOperationsAsync(admin, id, HttpMethod.Put, "batch", new SaveFlightOperationsBatchRequest(), detail.RowVersion);
        retry.StatusCode.ShouldBe(HttpStatusCode.OK);
        (await retry.Content.ReadFromJsonAsync<FlightDetailDto>())!.RowVersion.ShouldBe(saved.RowVersion);
        (await admin.GetFromJsonAsync<PagedList<FlightListItemDto>>(ordersUrl))!.Items.ShouldHaveSingleItem().Id.ShouldBe(id);
        (await ApprovePortalFlightAsync(admin, id, saved.RowVersion)).WorkOrderNumber.ShouldNotBeNullOrWhiteSpace();
    }

    [Fact]
    public async Task Non_flight_batch_saves_flight_resources_separately_from_task_resources_without_arrival()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var actor = await CreateStaffLoginAsync(admin, refs, ["operations.flights.view", "operations.flights.operate"]);
        using var mobile = actor.Client;
        var id = await PostForIdAsync(admin, $"{Base}/flights", new { refs.CustomerId, refs.StationId, IsFlight = false });
        var initial = await OperationsBatchDetailAsync(mobile, id);
        var task = TaskInput(actor.StaffId);
        var material = new SaveFlightTaskResourceRequest(Guid.NewGuid(), WellKnownMasterDataIds.UnknownMaterial, 2.5m, Notes: "Flight usage");
        var taskMaterial = material with { Id = Guid.NewGuid(), Quantity = 3m, Notes = "Task usage" };
        var input = new SaveFlightOperationsBatchRequest(
            TaskChanges: [new(Guid.NewGuid(), task with { Materials = [taskMaterial] })],
            Tools: [new(Guid.NewGuid(), WellKnownMasterDataIds.UnknownTool, StartUtc: task.StartUtc, Notes: "Flight tool")],
            Materials: [material],
            GeneralSupports: [new(Guid.NewGuid(), WellKnownMasterDataIds.UnknownGeneralSupport, 1m, Notes: "Flight support")]);

        using var submitted = await SendOperationsBatchAsync(mobile, id, input, initial.RowVersion);
        submitted.StatusCode.ShouldBe(HttpStatusCode.OK);
        var persisted = await OperationsBatchDetailAsync(mobile, id);
        persisted.ArrivalSubmissions!.ShouldBeEmpty();
        persisted.Tools!.ShouldHaveSingleItem().Id.ShouldBe(input.Tools!.Single().Id);
        persisted.GeneralSupports!.ShouldHaveSingleItem().Id.ShouldBe(input.GeneralSupports!.Single().Id);
        persisted.Materials!.ShouldHaveSingleItem().Quantity.ShouldBe(2.5m);
        persisted.Tasks!.ShouldHaveSingleItem().Materials.ShouldHaveSingleItem().Quantity.ShouldBe(3m);

        using var stale = await SendOperationsBatchAsync(mobile, id, new SaveFlightOperationsBatchRequest(Materials: []), initial.RowVersion);
        stale.StatusCode.ShouldBe(HttpStatusCode.Conflict);
        using var cleared = await SendOperationsBatchAsync(mobile, id, new SaveFlightOperationsBatchRequest(Materials: []), persisted.RowVersion);
        cleared.StatusCode.ShouldBe(HttpStatusCode.OK);
        var after = await OperationsBatchDetailAsync(mobile, id);
        after.Materials!.ShouldBeEmpty();
        after.Tasks!.ShouldHaveSingleItem().Materials.ShouldHaveSingleItem().Id.ShouldBe(taskMaterial.Id);
        after.Tools!.Count.ShouldBe(1);
        after.GeneralSupports!.Count.ShouldBe(1);
    }
}
