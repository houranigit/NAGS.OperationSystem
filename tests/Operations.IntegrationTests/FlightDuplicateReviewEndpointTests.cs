using System.Net;
using System.Net.Http.Json;
using MasterData.Contracts.Seeding;
using Microsoft.Extensions.DependencyInjection;
using Operations.Application.Contracts;
using Operations.Domain.Flights;
using Operations.Domain.ValueObjects;
using Operations.Infrastructure.Persistence;
using Shouldly;

namespace Operations.IntegrationTests;

public sealed partial class FlightVisibilityScopeTests
{
    private const string DuplicateReviewPath = $"{Base}/flights/duplicates";
    private sealed record DuplicateReviewStation(Guid Id, string IataCode, string Name);

    [Fact]
    public async Task Duplicate_review_requires_a_system_administrator_with_flight_view()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var staff = await CreateStaffLoginAsync(admin, refs, ["operations.flights.view", "operations.flights.delete"]);
        using var delegated = staff.Client;
        using var viewer = await CreatePortalViewerAsync(admin);
        using var noView = await CreatePortalAccountAsync(admin, "SystemAdministrator", ["operations.flights.delete"]);
        using var reviewer = await CreatePortalAccountAsync(admin, "SystemAdministrator", ["operations.flights.view"]);
        using var anonymous = factory.CreateClient();

        const string stationsPath = $"{DuplicateReviewPath}/stations";
        foreach (var path in new[] { DuplicateReviewPath, stationsPath })
        {
            (await anonymous.GetAsync(path)).StatusCode.ShouldBe(HttpStatusCode.Unauthorized);
            (await delegated.GetAsync(path)).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
            (await viewer.GetAsync(path)).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
            (await noView.GetAsync(path)).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        }
        (await reviewer.GetAsync(DuplicateReviewPath)).StatusCode.ShouldBe(HttpStatusCode.OK);

        await ScheduleFlightAsync(admin, refs.StationId, refs, "9122");
        await ScheduleFlightAsync(admin, refs.StationId, refs, "9123", arrivalHours: 4);
        var nonFlightStation = await CreateStationAsync(admin, refs.CountryId);
        await PostForIdAsync(admin, $"{Base}/flights", new
        {
            refs.CustomerId, StationId = nonFlightStation, ScheduledArrivalUtc = DateTimeOffset.UtcNow, IsFlight = false
        });
        var stations = (await reviewer.GetFromJsonAsync<DuplicateReviewStation[]>(stationsPath))!;
        var station = stations.Where(option => option.Id == refs.StationId).ShouldHaveSingleItem();
        station.IataCode.ShouldNotBeNullOrWhiteSpace();
        station.Name.ShouldNotBeNullOrWhiteSpace();
        stations.ShouldNotContain(option => option.Id == nonFlightStation);
    }

    [Fact]
    public async Task Duplicate_review_ranks_whole_groups_and_rechecks_neighbours_after_bulk_delete()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var otherStation = await CreateStationAsync(admin, refs.CountryId);
        async Task<PagedList<DuplicateFlightGroupDto>> Read(int page = 1, int size = 100, Guid? stationId = null,
            string? search = null, bool exactSta = false, bool nearbySta = false) =>
            (await admin.GetFromJsonAsync<PagedList<DuplicateFlightGroupDto>>(
                $"{DuplicateReviewPath}?page={page}&pageSize={size}&stationId={stationId ?? refs.StationId}" +
                $"&search={search}&exactSta={exactSta}&nearbySta={nearbySta}"))!;

        var midnight = new DateTimeOffset(2045, 9, 10, 0, 0, 0, TimeSpan.Zero);
        var created = DateTimeOffset.UtcNow;
        Flight Seed(string? number, DateTimeOffset arrival, bool adHoc = false, Guid? station = null, Guid? customer = null) =>
            Flight.ScheduleNew(new(customer ?? refs.CustomerId, null, "Customer"), new(station ?? refs.StationId, "TST", "Station"),
                number is null ? null : new(adHoc ? WellKnownMasterDataIds.AdHocOperationType : refs.OperationTypeId, "Operation"),
                number is null ? null : FlightNumber.Create(null, number, null).Value, ScheduledTime.Create(arrival, arrival.AddHours(1)).Value,
                null, adHoc || number is null ? [] : [new(refs.ServiceId, "Service")], [], Guid.NewGuid(),
                adHoc ? created.AddSeconds(1) : created, isFlight: number is not null).Value;

        // Historical exact matches predate the write guard. A later pair is closer than the midnight chain.
        var exact = Seed("9111", midnight.AddDays(-2));
        var duplicate = Seed("9112", midnight.AddDays(-2).ToOffset(TimeSpan.FromHours(3)), adHoc: true);
        var neighbour = Seed("9121", midnight.AddDays(-2).AddMinutes(7));
        var close = Seed("9113", midnight.AddDays(-1));
        var nearby = Seed("9114", midnight.AddDays(-1).AddMinutes(5));
        var first = Seed("9115", midnight.AddMinutes(-30));
        var middle = Seed("9116", midnight, adHoc: true);
        var last = Seed("9117", midnight.AddMinutes(30));
        await using (var scope = factory.Services.CreateAsyncScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<OperationsDbContext>();
            db.Flights.AddRange(last, nearby, middle, duplicate, neighbour, close, first, exact,
                Seed("9118", midnight.AddMinutes(60).AddTicks(1)),
                Seed("9119", midnight, station: otherStation),
                Seed("9112", midnight, station: otherStation),
                Seed("9120", midnight, customer: WellKnownMasterDataIds.UnknownCustomer),
                Seed(null, midnight));
            await db.SaveChangesAsync();
        }

        (await admin.GetAsync($"{DuplicateReviewPath}?exactSta=true&nearbySta=true")).StatusCode.ShouldBe(HttpStatusCode.BadRequest);
        var all = await Read();
        all.TotalCount.ShouldBe(3);
        var groups = all.Items;
        groups.Count.ShouldBe(3);
        groups[0].Flights.Select(flight => flight.Id).ShouldBe([exact.Id, duplicate.Id, neighbour.Id]);
        groups[0].Flights[1].IsAdHocFlight.ShouldBeTrue();
        groups[1].Flights.Select(flight => flight.Id).ShouldBe([close.Id, nearby.Id]);
        groups[2].Flights.Select(flight => flight.Id).ShouldBe([first.Id, middle.Id, last.Id]);
        groups.SelectMany(group => group.Flights).ShouldAllBe(flight => flight.CanDelete && !string.IsNullOrEmpty(flight.RowVersion));

        var other = await Read(stationId: otherStation);
        other.Items.ShouldHaveSingleItem().Flights.ShouldAllBe(flight => flight.StationId == otherStation);
        var page = await Read(page: 3, size: 1);
        page.TotalCount.ShouldBe(all.TotalCount);
        page.Items.ShouldHaveSingleItem().Flights.Select(flight => flight.Id).ShouldBe([first.Id, middle.Id, last.Id]);
        var beyond = await Read((int)all.TotalCount + 1, 1);
        beyond.TotalCount.ShouldBe(all.TotalCount);
        beyond.Items.ShouldBeEmpty();

        var found = await Read(size: 1, search: "9116");
        found.TotalCount.ShouldBe(1);
        found.Items.ShouldHaveSingleItem().Flights.Select(flight => flight.Id).ShouldBe([first.Id, middle.Id, last.Id]);
        var red = await Read(search: "9112", exactSta: true);
        red.TotalCount.ShouldBe(1);
        red.Items.ShouldHaveSingleItem().Flights.Select(flight => flight.Id).ShouldBe([exact.Id, duplicate.Id]);
        (await Read(search: "9121", exactSta: true)).TotalCount.ShouldBe(0);

        // Nearby findings keep all comparison rows, but the other station has only an exact pair.
        (await Read(stationId: otherStation, nearbySta: true)).TotalCount.ShouldBe(0);
        var mixed = await Read(search: "9112", nearbySta: true);
        mixed.TotalCount.ShouldBe(1);
        mixed.Items.ShouldHaveSingleItem().Flights.Select(flight => flight.Id).ShouldBe([exact.Id, duplicate.Id, neighbour.Id]);
        var boundary = await Read(page: 3, size: 1, nearbySta: true);
        boundary.TotalCount.ShouldBe(3);
        boundary.Items.ShouldHaveSingleItem().Flights.Select(flight => flight.Id).ShouldBe([first.Id, middle.Id, last.Id]);

        await AssertBulkFlightDeleteStatusAsync(admin, HttpStatusCode.NoContent, groups[0].Flights[1], groups[2].Flights[1]);
        var refreshed = await Read();
        refreshed.TotalCount.ShouldBe(2);
        refreshed.Items.SelectMany(group => group.Flights).Select(flight => flight.Id)
            .ShouldBe([close.Id, nearby.Id, exact.Id, neighbour.Id]);
        (await Read(exactSta: true)).TotalCount.ShouldBe(0);
    }
}
