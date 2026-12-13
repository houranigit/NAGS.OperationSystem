using System.Net;
using System.Net.Http.Json;
using MasterData.Contracts;
using MasterData.Contracts.Readers;
using Microsoft.Extensions.DependencyInjection;
using Shouldly;

namespace MasterData.IntegrationTests;

public class StationApiTests(MasterDataApiFactory factory) : IClassFixture<MasterDataApiFactory>
{
    private const string Base = MasterDataApiFactory.Base;

    private sealed record PagedList<T>(List<T> Items, int Page, int PageSize, long TotalCount);
    private sealed record StationItem(Guid Id, string IataCode, string? IcaoCode, string Name, string? City, Guid CountryId, string CountryName, bool IsActive);
    private sealed record StationDetail(Guid Id, string IataCode, string? IcaoCode, string Name, string? City, Guid CountryId, string CountryName, bool IsActive,
        DateTimeOffset CreatedAtUtc, DateTimeOffset? UpdatedAtUtc, string RowVersion,
        GeoCoordinatesDetail? GeoCoordinates, string? TimeZoneId, StationFlightReportSettings? FlightReport);
    private sealed record GeoCoordinatesDetail(decimal Latitude, decimal Longitude);
    private sealed record CountryDetail(Guid Id, string Name, string IsoCode, bool IsActive, DateTimeOffset CreatedAtUtc, DateTimeOffset? UpdatedAtUtc, string RowVersion);

    [Fact]
    public async Task Stations_without_token_returns_401()
    {
        var client = factory.CreateClient();
        var response = await client.GetAsync($"{Base}/stations");
        response.StatusCode.ShouldBe(HttpStatusCode.Unauthorized);
    }

    [Fact]
    public async Task Create_then_get_round_trips_with_country_name()
    {
        var client = await factory.CreateAuthenticatedAdminClientAsync();
        var countryId = await EnsureActiveCountryAsync(client);
        var iata = await UnusedIataAsync(client);

        var create = await client.PostAsJsonAsync($"{Base}/stations",
            new { iataCode = iata.ToLowerInvariant(), icaoCode = (string?)null, name = "Test Station", city = "Test City", countryId, timeZoneId = "Asia/Riyadh",
                geoCoordinates = new { latitude = 21.679564m, longitude = 39.156536m } });
        create.StatusCode.ShouldBe(HttpStatusCode.Created);
        var id = await create.Content.ReadFromJsonAsync<Guid>();

        var detail = await client.GetFromJsonAsync<StationDetail>($"{Base}/stations/{id}");
        detail!.IataCode.ShouldBe(iata);
        detail.CountryId.ShouldBe(countryId);
        detail.CountryName.ShouldNotBeNullOrWhiteSpace();
        detail.IsActive.ShouldBeTrue();
        detail.TimeZoneId.ShouldBe("Asia/Riyadh");
        detail.GeoCoordinates.ShouldBe(new GeoCoordinatesDetail(21.679564m, 39.156536m));
    }

    [Fact]
    public async Task Station_flight_reports_round_trip_preserve_the_schedule_on_legacy_updates_and_stop_on_disable()
    {
        var client = await factory.CreateAuthenticatedAdminClientAsync();
        var countryId = await EnsureActiveCountryAsync(client);
        var iata = await UnusedIataAsync(client);
        var report = new StationFlightReportSettings(true, new(12, 0), 8,
            [new(" Duty Manager ", " Duty@Example.com ")], ["Scheduled", "OnGround", "Scheduled"]);
        var create = await client.PostAsJsonAsync($"{Base}/stations",
            new { iataCode = iata, name = "Airport", countryId, timeZoneId = "Asia/Riyadh", flightReport = report });
        create.StatusCode.ShouldBe(HttpStatusCode.Created);
        var id = await create.Content.ReadFromJsonAsync<Guid>();
        var path = $"{Base}/stations/{id}";
        var detail = await client.GetFromJsonAsync<StationDetail>(path);
        detail!.FlightReport!.StartTime.ShouldBe(report.StartTime);
        detail.FlightReport.Recipients.ShouldHaveSingleItem().ShouldBe(new("Duty Manager", "duty@example.com"));
        detail.FlightReport.Statuses.ShouldBe(["Scheduled", "OnGround"]);

        await using var scope = factory.Services.CreateAsyncScope();
        var reader = scope.ServiceProvider.GetRequiredService<IStationFlightReportReader>();
        var schedule = (await reader.GetEnabledAsync(CancellationToken.None)).Single(s => s.StationId == id);
        schedule.IntervalHours.ShouldBe(8);
        schedule.FirstSendUtc.UtcDateTime.TimeOfDay.ShouldBe(TimeSpan.FromHours(9));

        var legacy = new HttpRequestMessage(HttpMethod.Put, path)
        {
            Content = JsonContent.Create(new { iataCode = iata, name = "New name", countryId, timeZoneId = "Asia/Riyadh" })
        };
        legacy.Headers.TryAddWithoutValidation("If-Match", detail.RowVersion);
        (await client.SendAsync(legacy)).StatusCode.ShouldBe(HttpStatusCode.NoContent);
        var updated = (await reader.GetEnabledAsync(CancellationToken.None)).Single(s => s.StationId == id);
        updated.Name.ShouldBe("New name");
        updated.FirstSendUtc.ShouldBe(schedule.FirstSendUtc);

        detail = await client.GetFromJsonAsync<StationDetail>(path);
        var disable = new HttpRequestMessage(HttpMethod.Put, path)
        {
            Content = JsonContent.Create(new { iataCode = iata, name = "New name", countryId, timeZoneId = "Asia/Riyadh",
                flightReport = report with { Enabled = false } })
        };
        disable.Headers.TryAddWithoutValidation("If-Match", detail!.RowVersion);
        (await client.SendAsync(disable)).StatusCode.ShouldBe(HttpStatusCode.NoContent);
        (await reader.GetEnabledAsync(CancellationToken.None)).ShouldNotContain(s => s.StationId == id);
    }

    [Fact]
    public async Task Create_with_duplicate_iata_returns_409()
    {
        var client = await factory.CreateAuthenticatedAdminClientAsync();
        var countryId = await EnsureActiveCountryAsync(client);
        var iata = await UnusedIataAsync(client);

        (await client.PostAsJsonAsync($"{Base}/stations",
            new { iataCode = iata, icaoCode = (string?)null, name = "First", city = "City", countryId, timeZoneId = "Asia/Riyadh" }))
            .StatusCode.ShouldBe(HttpStatusCode.Created);

        var second = await client.PostAsJsonAsync($"{Base}/stations",
            new { iataCode = iata, icaoCode = (string?)null, name = "Second", city = "City", countryId, timeZoneId = "Asia/Riyadh" });
        second.StatusCode.ShouldBe(HttpStatusCode.Conflict);
    }

    [Fact]
    public async Task Create_with_missing_city_round_trips_null()
    {
        var client = await factory.CreateAuthenticatedAdminClientAsync();
        var countryId = await EnsureActiveCountryAsync(client);
        var iata = await UnusedIataAsync(client);

        var create = await client.PostAsJsonAsync($"{Base}/stations",
            new { iataCode = iata, icaoCode = (string?)null, name = "Legacy Station", city = (string?)null, countryId, timeZoneId = "Asia/Riyadh" });

        create.StatusCode.ShouldBe(HttpStatusCode.Created);
        var id = await create.Content.ReadFromJsonAsync<Guid>();
        var detail = await client.GetFromJsonAsync<StationDetail>($"{Base}/stations/{id}");
        detail!.City.ShouldBeNull();
    }

    [Fact]
    public async Task Create_with_inactive_country_is_rejected()
    {
        var client = await factory.CreateAuthenticatedAdminClientAsync();
        var countryId = await CreateCountryAsync(client);

        // Deactivate the country first.
        var country = await client.GetFromJsonAsync<CountryDetail>($"{MasterDataApiFactory.Base}/countries/{countryId}");
        var deactivate = new HttpRequestMessage(HttpMethod.Post, $"{MasterDataApiFactory.Base}/countries/{countryId}/deactivate");
        deactivate.Headers.TryAddWithoutValidation("If-Match", country!.RowVersion);
        (await client.SendAsync(deactivate)).StatusCode.ShouldBe(HttpStatusCode.NoContent);

        var iata = await UnusedIataAsync(client);
        var create = await client.PostAsJsonAsync($"{Base}/stations",
            new { iataCode = iata, icaoCode = (string?)null, name = "Test", city = "City", countryId, timeZoneId = "Asia/Riyadh" });

        create.StatusCode.ShouldBe(HttpStatusCode.BadRequest);
    }

    [Fact]
    public async Task Update_with_if_match_succeeds()
    {
        var client = await factory.CreateAuthenticatedAdminClientAsync();
        var countryId = await EnsureActiveCountryAsync(client);
        var iata = await UnusedIataAsync(client);
        var id = await CreateStationAsync(client, iata, countryId);

        var before = await client.GetFromJsonAsync<StationDetail>($"{Base}/stations/{id}");
        var request = new HttpRequestMessage(HttpMethod.Put, $"{Base}/stations/{id}")
        {
            Content = JsonContent.Create(new { iataCode = iata, icaoCode = (string?)null, name = "Renamed Station", city = "New City", countryId, timeZoneId = "America/Chicago",
                geoCoordinates = new { latitude = 41.978611m, longitude = -87.904724m } })
        };
        request.Headers.TryAddWithoutValidation("If-Match", before!.RowVersion);
        (await client.SendAsync(request)).StatusCode.ShouldBe(HttpStatusCode.NoContent);

        var after = await client.GetFromJsonAsync<StationDetail>($"{Base}/stations/{id}");
        after!.Name.ShouldBe("Renamed Station");
        after.City.ShouldBe("New City");
        after.TimeZoneId.ShouldBe("America/Chicago");
        after.GeoCoordinates.ShouldBe(new GeoCoordinatesDetail(41.978611m, -87.904724m));

        // A second coordinate update uses the new ETag, proving coordinates share the station write.
        var clear = new HttpRequestMessage(HttpMethod.Put, $"{Base}/stations/{id}")
        {
            Content = JsonContent.Create(new { iataCode = iata, icaoCode = (string?)null,
                name = "Renamed Station", city = "New City", countryId, timeZoneId = "America/Chicago" })
        };
        clear.Headers.TryAddWithoutValidation("If-Match", after.RowVersion);
        (await client.SendAsync(clear)).StatusCode.ShouldBe(HttpStatusCode.NoContent);
        var cleared = await client.GetFromJsonAsync<StationDetail>($"{Base}/stations/{id}");
        cleared!.GeoCoordinates.ShouldBeNull();
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("Unknown/Station")]
    [InlineData("Arab Standard Time")]
    public async Task Create_requires_valid_iana_time_zone(string? timeZoneId)
    {
        var client = await factory.CreateAuthenticatedAdminClientAsync();
        var countryId = await EnsureActiveCountryAsync(client);
        var iata = await UnusedIataAsync(client);
        var response = await client.PostAsJsonAsync($"{Base}/stations", new
        {
            iataCode = iata, icaoCode = (string?)null, name = "Station", city = (string?)null,
            countryId, timeZoneId
        });
        response.StatusCode.ShouldBe(HttpStatusCode.BadRequest);
    }

    [Theory]
    [InlineData(true, false, HttpStatusCode.BadRequest)]
    [InlineData(false, true, HttpStatusCode.BadRequest)]
    [InlineData(true, true, HttpStatusCode.Created)]
    public async Task Create_requires_both_coordinate_properties_and_accepts_zero(
        bool includeLatitude, bool includeLongitude, HttpStatusCode expectedStatus)
    {
        var client = await factory.CreateAuthenticatedAdminClientAsync();
        var countryId = await EnsureActiveCountryAsync(client);
        var iata = await UnusedIataAsync(client);
        var coordinates = new Dictionary<string, decimal>();
        if (includeLatitude)
            coordinates["latitude"] = 0m;
        if (includeLongitude)
            coordinates["longitude"] = 0m;

        var response = await client.PostAsJsonAsync($"{Base}/stations", new
        {
            iataCode = iata, icaoCode = (string?)null, name = "Station", city = (string?)null,
            countryId, timeZoneId = "Asia/Riyadh", geoCoordinates = coordinates
        });

        response.StatusCode.ShouldBe(expectedStatus);
        if (expectedStatus == HttpStatusCode.Created)
        {
            var id = await response.Content.ReadFromJsonAsync<Guid>();
            var detail = await client.GetFromJsonAsync<StationDetail>($"{Base}/stations/{id}");
            detail!.GeoCoordinates.ShouldBe(new GeoCoordinatesDetail(0m, 0m));
        }
    }

    private sealed record TimeZoneOption(string Id, string DisplayName);

    [Fact]
    public async Task Time_zone_options_include_required_default_and_station_zone()
    {
        var client = await factory.CreateAuthenticatedAdminClientAsync();
        var options = await client.GetFromJsonAsync<List<TimeZoneOption>>($"{Base}/stations/time-zones");

        options.ShouldNotBeNull();
        options.ShouldContain(option => option.Id == "Etc/UTC");
        options.ShouldContain(option => option.Id == "UTC");
        options.ShouldContain(option => option.Id == "Asia/Riyadh");
        options.ShouldAllBe(option => option.DisplayName.Contains(option.Id, StringComparison.Ordinal));
    }

    [Fact]
    public async Task Update_requires_time_zone_and_preserves_existing_station_when_omitted()
    {
        var client = await factory.CreateAuthenticatedAdminClientAsync();
        var countryId = await EnsureActiveCountryAsync(client);
        var iata = await UnusedIataAsync(client);
        var id = await CreateStationAsync(client, iata, countryId);
        var before = await client.GetFromJsonAsync<StationDetail>($"{Base}/stations/{id}");
        var request = new HttpRequestMessage(HttpMethod.Put, $"{Base}/stations/{id}")
        {
            Content = JsonContent.Create(new { iataCode = iata, icaoCode = (string?)null,
                name = "Unaccepted change", city = "City", countryId })
        };
        request.Headers.TryAddWithoutValidation("If-Match", before!.RowVersion);

        (await client.SendAsync(request)).StatusCode.ShouldBe(HttpStatusCode.BadRequest);
        var after = await client.GetFromJsonAsync<StationDetail>($"{Base}/stations/{id}");
        after!.TimeZoneId.ShouldBe("Asia/Riyadh");
        after.Name.ShouldBe(before.Name);
        after.RowVersion.ShouldBe(before.RowVersion);
    }

    private sealed record StaffItem(Guid Id, string FullName, string Email);

    [Fact]
    public async Task Create_station_with_staff_is_atomic()
    {
        var client = await factory.CreateAuthenticatedAdminClientAsync();
        var countryId = await EnsureActiveCountryAsync(client);
        var iata = await UnusedIataAsync(client);
        var manpowerTypeId = await CreateManpowerTypeAsync(client);

        var create = await client.PostAsJsonAsync($"{Base}/stations", new
        {
            iataCode = iata,
            icaoCode = (string?)null,
            name = "Atomic Station",
            city = "City",
            countryId,
            timeZoneId = "Asia/Riyadh",
            staff = new[]
            {
                new { fullName = "Staff One", employeeId = $"EMP-1-{iata}", email = $"one-{iata}@test.com", manpowerTypeId, employmentContract = (object?)null, workingDays = (string[]?)null, licenses = Array.Empty<object>(), portalAccessRoleId = (Guid?)null },
                new { fullName = "Staff Two", employeeId = $"EMP-2-{iata}", email = $"two-{iata}@test.com", manpowerTypeId, employmentContract = (object?)null, workingDays = (string[]?)null, licenses = Array.Empty<object>(), portalAccessRoleId = (Guid?)null }
            }
        });
        create.StatusCode.ShouldBe(HttpStatusCode.Created);
        var stationId = await create.Content.ReadFromJsonAsync<Guid>();

        var staff = await client.GetFromJsonAsync<PagedList<StaffItem>>($"{Base}/staff-members?stationId={stationId}&pageSize=100");
        staff!.Items.Count.ShouldBe(2);
    }

    [Fact]
    public async Task Create_station_with_invalid_staff_rolls_back_the_station()
    {
        var client = await factory.CreateAuthenticatedAdminClientAsync();
        var countryId = await EnsureActiveCountryAsync(client);
        var iata = await UnusedIataAsync(client);

        // One child references a non-existent manpower type; the whole create must fail and persist nothing.
        var create = await client.PostAsJsonAsync($"{Base}/stations", new
        {
            iataCode = iata,
            icaoCode = (string?)null,
            name = "Rollback Station",
            city = "City",
            countryId,
            timeZoneId = "Asia/Riyadh",
            staff = new[]
            {
                new { fullName = "Bad Staff", employeeId = $"EMP-BAD-{iata}", email = $"bad-{iata}@test.com", manpowerTypeId = Guid.NewGuid(), employmentContract = (object?)null, workingDays = (string[]?)null, licenses = Array.Empty<object>(), portalAccessRoleId = (Guid?)null }
            }
        });
        create.StatusCode.ShouldBeOneOf(HttpStatusCode.NotFound, HttpStatusCode.BadRequest);

        // The station must not exist (the failed nested create rolled back).
        var stations = await client.GetFromJsonAsync<PagedList<StationItem>>($"{Base}/stations?pageSize=100&search={iata}");
        stations!.Items.ShouldNotContain(s => s.IataCode == iata);
    }

    private static async Task<Guid> CreateManpowerTypeAsync(HttpClient client)
    {
        var create = await client.PostAsJsonAsync($"{MasterDataApiFactory.Base}/manpower-types",
            new { name = $"MT {Guid.NewGuid():N}", description = (string?)null });
        create.StatusCode.ShouldBe(HttpStatusCode.Created);
        return await create.Content.ReadFromJsonAsync<Guid>();
    }

    private static async Task<Guid> CreateStationAsync(HttpClient client, string iata, Guid countryId)
    {
        var create = await client.PostAsJsonAsync($"{Base}/stations",
            new { iataCode = iata, icaoCode = (string?)null, name = $"Station {iata}", city = "City", countryId, timeZoneId = "Asia/Riyadh" });
        create.StatusCode.ShouldBe(HttpStatusCode.Created);
        return await create.Content.ReadFromJsonAsync<Guid>();
    }

    private static async Task<Guid> EnsureActiveCountryAsync(HttpClient client) => await CreateCountryAsync(client);

    private static async Task<Guid> CreateCountryAsync(HttpClient client)
    {
        var code = await UnusedCountryCodeAsync(client);
        var create = await client.PostAsJsonAsync($"{MasterDataApiFactory.Base}/countries",
            new { name = $"Country {code}", isoCode = code });
        create.StatusCode.ShouldBe(HttpStatusCode.Created);
        return await create.Content.ReadFromJsonAsync<Guid>();
    }

    private static async Task<string> UnusedIataAsync(HttpClient client)
    {
        var used = await CollectAsync<StationItem>(client, $"{Base}/stations", s => s.IataCode);
        const string letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ";
        foreach (var a in letters)
            foreach (var b in letters)
                foreach (var c in letters)
                {
                    var code = $"{a}{b}{c}";
                    if (used.Add(code))
                        return code;
                }
        throw new InvalidOperationException("No unused IATA code remains.");
    }

    private static async Task<string> UnusedCountryCodeAsync(HttpClient client)
    {
        var used = await CollectAsync<CountryItem>(client, $"{MasterDataApiFactory.Base}/countries", c => c.IsoCode);
        const string letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ";
        foreach (var a in letters)
            foreach (var b in letters)
            {
                var code = $"{a}{b}";
                if (used.Add(code))
                    return code;
            }
        throw new InvalidOperationException("No unused ISO code remains.");
    }

    private static async Task<HashSet<string>> CollectAsync<T>(HttpClient client, string path, Func<T, string> selector)
    {
        var used = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        const int pageSize = 100;
        var page = 1;
        long total;
        do
        {
            var list = await client.GetFromJsonAsync<PagedList<T>>($"{path}?page={page}&pageSize={pageSize}");
            foreach (var item in list!.Items)
                used.Add(selector(item));
            total = list.TotalCount;
            page++;
        }
        while ((page - 1) * pageSize < total);
        return used;
    }

    private sealed record CountryItem(Guid Id, string Name, string IsoCode, bool IsActive);
}
