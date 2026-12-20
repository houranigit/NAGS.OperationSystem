using System.Net;
using System.Net.Http.Json;
using System.Text;
using System.Text.Json;
using MasterData.Contracts.Seeding;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Operations.Infrastructure.Persistence;
using Operations.Application.Contracts;
using Operations.Domain.Flights;
using Operations.Domain.ValueObjects;
using Shouldly;

namespace Operations.IntegrationTests;

public sealed partial class FlightVisibilityScopeTests
{
    [Fact]
    public async Task Batched_mobile_details_match_individual_reads_and_keep_station_and_visibility_boundaries()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var staff = await CreateStaffLoginAsync(admin, refs, ["operations.flights.view", "operations.flights.operate"]);
        using var client = staff.Client;
        using var anonymous = factory.CreateClient();
        var path = $"{Base}/flights/mobile/details/batch";
        var assigned = await ScheduleFlightAsync(admin, refs.StationId, refs, "8871", [staff.StaffId]);
        var unassigned = await ScheduleFlightAsync(admin, refs.StationId, refs, "8872", arrivalHours: 3);
        var now = DateTimeOffset.UtcNow;
        Flight Seed(string number, Guid station, int hours) => Flight.ScheduleNew(
            new(refs.CustomerId, null, "Batch customer"), new(station, "TST", "Batch station"),
            new(refs.OperationTypeId, "Operation"), FlightNumber.Create(null, number, null).Value,
            ScheduledTime.Create(now.AddHours(hours), now.AddHours(hours + 1)).Value,
            null, [new(refs.ServiceId, "Service")], [], Guid.NewGuid(), now).Value;
        var otherStation = Seed("8873", Guid.NewGuid(), 0);
        var tooEarly = Seed("8874", refs.StationId, 13);
        await using (var scope = factory.Services.CreateAsyncScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<OperationsDbContext>();
            db.Flights.AddRange(otherStation, tooEarly);
            await db.SaveChangesAsync();
        }

        var unknown = Guid.NewGuid();
        var request = new MobileFlightDetailsBatchRequest([assigned, otherStation.Id, tooEarly.Id, unassigned, unknown]);
        using var denied = await admin.PostAsJsonAsync(path, request);
        denied.StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        using var unauthorized = await anonymous.PostAsJsonAsync(path, request);
        unauthorized.StatusCode.ShouldBe(HttpStatusCode.Unauthorized);
        using var tooMany = await client.PostAsJsonAsync(path,
            new MobileFlightDetailsBatchRequest(Enumerable.Range(0, 21).Select(_ => Guid.NewGuid()).ToArray()));
        tooMany.StatusCode.ShouldBe(HttpStatusCode.BadRequest);
        using var response = await client.PostAsJsonAsync(path, request);
        response.StatusCode.ShouldBe(HttpStatusCode.OK);
        var batch = (await response.Content.ReadFromJsonAsync<MobileFlightDetailsBatchDto>())!;
        batch.MissingFlightIds.ShouldBe([otherStation.Id, tooEarly.Id, unknown], ignoreOrder: true);
        batch.Items.Select(item => item.Id).ShouldBe([assigned, unassigned], ignoreOrder: true);
        foreach (var detail in batch.Items)
        {
            var individual = await OperationsBatchDetailAsync(client, detail.Id);
            JsonSerializer.Serialize(detail).ShouldBe(JsonSerializer.Serialize(individual));
            detail.IsUnassignedSearchFlight.ShouldBe(detail.Id == unassigned);
            detail.CanSaveArrival.ShouldBeTrue();
            detail.CanSaveDeparture.ShouldBeTrue();
            detail.CanSaveCancellation.ShouldBeTrue();
            detail.CanAddServices.ShouldBe(true);
            detail.CanAddTasks.ShouldBe(true);
            detail.CanShare.ShouldBeTrue();
        }

        // A planning-only batch can be served from the first query, even with missing IDs.
        using var plannedResponse = await client.PostAsJsonAsync(path,
            new MobileFlightDetailsBatchRequest([unassigned, otherStation.Id, unknown]));
        plannedResponse.StatusCode.ShouldBe(HttpStatusCode.OK);
        var planned = (await plannedResponse.Content.ReadFromJsonAsync<MobileFlightDetailsBatchDto>())!;
        planned.MissingFlightIds.ShouldBe([otherStation.Id, unknown], ignoreOrder: true);
        var plannedDetail = planned.Items.ShouldHaveSingleItem();
        plannedDetail.PlannedServices.ShouldHaveSingleItem().ServiceId.ShouldBe(refs.ServiceId);
        plannedDetail.AllowedServiceIds!.ShouldContain(refs.ServiceId);
        JsonSerializer.Serialize(plannedDetail).ShouldBe(JsonSerializer.Serialize(batch.Items.Single(item => item.Id == unassigned)));

        await SeedWorkArrivalAsync(admin, client, assigned);
        await SeedCompletedPlannedServiceAsync(client, assigned, refs.ServiceId, staff.StaffId);
        using var mixedResponse = await client.PostAsJsonAsync(path, request);
        mixedResponse.StatusCode.ShouldBe(HttpStatusCode.OK);
        var mixed = (await mixedResponse.Content.ReadFromJsonAsync<MobileFlightDetailsBatchDto>())!;
        mixed.MissingFlightIds.ShouldBe(batch.MissingFlightIds, ignoreOrder: true);
        mixed.Items.Select(item => item.Id).ShouldBe([assigned, unassigned], ignoreOrder: true);
        mixed.Items.Single(item => item.Id == assigned).Services!.ShouldHaveSingleItem();
        foreach (var detail in mixed.Items)
        {
            var individual = await OperationsBatchDetailAsync(client, detail.Id);
            JsonSerializer.Serialize(detail).ShouldBe(JsonSerializer.Serialize(individual));
        }
    }

    [Fact]
    public async Task Offline_search_index_pages_never_searched_unassigned_flights_without_granting_assignment_or_history()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync(); var refs = await SetupMasterDataAsync(admin);
        var staff = await CreateStaffLoginAsync(admin, refs, ["operations.flights.view"]);
        using var client = staff.Client;
        var firstId = await ScheduleFlightAsync(admin, refs.StationId, refs, "8881");
        var secondId = await ScheduleFlightAsync(admin, refs.StationId, refs, "8882", arrivalHours: 3);
        var assignedId = await ScheduleFlightAsync(admin, refs.StationId, refs, "8883", [staff.StaffId], arrivalHours: 4);
        await ScheduleFlightAsync(admin, refs.StationId, refs, "8884", perLanding: true, arrivalHours: 5);
        var now = DateTimeOffset.UtcNow;
        Flight Seed(string number, Guid station, bool adHoc = false, int hours = 0) => Flight.ScheduleNew(
            new(refs.CustomerId, null, "Index customer"), new(station, "TST", "Index station"),
            new(adHoc ? WellKnownMasterDataIds.AdHocOperationType : refs.OperationTypeId, "Operation"),
            FlightNumber.Create(null, number, null).Value, ScheduledTime.Create(now.AddHours(hours), now.AddHours(hours + 1)).Value,
            null, [new(refs.ServiceId, "Service")], [], Guid.NewGuid(), now).Value;
        var overdue = Seed("8888", refs.StationId, hours: -14);
        await using (var scope = factory.Services.CreateAsyncScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<OperationsDbContext>();
            db.Flights.AddRange(Seed("8885", refs.StationId, adHoc: true), Seed("8886", Guid.NewGuid()),
                Seed("8887", refs.StationId, hours: 13), overdue);
            await db.SaveChangesAsync();
        }
        var path = $"{Base}/flights/mobile/search/offline";
        var all = (await client.GetFromJsonAsync<MobileFlightPageDto>($"{path}?pageSize=100&stationId={Guid.NewGuid()}&fromUtc=2000-01-01&toUtc=2100-01-01"))!;
        all.Items.Select(item => item.Id).ShouldBe([firstId, secondId, overdue.Id], ignoreOrder: true);
        all.TotalCount.ShouldBe(3); all.StationId.ShouldBe(refs.StationId);
        all.WindowStartUtc.ShouldBe(all.AsOfUtc.AddHours(-12)); all.WindowEndUtc.ShouldBe(all.AsOfUtc.AddHours(12));
        all.Items.ShouldAllBe(item => item.StationId == refs.StationId && !item.IsMyFlight && !item.IsAdHocFlight && !item.IsPerLanding);
        all.Items.ShouldAllBe(item => !string.IsNullOrWhiteSpace(item.StationTimeZoneId) && item.CustomerLogoVersion != null);
        var first = (await client.GetFromJsonAsync<MobileFlightPageDto>($"{path}?pageSize=1"))!;
        var second = (await client.GetFromJsonAsync<MobileFlightPageDto>($"{path}?page=2&pageSize=1"))!;
        var third = (await client.GetFromJsonAsync<MobileFlightPageDto>($"{path}?page=3&pageSize=1"))!;
        first.HasNextPage.ShouldBeTrue(); second.HasPreviousPage.ShouldBeTrue(); third.HasNextPage.ShouldBeFalse();
        first.Items.Concat(second.Items).Concat(third.Items).Select(item => item.Id).ShouldBe(all.Items.Select(item => item.Id));
        var empty = (await client.GetFromJsonAsync<MobileFlightPageDto>($"{path}?page=4&pageSize=1"))!;
        empty.Items.ShouldBeEmpty(); empty.TotalCount.ShouldBe(3); empty.StationId.ShouldBe(refs.StationId);
        var detail = await OperationsBatchDetailAsync(client, firstId);
        detail.AssignedEmployees.ShouldBeEmpty(); detail.IsUnassignedSearchFlight.ShouldBeTrue();
        detail.CanSaveArrival.ShouldBeFalse(); detail.CanSaveServices.ShouldBeFalse(); detail.CanSaveTasks.ShouldBeFalse();
        (await client.GetFromJsonAsync<MobileFlightPageDto>($"{Base}/flights/mobile?category=MyFlights"))!.Items.ShouldHaveSingleItem().Id.ShouldBe(assignedId);
        (await client.GetFromJsonAsync<MobileFlightPageDto>($"{Base}/flights/mobile/history"))!.Items.ShouldBeEmpty();
        (await client.GetFromJsonAsync<MobileFlightPageDto>($"{Base}/flights/mobile/search"))!.Items.ShouldBeEmpty();
    }

    [Fact]
    public async Task Offline_search_index_requires_view_permission_active_linked_station_and_authenticated_account()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync(); var refs = await SetupMasterDataAsync(admin);
        var permitted = await CreateStaffLoginAsync(admin, refs, ["operations.flights.view"]);
        var forbidden = await CreateStaffLoginAsync(admin, refs, []);
        using var client = permitted.Client; using var noView = forbidden.Client; using var anonymous = factory.CreateClient();
        var path = $"{Base}/flights/mobile/search/offline";
        await ScheduleFlightAsync(admin, refs.StationId, refs, "8889");
        (await anonymous.GetAsync(path)).StatusCode.ShouldBe(HttpStatusCode.Unauthorized);
        (await noView.GetAsync(path)).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        (await admin.GetAsync(path)).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        (await client.GetAsync(path)).StatusCode.ShouldBe(HttpStatusCode.OK);
        var station = await admin.GetFromJsonAsync<JsonElement>($"{MasterDataBase}/stations/{refs.StationId}");
        using var deactivate = new HttpRequestMessage(HttpMethod.Post, $"{MasterDataBase}/stations/{refs.StationId}/deactivate");
        deactivate.Headers.TryAddWithoutValidation("If-Match", station.GetProperty("rowVersion").GetString());
        using var deactivated = await admin.SendAsync(deactivate); deactivated.StatusCode.ShouldBe(HttpStatusCode.NoContent);
        (await client.GetAsync(path)).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
    }

    private async Task<FlightDetailDto> RemoveRecordedFlightAssignmentsAsync(HttpClient client, Guid id)
    {
        await using var scope = factory.Services.CreateAsyncScope();
        var db = scope.ServiceProvider.GetRequiredService<OperationsDbContext>();
        var flight = await db.Flights.Include(item => item.AssignedEmployees).Include(item => item.PlannedServices).SingleAsync(item => item.Id == id);
        flight.ReplaceAssignedEmployees([], DateTimeOffset.UtcNow).IsSuccess.ShouldBeTrue();
        await db.SaveChangesAsync();
        return await OperationsBatchDetailAsync(client, id);
    }

    [Fact]
    public async Task Per_landing_station_colleagues_fully_correct_and_delete_work_without_assignments_and_history_retains_both_accounts()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync(); var refs = await SetupMasterDataAsync(admin);
        var author = await CreateStaffLoginAsync(admin, refs, ["operations.flights.view", "operations.flights.operate"]);
        var colleague = await CreateStaffLoginAsync(admin, refs, ["operations.flights.view", "operations.flights.operate"]);
        using var owner = author.Client; using var client = colleague.Client;
        var id = await ScheduleFlightAsync(admin, refs.StationId, refs, "8893", perLanding: true);
        await SeedWorkArrivalAsync(admin, owner, id);
        var serviceId = Guid.NewGuid(); var taskId = Guid.NewGuid();
        var service = ServiceInput(refs.ServiceId, author.StaffId); var task = TaskInput(author.StaffId);
        var initial = await OperationsBatchDetailAsync(owner, id);
        using (var seed = await SendOperationsBatchAsync(owner, id, new(ServiceChanges: [new(serviceId, service)], TaskChanges: [new(taskId, task)]), initial.RowVersion))
            seed.StatusCode.ShouldBe(HttpStatusCode.OK);
        var before = await OperationsBatchDetailAsync(client, id);
        before.AssignedEmployees.ShouldBeEmpty(); before.IsPerLanding.ShouldBeTrue(); before.IsUnassignedSearchFlight.ShouldBeFalse();
        before.CanAddServices.ShouldBe(true); before.CanAddTasks.ShouldBe(true);
        var savedService = before.Services.ShouldNotBeNull().ShouldHaveSingleItem();
        savedService.CanEdit.ShouldBeTrue();
        savedService.CanDelete.ShouldBeTrue();
        savedService.CanChangeService.ShouldBeTrue();
        var savedTask = before.Tasks.ShouldNotBeNull().ShouldHaveSingleItem();
        savedTask.CanEdit.ShouldBeTrue();
        savedTask.CanDelete.ShouldBeTrue();
        using var update = await SendOperationsBatchAsync(client, id, new(ServiceChanges: [new(serviceId, service with { Notes = "Station correction" })],
            TaskChanges: [new(taskId, task with { Notes = "Station task correction" })]), before.RowVersion);
        update.StatusCode.ShouldBe(HttpStatusCode.OK);
        var corrected = (await update.Content.ReadFromJsonAsync<FlightDetailDto>())!;
        corrected.AssignedEmployees.ShouldBeEmpty(); corrected.Services!.Single().Notes.ShouldBe("Station correction");
        using var deleted = await SendOperationsBatchAsync(client, id, new(ServiceChanges: [new(serviceId, null)], TaskChanges: [new(taskId, null)]), corrected.RowVersion);
        deleted.StatusCode.ShouldBe(HttpStatusCode.OK);
        foreach (var actorClient in new[] { owner, client })
            (await actorClient.GetFromJsonAsync<MobileFlightPageDto>($"{Base}/flights/mobile/history"))!.Items.ShouldHaveSingleItem().Id.ShouldBe(id);
        (await OperationsBatchDetailAsync(client, id)).AssignedEmployees.ShouldBeEmpty();
    }

    [Fact]
    public async Task Exact_search_reads_unassigned_regular_flights_without_feed_or_view_history_membership()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync(); var refs = await SetupMasterDataAsync(admin);
        var staff = await CreateStaffLoginAsync(admin, refs, ["operations.flights.view", "operations.flights.operate"]);
        using var client = staff.Client;
        var id = await ScheduleFlightAsync(admin, refs.StationId, refs, "8890");
        await ScheduleFlightAsync(admin, refs.StationId, refs, "8890", perLanding: true, arrivalHours: 3);
        var detail = await OperationsBatchDetailAsync(client, id);
        detail.IsUnassignedSearchFlight.ShouldBeTrue(); detail.CanAddServices.ShouldBe(true); detail.CanAddTasks.ShouldBe(true);
        var flightNumber = detail.FlightNumber.ShouldNotBeNull().ToLowerInvariant();
        var exact = await client.GetFromJsonAsync<MobileFlightPageDto>($"{Base}/flights/mobile/search?flightNumber={Uri.EscapeDataString(" " + flightNumber + " ")}");
        exact!.Items.ShouldHaveSingleItem().Id.ShouldBe(id);
        (await client.GetFromJsonAsync<MobileFlightPageDto>($"{Base}/flights/mobile/search?flightNumber=889"))!.Items.ShouldBeEmpty();
        (await client.GetFromJsonAsync<MobileFlightPageDto>($"{Base}/flights/mobile?category=MyFlights"))!.Items.ShouldBeEmpty();
        (await client.GetFromJsonAsync<MobileFlightPageDto>($"{Base}/flights/mobile/history"))!.Items.ShouldBeEmpty();
        (await client.GetFromJsonAsync<MobileFlightPageDto>($"{Base}/flights/mobile/search"))!.Items.ShouldBeEmpty();
    }

    [Fact]
    public async Task Mobile_browse_lists_eligible_regular_flights_and_filters_by_a_literal_number_fragment()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var staff = await CreateStaffLoginAsync(admin, refs, RegularStaffPermissions);
        using var client = staff.Client;
        var path = $"{Base}/flights/mobile/search";
        var now = DateTimeOffset.UtcNow;
        var otherStation = await CreateStationAsync(admin, refs.CountryId);
        var employee = new StaffMemberSnapshot(staff.StaffId, "Search employee", "SEARCH");
        var assigned = Seed("205", now.AddHours(2), refs.StationId, assigned: true, departure: "0008");
        var unmatched = Seed("305", now.AddHours(-1), refs.StationId);
        var overdue = Seed("217", now.AddHours(-14), refs.StationId);
        await using (var scope = factory.Services.CreateAsyncScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<OperationsDbContext>();
            db.Flights.AddRange(assigned, unmatched, overdue, Seed("223", now, otherStation),
                Seed("224", now.AddHours(13), refs.StationId), Seed("225", now, refs.StationId, perLanding: true),
                Seed("226", now, refs.StationId, adHoc: true));
            await db.SaveChangesAsync();
        }

        using var unlinked = await admin.GetAsync($"{path}?browse=true");
        unlinked.StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        var first = await SearchAsync("?browse=true&pageSize=1");
        first.SearchBrowse.ShouldBeTrue();
        first.TotalCount.ShouldBe(3);
        first.Items.ShouldHaveSingleItem().Id.ShouldBe(assigned.Id);
        first.Items[0].IsMyFlight.ShouldBeTrue();
        var next = await SearchAsync("?browse=true&pageSize=1&page=2");
        next.Items.ShouldHaveSingleItem().Id.ShouldBe(unmatched.Id);
        var rest = await SearchAsync("?browse=true&pageSize=1&page=3");
        rest.Items.ShouldHaveSingleItem().Id.ShouldBe(overdue.Id);

        var matches = await SearchAsync("?browse=true&flightNumber=%20j2%20");
        matches.SearchBrowse.ShouldBeTrue();
        matches.Items.Select(item => item.Id).ShouldBe([assigned.Id, overdue.Id]);
        var noMatches = await SearchAsync("?browse=true&flightNumber=j_");
        noMatches.Items.ShouldBeEmpty();
        noMatches.SearchBrowse.ShouldBeTrue();
        var legacy = await SearchAsync("?flightNumber=rj205");
        legacy.Items.ShouldHaveSingleItem().Id.ShouldBe(assigned.Id);
        legacy.SearchBrowse.ShouldBeFalse();
        legacy.Items[0].FlightNumber.ShouldBe("RJ 205/0008");
        foreach (var search in new[] { "0008", "RJ0008", "RJ-205", "RJ 205/0008" })
            (await SearchAsync($"?flightNumber={Uri.EscapeDataString(search)}")).Items.ShouldHaveSingleItem().Id.ShouldBe(assigned.Id);
        (await SearchAsync("?flightNumber=j2")).Items.ShouldBeEmpty();
        (await SearchAsync("?browse=false")).Items.ShouldBeEmpty();
        (await SearchAsync("/offline")).Items.Select(item => item.Id).ShouldBe([unmatched.Id, overdue.Id]);
        var myFlights = (await client.GetFromJsonAsync<MobileFlightPageDto>($"{Base}/flights/mobile?category=MyFlights"))!;
        myFlights.Items.ShouldHaveSingleItem().Id.ShouldBe(assigned.Id);

        async Task<MobileFlightPageDto> SearchAsync(string suffix) =>
            (await client.GetFromJsonAsync<MobileFlightPageDto>(path + suffix))!;

        Flight Seed(string localNumber, DateTimeOffset sta, Guid stationId, bool assigned = false,
            bool perLanding = false, bool adHoc = false, string? departure = null) =>
            Flight.ScheduleNew(new(refs.CustomerId, "RJ", "Search customer"), new(stationId, "TST", "Search station"),
                new(adHoc ? WellKnownMasterDataIds.AdHocOperationType : refs.OperationTypeId, "Operation"),
                FlightNumber.Create("RJ", localNumber, departure).Value, ScheduledTime.Create(sta, sta.AddHours(1)).Value,
                null, [new(perLanding ? WellKnownMasterDataIds.AircraftPerLandingService : refs.ServiceId, "Service")],
                assigned ? [employee] : [], Guid.NewGuid(), now).Value;
    }

    [Fact]
    public async Task Unassigned_combined_save_keeps_account_history_and_allows_later_additions_across_clients()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync(); var refs = await SetupMasterDataAsync(admin);
        var staff = await CreateStaffLoginAsync(admin, refs, ["operations.flights.view", "operations.flights.operate"]);
        using var client = staff.Client; var id = await ScheduleFlightAsync(admin, refs.StationId, refs, "8891");
        var aircraft = await OperationsBatchAircraftAsync(admin); var now = DateTimeOffset.UtcNow;
        var first = new SaveFlightOperationsBatchRequest(new(now.AddHours(-1), aircraft, "hz-first", null, null),
            ServiceChanges: [new(Guid.NewGuid(), ServiceInput(refs.ServiceId, staff.StaffId))],
            TaskChanges: [new(Guid.NewGuid(), TaskInput(staff.StaffId))]);
        var original = await OperationsBatchDetailAsync(client, id);
        using var response = await SendOperationsBatchAsync(client, id, first, original.RowVersion);
        response.StatusCode.ShouldBe(HttpStatusCode.OK); var saved = (await response.Content.ReadFromJsonAsync<FlightDetailDto>())!;
        saved.AssignedEmployees.ShouldBeEmpty(); saved.CanAddServices.ShouldBe(true); saved.CanAddTasks.ShouldBe(true);
        using var secondDevice = factory.CreateClient(); secondDevice.DefaultRequestHeaders.Authorization = client.DefaultRequestHeaders.Authorization;
        var history = (await secondDevice.GetFromJsonAsync<MobileFlightPageDto>($"{Base}/flights/mobile/history"))!;
        history.Items.ShouldHaveSingleItem().Id.ShouldBe(id); history.Items.Single().LastInteractionAtUtc.ShouldNotBeNull();
        (await secondDevice.GetFromJsonAsync<MobileFlightPageDto>($"{Base}/flights/mobile/search"))!.Items.ShouldHaveSingleItem().Id.ShouldBe(id);
        var beforeReplay = history.Items.Single().LastInteractionAtUtc;
        using var replay = await SendOperationsBatchAsync(client, id, first, original.RowVersion);
        replay.StatusCode.ShouldBe(HttpStatusCode.OK);
        (await client.GetFromJsonAsync<MobileFlightPageDto>($"{Base}/flights/mobile/history"))!.Items.Single().LastInteractionAtUtc.ShouldBe(beforeReplay);
        using var addition = await SendTaskAsync(secondDevice, id, Guid.NewGuid(), TaskInput(staff.StaffId), saved.RowVersion);
        addition.StatusCode.ShouldBe(HttpStatusCode.OK);
        var updated = await OperationsBatchDetailAsync(client, id);
        updated.Tasks!.Count.ShouldBe(2);
        updated.AssignedEmployees.ShouldBeEmpty();
        (await client.GetFromJsonAsync<MobileFlightPageDto>($"{Base}/flights/mobile?category=MyFlights"))!.Items.ShouldBeEmpty();
    }

    [Fact]
    public async Task Search_foreign_work_requires_same_service_allowance_as_assigned_staff_even_for_closure()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync(); var refs = await SetupMasterDataAsync(admin);
        var author = await CreateStaffLoginAsync(admin, refs, ["operations.flights.view", "operations.flights.operate"]);
        var searcher = await CreateStaffLoginAsync(admin, refs, ["operations.flights.view", "operations.flights.operate"]);
        using var owner = author.Client; using var client = searcher.Client;
        var id = await ScheduleFlightAsync(admin, refs.StationId, refs, "8892", [author.StaffId]);
        await SeedWorkArrivalAsync(admin, owner, id);
        var serviceId = Guid.NewGuid(); var taskId = Guid.NewGuid();
        var service = ServiceInput(refs.ServiceId, author.StaffId) with { Attachments = [new(Guid.NewGuid(), (int)AttachmentKind.Document,
            "retained.pdf", "application/pdf", Encoding.ASCII.GetBytes("%PDF-retained"))] };
        var task = TaskInput(author.StaffId);
        var initial = await OperationsBatchDetailAsync(owner, id);
        using (var seed = await SendOperationsBatchAsync(owner, id, new(ServiceChanges: [new(serviceId, service)], TaskChanges: [new(taskId, task)]), initial.RowVersion))
            seed.StatusCode.ShouldBe(HttpStatusCode.OK);
        var manpower = (await admin.GetFromJsonAsync<ConcurrencyDetail>($"{MasterDataBase}/manpower-types/{refs.ManpowerTypeId}"))!;
        using (var allowanceRequest = new HttpRequestMessage(HttpMethod.Put, $"{MasterDataBase}/manpower-types/{refs.ManpowerTypeId}/service-allowances") { Content = JsonContent.Create(new { serviceIds = Array.Empty<Guid>() }) })
        {
            allowanceRequest.Headers.TryAddWithoutValidation("If-Match", manpower.RowVersion);
            using var changed = await admin.SendAsync(allowanceRequest); changed.StatusCode.ShouldBe(HttpStatusCode.NoContent);
        }
        var before = await OperationsBatchSnapshotAsync(client, id); var detail = before.Detail;
        detail.Services!.Single().CanCloseOnly.ShouldBeFalse();
        detail.Services!.Single().CanEdit.ShouldBeFalse();
        detail.Services!.Single().CanSetEnd.ShouldBeFalse();
        detail.Tasks!.Single().CanEdit.ShouldBeTrue();
        // Removing the allowance for this service leaves the shared Unknown service available.
        detail.AllowedServiceIds!.ShouldNotContain(refs.ServiceId);
        using var batchResponse = await client.PostAsJsonAsync($"{Base}/flights/mobile/details/batch",
            new MobileFlightDetailsBatchRequest([id]));
        batchResponse.StatusCode.ShouldBe(HttpStatusCode.OK);
        var batch = (await batchResponse.Content.ReadFromJsonAsync<MobileFlightDetailsBatchDto>())!;
        JsonSerializer.Serialize(batch.Items.ShouldHaveSingleItem()).ShouldBe(JsonSerializer.Serialize(detail));
        detail.CanAddServices.ShouldBe((await OperationsBatchDetailAsync(owner, id)).CanAddServices);
        detail.CanAddTasks.ShouldBe(true);
        detail.CanSaveArrival.ShouldBeTrue();
        var end = DateTimeOffset.UtcNow;
        var closed = service with { EndUtc = end, Attachments = null,
            Performers = service.Performers.Select(item => item with { EndUtc = end }).ToArray() };
        foreach (var operatorClient in new[] { owner, client })
        {
            using var denied = await SendServiceAsync(operatorClient, id, serviceId, closed, detail.RowVersion);
            denied.StatusCode.ShouldBe(HttpStatusCode.BadRequest);
            (await denied.Content.ReadFromJsonAsync<JsonElement>()).GetProperty("code").GetString()
                .ShouldBe("Operations.WorkOrder.ServiceNotAllowed");
        }
        var closedTask = task with { EndUtc = end, Performers = task.Performers.Select(item => item with { EndUtc = end }).ToArray() };
        using var response = await SendOperationsBatchAsync(client, id, new(Departure: new(end.AddMinutes(1), null, null, null),
            ServiceChanges: [new(serviceId, closed)], TaskChanges: [new(taskId, closedTask)]), detail.RowVersion);
        response.StatusCode.ShouldBe(HttpStatusCode.BadRequest);
        (await response.Content.ReadFromJsonAsync<JsonElement>()).GetProperty("code").GetString()
            .ShouldBe("Operations.WorkOrder.ServiceNotAllowed");
        using var deniedDelete = await DeleteServiceAsync(client, id, serviceId, detail.RowVersion);
        deniedDelete.StatusCode.ShouldBe(HttpStatusCode.BadRequest);
        await AssertOperationsBatchUnchangedAsync(client, id, before);
        (await client.GetFromJsonAsync<MobileFlightPageDto>($"{Base}/flights/mobile/history"))!.Items.ShouldBeEmpty();
    }
}
