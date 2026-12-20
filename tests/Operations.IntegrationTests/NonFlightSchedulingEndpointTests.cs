using System.Net;
using System.Net.Http.Json;
using MasterData.Contracts.Seeding;
using Operations.Application.Contracts;
using Shouldly;

namespace Operations.IntegrationTests;

public sealed partial class FlightVisibilityScopeTests
{
    [Fact]
    public async Task Legacy_payloads_cannot_silently_clear_a_non_flights_new_numbers()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var old = new { refs.CustomerId, refs.StationId, IsFlight = false, FlightNumber = "RJ0012" };
        using var oldBatch = await admin.PostAsJsonAsync($"{Base}/flights/bulk", old);
        oldBatch.StatusCode.ShouldBe(HttpStatusCode.BadRequest);
        (await oldBatch.Content.ReadFromJsonAsync<System.Text.Json.JsonElement>()).GetProperty("code").GetString()
            .ShouldBe("Operations.Flight.SplitNumbersRequired");

        using var created = await admin.PostAsJsonAsync($"{Base}/flights", new
        {
            refs.CustomerId, refs.StationId, IsFlight = false, CustomerCode = "5y", ArrivalFlightNumber = "0012"
        });
        created.StatusCode.ShouldBe(HttpStatusCode.Created);
        var id = await created.Content.ReadFromJsonAsync<Guid>();
        var saved = (await admin.GetFromJsonAsync<FlightDetailDto>($"{Base}/flights/{id}"))!;
        using var rename = new HttpRequestMessage(HttpMethod.Post, $"{Base}/flights/{id}/change-number")
        {
            Content = JsonContent.Create(new { old.FlightNumber })
        };
        rename.Headers.TryAddWithoutValidation("If-Match", saved.RowVersion);
        (await admin.SendAsync(rename)).StatusCode.ShouldBe(HttpStatusCode.BadRequest);
        (await admin.GetFromJsonAsync<FlightDetailDto>($"{Base}/flights/{id}"))!.FlightNumber.ShouldBe("5Y 0012");

        var actor = await CreateStaffLoginAsync(admin, refs, ["operations.flights.view", "operations.flights.operate"]);
        using var mobile = actor.Client;
        var adHocId = Guid.NewGuid();
        using var response = await mobile.PutAsJsonAsync($"{Base}/flights/mobile/adhoc/{adHocId}",
            new { refs.CustomerId, IsFlight = false, DepartureFlightNumber = "007" });
        response.StatusCode.ShouldBe(HttpStatusCode.OK);
        var adHoc = (await response.Content.ReadFromJsonAsync<FlightDetailDto>())!;
        using var edit = new HttpRequestMessage(HttpMethod.Put, $"{Base}/flights/mobile/adhoc/{adHocId}/details")
        {
            Content = JsonContent.Create(new { old.CustomerId, old.IsFlight, old.FlightNumber })
        };
        edit.Headers.TryAddWithoutValidation("If-Match", adHoc.RowVersion);
        (await mobile.SendAsync(edit)).StatusCode.ShouldBe(HttpStatusCode.BadRequest);
        (await mobile.GetFromJsonAsync<FlightDetailDto>($"{Base}/flights/mobile/{adHocId}"))!.DepartureFlightNumber.ShouldBe("007");
    }

    [Fact]
    public async Task Non_flight_bulk_supports_unscheduled_and_date_only_entries_and_keeps_per_landing_exclusive()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);

        var inputs = new { refs.CustomerId, refs.StationId, IsFlight = false };
        using var unscheduled = await admin.PostAsJsonAsync($"{Base}/flights/bulk", inputs);
        unscheduled.StatusCode.ShouldBe(HttpStatusCode.OK);
        var unscheduledId = (await unscheduled.Content.ReadFromJsonAsync<Guid[]>())!.ShouldHaveSingleItem();
        var noDate = (await admin.GetFromJsonAsync<FlightDetailDto>($"{Base}/flights/{unscheduledId}"))!;
        noDate.ScheduledLocalDate.ShouldBeNull();
        noDate.ScheduledArrivalUtc.ShouldBeNull();

        var date = new DateOnly(2026, 11, 28);
        using var scheduled = await admin.PostAsJsonAsync($"{Base}/flights/bulk", new
        {
            refs.CustomerId, refs.StationId, IsFlight = false,
            CustomerCode = "qx", DepartureFlightNumber = "007",
            SelectedDates = new[] { date, date.AddDays(1) }
        });
        scheduled.StatusCode.ShouldBe(HttpStatusCode.OK);
        var ids = (await scheduled.Content.ReadFromJsonAsync<Guid[]>())!;
        ids.Length.ShouldBe(2);
        var first = (await admin.GetFromJsonAsync<FlightDetailDto>($"{Base}/flights/{ids[0]}"))!;
        first.ScheduledLocalDate.ShouldBe(date);
        first.FlightNumber.ShouldBe("QX 007");
        first.ArrivalFlightNumber.ShouldBeNull();
        first.DepartureFlightNumber.ShouldBe("007");
        first.ScheduledArrivalUtc.ShouldBeNull();
        first.ScheduledDepartureUtc.ShouldBeNull();

        using var invalid = await admin.PostAsJsonAsync($"{Base}/flights", new
        {
            refs.CustomerId, refs.StationId, IsFlight = false,
            PlannedServiceIds = new[] { refs.ServiceId, WellKnownMasterDataIds.AircraftPerLandingService }
        });
        invalid.StatusCode.ShouldBe(HttpStatusCode.BadRequest);
        (await invalid.Content.ReadFromJsonAsync<System.Text.Json.JsonElement>()).GetProperty("code").GetString()
            .ShouldBe("Operations.PerLanding.NoMix");
    }

    [Fact]
    public async Task Mobile_ad_hoc_non_flight_appears_in_non_flights_at_its_station()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var actor = await CreateStaffLoginAsync(admin, refs, ["operations.flights.view", "operations.flights.operate"]);
        var otherRefs = await SetupMasterDataAsync(admin);
        var other = await CreateStaffLoginAsync(admin, otherRefs, ["operations.flights.view"]);
        using var mobile = actor.Client;
        using var foreign = other.Client;

        var id = Guid.NewGuid();
        using var response = await mobile.PutAsJsonAsync($"{Base}/flights/mobile/adhoc/{id}", new { refs.CustomerId, IsFlight = false });
        response.StatusCode.ShouldBe(HttpStatusCode.OK);
        var detail = (await response.Content.ReadFromJsonAsync<FlightDetailDto>())!;
        detail.IsFlight.ShouldBeFalse();
        detail.IsAdHocFlight.ShouldBeTrue();
        detail.CanSaveFlightResources.ShouldBeTrue();
        detail.StationId.ShouldBe(refs.StationId);
        detail.FlightNumber.ShouldBeNull();
        detail.ScheduledArrivalUtc.ShouldBeNull();
        detail.AircraftTypeId.ShouldBeNull();

        var selected = new SaveMobileAdHocFlightDetailsRequest(refs.CustomerId, null, null, null, null, null,
            IsFlight: false, AircraftTypeId: refs.AircraftTypeId);
        using var edit = await UpdateMobileAdHocAsync(mobile, id, selected, detail.RowVersion);
        edit.StatusCode.ShouldBe(HttpStatusCode.OK);
        var typed = (await edit.Content.ReadFromJsonAsync<FlightDetailDto>())!;
        typed.AircraftTypeId.ShouldBe(refs.AircraftTypeId);
        using var cleared = await UpdateMobileAdHocAsync(mobile, id,
            selected with { AircraftTypeId = null, AircraftTypeChanged = true }, typed.RowVersion);
        cleared.StatusCode.ShouldBe(HttpStatusCode.OK);
        (await OperationsBatchDetailAsync(mobile, id)).AircraftTypeId.ShouldBeNull();

        var tab = (await mobile.GetFromJsonAsync<MobileFlightPageDto>($"{Base}/flights/mobile?category=NonFlights"))!;
        tab.Items.ShouldContain(item => item.Id == id && !item.IsFlight);
        var adHoc = (await mobile.GetFromJsonAsync<MobileFlightPageDto>($"{Base}/flights/mobile?category=AdHoc"))!;
        adHoc.Items.ShouldNotContain(item => item.Id == id);
        var foreignTab = (await foreign.GetFromJsonAsync<MobileFlightPageDto>($"{Base}/flights/mobile?category=NonFlights"))!;
        foreignTab.Items.ShouldNotContain(item => item.Id == id);
    }
}
