using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using MasterData.Contracts.Seeding;
using Operations.Application.Contracts;
using Shouldly;

namespace Operations.IntegrationTests;

public sealed partial class FlightVisibilityScopeTests
{
    [Fact]
    public async Task Portal_register_adds_search_eligible_regular_flights_before_paging_and_keeps_existing_visibility()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var actor = await CreateStaffLoginAsync(admin, refs, PortalOperatorPermissions);
        using var client = actor.Client;
        var now = DateTimeOffset.UtcNow;
        var otherStation = await CreateStationAsync(admin, refs.CountryId);

        var assigned = await SchedulePortalFlightAtAsync(admin, refs, "8801", now.AddHours(24), [actor.StaffId]);
        var near = await SchedulePortalFlightAtAsync(admin, refs, "8802", now.AddHours(2), []);
        var overdue = await SchedulePortalFlightAtAsync(admin, refs, "8803", now.AddHours(-24), []);
        var perLanding = await ScheduleFlightAsync(admin, refs.StationId, refs, "8804", perLanding: true, arrivalHours: 3);
        var scratch = Guid.NewGuid();
        var scratchInput = AdHocDetails(refs.CustomerId) with { ArrivalFlightNumber = "8805" };
        using (var create = await CreateMobileAdHocAsync(client, scratch, scratchInput))
            create.StatusCode.ShouldBe(HttpStatusCode.OK);
        var tooEarly = await SchedulePortalFlightAtAsync(admin, refs, "8806", now.AddHours(14), []);
        var expired = await SchedulePortalFlightAtAsync(admin, refs, "8807", now.AddHours(-25), []);
        var expiredDetail = await PortalOperationsDetailAsync(admin, expired);
        using (var cancel = await WritePortalOperationsAsync(admin, expired, HttpMethod.Put, "cancellation",
            new SaveFlightCancellationRequest(now.AddHours(-24), null), expiredDetail.RowVersion))
            cancel.StatusCode.ShouldBe(HttpStatusCode.OK);
        var elsewhere = await ScheduleFlightAsync(admin, otherStation, refs, "8808");
        var scheduledAdHoc = await PostForIdAsync(admin, $"{Base}/flights", new
        {
            refs.CustomerId, refs.StationId, OperationTypeId = WellKnownMasterDataIds.AdHocOperationType, ArrivalFlightNumber = "8809",
            ScheduledArrivalUtc = scratchInput.ScheduledArrivalUtc!.Value.AddMinutes(45), scratchInput.ScheduledDepartureUtc, refs.AircraftTypeId
        });

        var register = $"{Base}/flights?search=880&sort=flightnumber:asc&pageSize=2";
        var rows = new List<FlightListItemDto>();
        for (var pageNumber = 1; pageNumber <= 3; pageNumber++)
        {
            var page = (await client.GetFromJsonAsync<PagedList<FlightListItemDto>>($"{register}&page={pageNumber}"))!;
            page.TotalCount.ShouldBe(5);
            rows.AddRange(page.Items);
        }
        rows.Select(row => row.Id).ShouldBe([assigned, near, overdue, perLanding, scratch]);
        rows.Where(row => row.IsDiscoveryOnly).Select(row => row.Id).ShouldBe([near, overdue]);
        rows.Where(row => row.IsDiscoveryOnly).ShouldAllBe(row => !row.CanDelete);
        rows.Single(row => row.Id == perLanding).IsPerLanding.ShouldBeTrue();
        rows.Single(row => row.Id == scratch).IsAdHocFlight.ShouldBeTrue();

        var android = (await client.GetFromJsonAsync<MobileFlightPageDto>($"{Base}/flights/mobile/search?browse=true&flightNumber=880"))!;
        android.Items.Select(row => row.Id).ShouldBe([near, overdue]);
        var workOrders = (await client.GetFromJsonAsync<PagedList<FlightListItemDto>>($"{register}&workOrdersOnly=true"))!;
        workOrders.Items.ShouldHaveSingleItem().Id.ShouldBe(scratch);

        var current = await PortalOperationsDetailAsync(client, near);
        foreach (var hidden in new[] { tooEarly, expired, elsewhere, scheduledAdHoc })
        {
            using var read = await client.GetAsync($"{Base}/flights/{hidden}/operations");
            read.StatusCode.ShouldBe(HttpStatusCode.NotFound);
            using var save = await WritePortalOperationsAsync(client, hidden, HttpMethod.Put, "batch", OperationsBatchInput(), current.RowVersion);
            save.StatusCode.ShouldBe(HttpStatusCode.NotFound);
        }
    }

    [Fact]
    public async Task Portal_search_only_flight_allows_full_work_corrections_but_keeps_planning_and_deletion_boundaries()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var author = await CreateStaffLoginAsync(admin, refs, PortalOperatorPermissions);
        var colleague = await CreateStaffLoginAsync(admin, refs,
            [.. PortalOperatorPermissions, "operations.flights.update", "operations.flights.approve", "operations.flights.delete"]);
        using var authorClient = author.Client;
        using var colleagueClient = colleague.Client;
        var now = DateTimeOffset.UtcNow;
        var id = await SchedulePortalFlightAtAsync(admin, refs, "8810", now.AddHours(-2), []);
        var aircraft = await OperationsBatchAircraftAsync(admin);

        var initial = await PortalOperationsDetailAsync(authorClient, id);
        initial.IsUnassignedSearchFlight.ShouldBeTrue();
        initial.CanSaveArrival.ShouldBeTrue();
        initial.CanSaveCancellation.ShouldBeTrue();
        initial.CanAddServices.ShouldBe(true);
        initial.CanAddTasks.ShouldBe(true);
        initial.AssignedEmployees.ShouldBeEmpty();
        var colleagueInitial = await PortalOperationsDetailAsync(colleagueClient, id);
        colleagueInitial.CanApprove.ShouldBeFalse();
        colleagueInitial.CanUnlock.ShouldBeFalse();
        colleagueInitial.CanDelete.ShouldBeFalse();
        (await OperationsBatchDetailAsync(colleagueClient, id)).CanDelete.ShouldBeFalse();

        var path = $"{Base}/flights/{id}";
        using var planningRead = await colleagueClient.GetAsync(path);
        planningRead.StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        using var planningWrite = new HttpRequestMessage(HttpMethod.Put, path)
        {
            Content = JsonContent.Create(new
            {
                initial.CustomerId, initial.StationId, initial.OperationTypeId, initial.AircraftTypeId, initial.ScheduledArrivalUtc,
                ScheduledDepartureUtc = initial.ScheduledDepartureUtc!.Value.AddHours(1), PlannedServiceIds = new[] { refs.ServiceId }
            })
        };
        planningWrite.Headers.TryAddWithoutValidation("If-Match", initial.RowVersion);
        using var planningResponse = await colleagueClient.SendAsync(planningWrite);
        planningResponse.StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        await AssertFlightDeleteStatusAsync(colleagueClient, id, initial.RowVersion, HttpStatusCode.NotFound);
        using var approval = await WritePortalOperationsAsync(colleagueClient, id, HttpMethod.Put, "approval", null, initial.RowVersion);
        approval.StatusCode.ShouldBe(HttpStatusCode.NotFound);
        using var cancellation = await WritePortalOperationsAsync(authorClient, id, HttpMethod.Put, "cancellation",
            new SaveFlightCancellationRequest(now, null), initial.RowVersion);
        cancellation.StatusCode.ShouldBe(HttpStatusCode.OK);
        var canceled = (await cancellation.Content.ReadFromJsonAsync<FlightCancellationSavedDto>())!;
        using var revert = await WritePortalOperationsAsync(authorClient, id, HttpMethod.Delete,
            $"cancellation/{canceled.Submission.Id}", null, canceled.RowVersion);
        revert.StatusCode.ShouldBe(HttpStatusCode.OK);
        var reverted = (await revert.Content.ReadFromJsonAsync<FlightCancellationRevertedDto>())!;
        reverted.CancellationSubmissions.ShouldBeEmpty();

        var serviceId = Guid.NewGuid();
        var taskId = Guid.NewGuid();
        var service = ServiceInput(refs.ServiceId, author.StaffId);
        var task = TaskInput(author.StaffId);
        var firstWork = OperationsBatchInput(new SaveFlightArrivalRequest(now.AddHours(-1), aircraft, "HZ-SEARCH", null, null),
            services: [new(serviceId, service)], tasks: [new(taskId, task)]);
        using var first = await WritePortalOperationsAsync(authorClient, id, HttpMethod.Put, "batch", firstWork, reverted.RowVersion);
        first.StatusCode.ShouldBe(HttpStatusCode.OK, await first.Content.ReadAsStringAsync());
        var saved = (await first.Content.ReadFromJsonAsync<FlightDetailDto>())!;
        saved.ArrivalSubmissions!.ShouldHaveSingleItem().SubmittedByEmployee!.StaffMemberId.ShouldBe(author.StaffId);
        saved.AssignedEmployees.ShouldBeEmpty();

        var orders = (await colleagueClient.GetFromJsonAsync<PagedList<FlightListItemDto>>($"{Base}/flights?workOrdersOnly=true&search=8810"))!;
        var order = orders.Items.ShouldHaveSingleItem();
        order.Id.ShouldBe(id);
        order.IsDiscoveryOnly.ShouldBeTrue();
        order.HasWorkOrderRecords.ShouldBeTrue();
        order.CanDelete.ShouldBeFalse();
        var editor = await PortalOperationsDetailAsync(colleagueClient, id);
        editor.CanSaveArrival.ShouldBeTrue();
        editor.CanAddServices.ShouldBe(true);
        editor.CanAddTasks.ShouldBe(true);
        var originalService = editor.Services!.ShouldHaveSingleItem();
        var originalTask = editor.Tasks!.ShouldHaveSingleItem();
        originalService.CanEdit.ShouldBeTrue();
        originalService.CanDelete.ShouldBeFalse();
        originalTask.CanEdit.ShouldBeTrue();
        originalTask.CanDelete.ShouldBeFalse();

        using var removeService = await WritePortalOperationsAsync(colleagueClient, id, HttpMethod.Put, "batch",
            OperationsBatchInput(services: [new(serviceId, null)]), editor.RowVersion);
        removeService.StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        (await removeService.Content.ReadFromJsonAsync<JsonElement>()).GetProperty("code").GetString()
            .ShouldBe("Operations.FlightService.DeleteReadOnly");
        using var removeTask = await WritePortalOperationsAsync(colleagueClient, id, HttpMethod.Put, "batch",
            OperationsBatchInput(tasks: [new(taskId, null)]), editor.RowVersion);
        removeTask.StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        (await removeTask.Content.ReadFromJsonAsync<JsonElement>()).GetProperty("code").GetString()
            .ShouldBe("Operations.FlightTask.DeleteReadOnly");
        using var deletion = await WritePortalOperationsAsync(colleagueClient, id, HttpMethod.Delete, "work-order", null, editor.RowVersion);
        deletion.StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        (await PortalOperationsDetailAsync(colleagueClient, id)).RowVersion.ShouldBe(editor.RowVersion);

        var end = DateTimeOffset.UtcNow;
        var closedService = service with { EndUtc = end, Notes = "Edited service", Performers = [service.Performers.Single() with { EndUtc = end }] };
        var closedTask = task with { EndUtc = end, Notes = "Edited task", Performers = [task.Performers.Single() with { EndUtc = end }] };
        var newTaskId = Guid.NewGuid();
        var changes = OperationsBatchInput(firstWork.Arrival! with { Remarks = "Edited arrival" },
            services: [new(serviceId, closedService)], tasks: [new(taskId, closedTask), new(newTaskId, TaskInput(colleague.StaffId))]);
        using var correction = await WritePortalOperationsAsync(colleagueClient, id, HttpMethod.Put, "batch", changes, editor.RowVersion);
        correction.StatusCode.ShouldBe(HttpStatusCode.OK, await correction.Content.ReadAsStringAsync());
        var final = await PortalOperationsDetailAsync(colleagueClient, id);
        var arrival = final.ArrivalSubmissions!.ShouldHaveSingleItem();
        arrival.Remarks.ShouldBe(changes.Arrival!.Remarks);
        arrival.SubmittedByEmployee!.StaffMemberId.ShouldBe(author.StaffId);
        var updatedService = final.Services!.ShouldHaveSingleItem();
        updatedService.Notes.ShouldBe(closedService.Notes);
        updatedService.EndUtc.ShouldBe(end);
        updatedService.CreatedByUserId.ShouldBe(originalService.CreatedByUserId);
        var updatedTask = final.Tasks!.Single(item => item.Id == taskId);
        updatedTask.Notes.ShouldBe(closedTask.Notes);
        updatedTask.EndUtc.ShouldBe(end);
        updatedTask.CreatedByUserId.ShouldBe(originalTask.CreatedByUserId);
        final.Tasks!.Single(item => item.Id == newTaskId).CanDelete.ShouldBeTrue();
        final.AssignedEmployees.ShouldBeEmpty();
    }
}
