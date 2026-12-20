using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using Operations.Application.Contracts;
using Shouldly;

namespace Operations.IntegrationTests;

public sealed partial class FlightVisibilityScopeTests
{
    [Fact]
    public async Task Duplicate_arrival_matches_across_sources_and_offset_and_links_only_to_visible_flights()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var staff = await CreateStaffLoginAsync(admin, refs, PortalOperatorPermissions);
        using var client = staff.Client;
        var sta = DateTimeOffset.UtcNow.AddMinutes(-10);
        var existing = await SchedulePortalFlightAtAsync(admin, refs, "9011", sta, []);
        var candidate = Guid.NewGuid();
        var input = AdHocDetails(refs) with
        {
            ScheduledArrivalUtc = sta.ToOffset(TimeSpan.FromHours(3)), ScheduledDepartureUtc = sta.AddHours(3)
        };

        var path = $"{Base}/flights/mobile/adhoc/{candidate}";
        using var preview = await client.PostAsJsonAsync($"{path}/check", input);
        var link = await AssertDuplicateAsync(preview, existing, "9011");
        link.GetProperty("existingFlightCategory").GetString().ShouldBe("Search");
        using var create = await CreateMobileAdHocAsync(client, candidate, input);
        await AssertDuplicateAsync(create, existing, "9011");
        using var portal = await client.PutAsJsonAsync($"{path}?portal=true", input);
        (await AssertDuplicateAsync(portal, existing, "9011")).GetProperty("existingFlightIsDiscoveryOnly").GetBoolean().ShouldBeTrue();
        using var adminCreate = await admin.PutAsJsonAsync($"{Base}/flights/adhoc/{candidate}",
            new CreatePortalAdHocFlightRequest(refs.StationId, refs.CustomerId, null, "9012", null, sta, sta.AddHours(2), AircraftTypeId: refs.AircraftTypeId));
        await AssertDuplicateAsync(adminCreate, existing, "9011");

        var hidden = await CreateStaffLoginAsync(admin, refs, ["operations.flights.operate"]);
        using var operatorOnly = hidden.Client;
        using var rejected = await CreateMobileAdHocAsync(operatorOnly, candidate, input);
        rejected.StatusCode.ShouldBe(HttpStatusCode.Conflict);
        var problem = await rejected.Content.ReadFromJsonAsync<JsonElement>();
        problem.TryGetProperty("existingFlightId", out _).ShouldBeFalse();
        problem.TryGetProperty("existingFlightNumber", out _).ShouldBeFalse();

        // A rejected creation did not reserve the device's ID, and a retry of a saved request is idempotent.
        var shifted = input with { ScheduledArrivalUtc = sta.AddMinutes(30).AddTicks(1) };
        using var available = await client.PostAsJsonAsync($"{path}/check", shifted);
        available.StatusCode.ShouldBe(HttpStatusCode.NoContent);
        using var created = await CreateMobileAdHocAsync(client, candidate, shifted);
        created.StatusCode.ShouldBe(HttpStatusCode.OK);
        var saved = (await created.Content.ReadFromJsonAsync<FlightDetailDto>())!;
        using var replay = await CreateMobileAdHocAsync(client, candidate, shifted);
        replay.StatusCode.ShouldBe(HttpStatusCode.OK);
        using var self = await client.PostAsJsonAsync($"{path}/check", shifted);
        self.StatusCode.ShouldBe(HttpStatusCode.NoContent);
        using var change = await UpdateMobileAdHocAsync(client, candidate, input, saved.RowVersion);
        await AssertDuplicateAsync(change, existing, "9011");
        (await OperationsBatchDetailAsync(client, candidate)).RowVersion.ShouldBe(saved.RowVersion);
    }

    [Fact]
    public async Task Duplicate_arrival_rejects_whole_series_and_atomic_rename_but_allows_different_station_or_customer()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var staff = await CreateStaffLoginAsync(admin, refs, PortalOperatorPermissions);
        using var client = staff.Client;
        var date = DateOnly.FromDateTime(DateTime.UtcNow.AddDays(-1));
        var sta = new DateTimeOffset(date.ToDateTime(new TimeOnly(9, 15)), TimeSpan.Zero);
        var id = Guid.NewGuid();
        using var created = await CreateMobileAdHocAsync(client, id, AdHocDetails(refs) with
        {
            ScheduledArrivalUtc = sta, ScheduledDepartureUtc = sta.AddHours(1)
        });
        created.StatusCode.ShouldBe(HttpStatusCode.OK);

        var data = new
        {
            refs.CustomerId, refs.StationId, refs.OperationTypeId, refs.AircraftTypeId, ArrivalFlightNumber = "9021",
            ScheduledArrivalUtc = sta, ScheduledDepartureUtc = sta.AddHours(2), PlannedServiceIds = new[] { refs.ServiceId },
            ArrivalWarningConfirmation = (string?)null
        };
        using var single = await admin.PostAsJsonAsync($"{Base}/flights", data);
        (await AssertDuplicateAsync(single, id, "9000")).GetProperty("existingFlightCategory").GetString().ShouldBe("AdHoc");
        using var recurring = await admin.PostAsJsonAsync($"{Base}/flights/bulk", new
        {
            data.CustomerId, data.StationId, data.OperationTypeId, data.AircraftTypeId, data.ArrivalFlightNumber, data.PlannedServiceIds,
            ScheduledArrivalTimeUtc = new TimeOnly(9, 15), ScheduledDepartureTimeUtc = new TimeOnly(11, 0),
            SelectedDates = new[] { date.AddDays(-1), date }
        });
        await AssertDuplicateAsync(recurring, id, "9000");
        (await ImportedFlightsAsync(admin, refs.CustomerId)).ShouldHaveSingleItem().Id.ShouldBe(id);

        var original = await SchedulePortalFlightAtAsync(admin, refs, "9022", sta.AddHours(-1), []);
        var before = await FlightDeletionDetailAsync(admin, original);
        using var edit = new HttpRequestMessage(HttpMethod.Put, $"{Base}/flights/{original}") { Content = JsonContent.Create(data) };
        edit.Headers.TryAddWithoutValidation("If-Match", before.RowVersion);
        using var conflict = await admin.SendAsync(edit);
        await AssertDuplicateAsync(conflict, id, "9000");
        var after = await FlightDeletionDetailAsync(admin, original);
        after.FlightNumber.ShouldBe(before.FlightNumber);
        after.RowVersion.ShouldBe(before.RowVersion);

        var proposal = data with { ScheduledArrivalUtc = sta.AddMinutes(10) };
        using var nearby = new HttpRequestMessage(HttpMethod.Put, $"{Base}/flights/{original}") { Content = JsonContent.Create(proposal) };
        nearby.Headers.TryAddWithoutValidation("If-Match", before.RowVersion);
        using var warning = await admin.SendAsync(nearby);
        var confirmation = await AssertNearbyAsync(warning, id, "9000");
        (await FlightDeletionDetailAsync(admin, original)).RowVersion.ShouldBe(before.RowVersion);

        using var corrected = new HttpRequestMessage(HttpMethod.Put, $"{Base}/flights/{original}")
        {
            Content = JsonContent.Create(proposal with { ArrivalWarningConfirmation = confirmation })
        };
        corrected.Headers.TryAddWithoutValidation("If-Match", before.RowVersion);
        using var updated = await admin.SendAsync(corrected);
        updated.StatusCode.ShouldBe(HttpStatusCode.NoContent);
        var changed = await FlightDeletionDetailAsync(admin, original);
        changed.FlightNumber.ShouldBe(data.ArrivalFlightNumber);
        changed.ScheduledArrivalUtc.ShouldBe(sta.AddMinutes(10));

        var other = await SetupMasterDataAsync(admin);
        await PostForIdAsync(admin, $"{Base}/flights", data with { StationId = other.StationId });
        await PostForIdAsync(admin, $"{Base}/flights", data with { CustomerId = other.CustomerId });
        await PostForIdAsync(admin, $"{Base}/flights", new { data.CustomerId, data.StationId, data.ScheduledArrivalUtc, IsFlight = false });
    }

    [Theory]
    [InlineData(-30)]
    [InlineData(30)]
    public async Task Nearby_arrival_warns_at_both_limits_and_preserves_ad_hoc_decision_on_retry(int minutes)
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var staff = await CreateStaffLoginAsync(admin, refs, PortalOperatorPermissions);
        using var client = staff.Client;
        var sta = new DateTimeOffset(DateTime.UtcNow.Date.AddDays(-1), TimeSpan.Zero);
        var existing = await SchedulePortalFlightAtAsync(admin, refs, "9051", sta, []);
        var candidate = Guid.NewGuid();
        var input = AdHocDetails(refs) with
        {
            ScheduledArrivalUtc = sta.AddMinutes(minutes).ToOffset(TimeSpan.FromHours(3)), ScheduledDepartureUtc = sta.AddHours(2)
        };
        var path = $"{Base}/flights/mobile/adhoc/{candidate}/check";
        using var preview = await client.PostAsJsonAsync(path, input);
        var confirmation = await AssertNearbyAsync(preview, existing, "9051");
        using var unconfirmed = await CreateMobileAdHocAsync(client, candidate, input);
        (await AssertNearbyAsync(unconfirmed, existing, "9051")).ShouldBe(confirmation);
        using var portal = await admin.PutAsJsonAsync($"{Base}/flights/adhoc/{candidate}",
            new CreatePortalAdHocFlightRequest(refs.StationId, refs.CustomerId, null, "9052", null, input.ScheduledArrivalUtc, input.ScheduledDepartureUtc, AircraftTypeId: refs.AircraftTypeId));
        await AssertNearbyAsync(portal, existing, "9051");
        (await ImportedFlightsAsync(admin, refs.CustomerId)).ShouldHaveSingleItem().Id.ShouldBe(existing);

        var confirmed = input with { ArrivalWarningConfirmation = confirmation };
        using var check = await client.PostAsJsonAsync(path, confirmed);
        check.StatusCode.ShouldBe(HttpStatusCode.NoContent);
        using var created = await CreateMobileAdHocAsync(client, candidate, confirmed);
        created.StatusCode.ShouldBe(HttpStatusCode.OK);
        var saved = (await created.Content.ReadFromJsonAsync<FlightDetailDto>())!;
        using var replay = await CreateMobileAdHocAsync(client, candidate, input);
        replay.StatusCode.ShouldBe(HttpStatusCode.OK);
        using var exact = await CreateMobileAdHocAsync(client, Guid.NewGuid(), confirmed);
        await AssertDuplicateAsync(exact, candidate, "9000");

        var edited = confirmed with { ScheduledArrivalUtc = sta.AddMinutes(1) };
        using var editWarning = await UpdateMobileAdHocAsync(client, candidate, edited, saved.RowVersion);
        var editConfirmation = await AssertNearbyAsync(editWarning, existing, "9051");
        editConfirmation.ShouldNotBe(confirmation);
        using var editedSave = await UpdateMobileAdHocAsync(client, candidate,
            edited with { ArrivalWarningConfirmation = editConfirmation }, saved.RowVersion);
        editedSave.StatusCode.ShouldBe(HttpStatusCode.OK);
        (await ImportedFlightsAsync(admin, refs.CustomerId)).Count.ShouldBe(2);
    }

    [Fact]
    public async Task Nearby_arrival_omits_restricted_links_and_allows_an_administrator_to_confirm()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var staff = await CreateStaffLoginAsync(admin, refs, ["operations.flights.operate"]);
        using var operatorOnly = staff.Client;
        var sta = DateTimeOffset.UtcNow;
        var existing = await SchedulePortalFlightAtAsync(admin, refs, "9081", sta.AddMinutes(5), []);
        var candidate = Guid.NewGuid();
        using var restricted = await CreateMobileAdHocAsync(operatorOnly, candidate,
            AdHocDetails(refs) with { ScheduledArrivalUtc = sta });
        restricted.StatusCode.ShouldBe(HttpStatusCode.Conflict);
        var problem = await restricted.Content.ReadFromJsonAsync<JsonElement>();
        problem.GetProperty("code").GetString().ShouldBe("Operations.Flight.NearbyArrival");
        problem.GetProperty("arrivalWarningConfirmation").GetString().ShouldNotBeNullOrEmpty();
        problem.TryGetProperty("existingFlightId", out _).ShouldBeFalse();
        problem.TryGetProperty("existingFlightNumber", out _).ShouldBeFalse();

        var path = $"{Base}/flights/adhoc/{candidate}";
        var input = new CreatePortalAdHocFlightRequest(refs.StationId, refs.CustomerId, null, "9082", null, sta, sta.AddHours(1), AircraftTypeId: refs.AircraftTypeId);
        using var warning = await admin.PutAsJsonAsync(path, input);
        var confirmation = await AssertNearbyAsync(warning, existing, "9081");
        using var proceed = await admin.PutAsJsonAsync(path, input with { ArrivalWarningConfirmation = confirmation });
        proceed.StatusCode.ShouldBe(HttpStatusCode.OK);
    }

    [Fact]
    public async Task Nearby_arrival_rechecks_changed_matches_and_exact_matches_always_take_priority()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var sta = DateTimeOffset.UtcNow;
        var existing = await SchedulePortalFlightAtAsync(admin, refs, "9061", sta.AddMinutes(-30), []);
        var data = new
        {
            refs.CustomerId, refs.StationId, refs.OperationTypeId, refs.AircraftTypeId, ArrivalFlightNumber = "9062",
            ScheduledArrivalUtc = sta, ScheduledDepartureUtc = sta.AddHours(2), PlannedServiceIds = new[] { refs.ServiceId },
            ArrivalWarningConfirmation = (string?)null
        };
        var path = $"{Base}/flights";
        using var first = await admin.PostAsJsonAsync(path, data);
        var firstConfirmation = await AssertNearbyAsync(first, existing, "9061");
        var closer = await SchedulePortalFlightAtAsync(admin, refs, "9063", sta.AddMinutes(1), []);
        using var changed = await admin.PostAsJsonAsync(path, data with { ArrivalWarningConfirmation = firstConfirmation });
        var secondConfirmation = await AssertNearbyAsync(changed, closer, "9063");
        secondConfirmation.ShouldNotBe(firstConfirmation);
        var confirmed = data with { ArrivalWarningConfirmation = secondConfirmation };
        var created = await PostForIdAsync(admin, path, confirmed);
        using var repeat = await admin.PostAsJsonAsync(path, confirmed);
        await AssertDuplicateAsync(repeat, created, "9062");
        (await ImportedFlightsAsync(admin, refs.CustomerId)).Count.ShouldBe(3);
    }

    [Fact]
    public async Task Nearby_arrival_pauses_the_series_and_ignores_dates_outside_the_selected_days()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var date = DateOnly.FromDateTime(DateTime.UtcNow.AddDays(-1));
        var sta = new DateTimeOffset(date.ToDateTime(new TimeOnly(9, 15)), TimeSpan.Zero);
        var existing = await SchedulePortalFlightAtAsync(admin, refs, "9071", sta.AddMinutes(-1), []);
        await SchedulePortalFlightAtAsync(admin, refs, "9072", sta.AddDays(-1), []);
        var data = new
        {
            refs.CustomerId, refs.StationId, refs.OperationTypeId, refs.AircraftTypeId, ArrivalFlightNumber = "9073",
            ScheduledArrivalTimeUtc = new TimeOnly(9, 15), ScheduledDepartureTimeUtc = new TimeOnly(11, 0),
            PlannedServiceIds = new[] { refs.ServiceId }, SelectedDates = new[] { date.AddDays(-2), date },
            ArrivalWarningConfirmation = (string?)null
        };
        var path = $"{Base}/flights/bulk";
        using var warning = await admin.PostAsJsonAsync(path, data);
        var confirmation = await AssertNearbyAsync(warning, existing, "9071");
        (await ImportedFlightsAsync(admin, refs.CustomerId)).Count.ShouldBe(2);
        using var proceed = await admin.PostAsJsonAsync(path, data with { ArrivalWarningConfirmation = confirmation });
        proceed.StatusCode.ShouldBe(HttpStatusCode.OK);
        (await ImportedFlightsAsync(admin, refs.CustomerId)).Count.ShouldBe(4);
    }

    [Fact]
    public async Task Duplicate_arrival_competing_schedule_and_ad_hoc_writes_commit_once_and_return_the_winner()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var staff = await CreateStaffLoginAsync(admin, refs, PortalOperatorPermissions);
        using var client = staff.Client;
        var input = AdHocDetails(refs);
        var scratch = Guid.NewGuid();
        var results = await Task.WhenAll(CreateMobileAdHocAsync(client, scratch, input),
            admin.PostAsJsonAsync($"{Base}/flights", new
            {
                refs.CustomerId, refs.StationId, refs.OperationTypeId, refs.AircraftTypeId, ArrivalFlightNumber = "9031",
                input.ScheduledArrivalUtc, input.ScheduledDepartureUtc, PlannedServiceIds = new[] { refs.ServiceId }
            }));
        using var mobile = results[0];
        using var schedule = results[1];
        results.Count(response => response.IsSuccessStatusCode).ShouldBe(1);
        var winner = (await ImportedFlightsAsync(admin, refs.CustomerId)).ShouldHaveSingleItem();
        await AssertDuplicateAsync(results.Single(response => !response.IsSuccessStatusCode), winner.Id, winner.FlightNumber!);
    }

    private static async Task<JsonElement> AssertDuplicateAsync(HttpResponseMessage response, Guid id, string number)
    {
        response.StatusCode.ShouldBe(HttpStatusCode.Conflict);
        var problem = await response.Content.ReadFromJsonAsync<JsonElement>();
        problem.GetProperty("code").GetString().ShouldBe("Operations.Flight.DuplicateArrival");
        problem.TryGetProperty("arrivalWarningConfirmation", out _).ShouldBeFalse();
        problem.GetProperty("existingFlightId").GetGuid().ShouldBe(id);
        problem.GetProperty("existingFlightNumber").GetString().ShouldBe(number);
        return problem;
    }

    private static async Task<string> AssertNearbyAsync(HttpResponseMessage response, Guid id, string number)
    {
        response.StatusCode.ShouldBe(HttpStatusCode.Conflict);
        var problem = await response.Content.ReadFromJsonAsync<JsonElement>();
        problem.GetProperty("code").GetString().ShouldBe("Operations.Flight.NearbyArrival");
        problem.GetProperty("existingFlightId").GetGuid().ShouldBe(id);
        problem.GetProperty("existingFlightNumber").GetString().ShouldBe(number);
        var confirmation = problem.GetProperty("arrivalWarningConfirmation").GetString();
        confirmation.ShouldNotBeNullOrEmpty();
        return confirmation;
    }
}
