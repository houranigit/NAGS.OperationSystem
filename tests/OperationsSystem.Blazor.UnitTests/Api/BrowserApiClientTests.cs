using System.Text.Json;
using Microsoft.JSInterop;
using OperationsSystem.Blazor.Client.Api;
using OperationsSystem.Blazor.Client.Auth;
using OperationsSystem.Blazor.Client.State;
using Shouldly;

namespace OperationsSystem.Blazor.UnitTests.Api;

public sealed class BrowserApiClientTests
{
    [Fact]
    public async Task Ata_chapter_status_updates_send_row_version_in_the_concurrency_header()
    {
        var runtime = new CapturingDownloadJsRuntime();
        var masterData = new MasterDataApiClient(NewClient(runtime));
        var id = Guid.NewGuid();

        await masterData.SetAtaChapterActiveAsync(id, false, "chapter-version");

        runtime.Arguments![0].ShouldBe("POST");
        runtime.Arguments[1].ShouldBe($"/masterdata/ata-chapters/{id}/deactivate");
        runtime.Arguments[2].ShouldBeNull();
        runtime.Arguments[5].ShouldBe("chapter-version");

        await masterData.SetAtaChapterCategoryActiveAsync(id, true, "category-version");

        runtime.Arguments[1].ShouldBe($"/masterdata/ata-chapter-categories/{id}/activate");
        runtime.Arguments[2].ShouldBeNull();
        runtime.Arguments[5].ShouldBe("category-version");
    }

    [Fact]
    public async Task GetAsync_returns_null_for_nullable_response_when_body_is_empty()
    {
        var api = NewClient(new StubJsRuntime(""));

        var result = await api.GetAsync<FlightDetail?>($"/operations/flights/{Guid.NewGuid()}");

        result.ShouldBeNull();
    }

    [Fact]
    public async Task Station_staff_ad_hoc_creation_requests_portal_scoped_duplicate_details()
    {
        var runtime = new CapturingDownloadJsRuntime();
        var operations = new OperationsApiClient(NewClient(runtime));
        var id = Guid.NewGuid();

        await operations.CreateAdHocFlightAsync(id, new AdHocFlightDetails(Guid.NewGuid(), "RJ", "123", null, null, null), CancellationToken.None);

        runtime.Arguments![1].ShouldBe($"/operations/flights/mobile/adhoc/{id}?portal=true");
    }

    [Fact]
    public async Task Import_previews_distinguish_nearby_warnings_from_blocked_rows_and_preserve_the_ready_selection_when_confirmed()
    {
        var runtime = new CapturingDownloadJsRuntime
        {
            Response = """
                {"readyToken":"selection","arrivalWarningConfirmation":"reviewed","rows":[
                    {"row":2,"customerCode":"5Y","arrivalFlightNumber":"0012","departureFlightNumber":"0034",
                     "issues":[{"code":"Operations.Flight.NearbyArrival"}]},
                    {"row":3,"issues":[{"code":"Operations.FlightImport.DuplicateExisting"}]}
                ]}
                """
        };
        var operations = new OperationsApiClient(NewClient(runtime));
        byte[] workbook = [1, 2, 3];
        var preview = await operations.PreviewFlightScheduleAsync(workbook, "test.xlsx", CancellationToken.None);
        runtime.Arguments![7].ShouldBeNull();
        preview.Rows[0].CustomerCode.ShouldBe("5Y");
        preview.Rows[0].ArrivalFlightNumber.ShouldBe("0012");
        preview.Rows[0].DepartureFlightNumber.ShouldBe("0034");
        preview.Rows[0].NeedsCorrection.ShouldBeFalse();
        preview.Rows[1].NeedsCorrection.ShouldBeTrue();

        runtime.Response = """{"createdCount":1,"importedRows":[2],"issues":[]}""";
        await operations.ImportReadyFlightScheduleRowsAsync(workbook, "test.xlsx", preview.ReadyToken!,
            preview.ArrivalWarningConfirmation, CancellationToken.None);
        var fields = Assert.IsAssignableFrom<IReadOnlyDictionary<string, string>>(runtime.Arguments[7]);
        fields["readyToken"].ShouldBe("selection");
        fields["arrivalWarningConfirmation"].ShouldBe("reviewed");

        await operations.ImportFlightScheduleAsync(workbook, "test.xlsx", "whole-workbook", CancellationToken.None);
        fields = Assert.IsAssignableFrom<IReadOnlyDictionary<string, string>>(runtime.Arguments[7]);
        fields.ContainsKey("readyToken").ShouldBeFalse();
        fields["arrivalWarningConfirmation"].ShouldBe("whole-workbook");
    }

    [Fact]
    public async Task Flight_grid_query_preserves_filters_and_sort()
    {
        var runtime = new CapturingDownloadJsRuntime { Response = "{\"items\":[],\"page\":1,\"pageSize\":25,\"totalCount\":0}" };
        var operations = new OperationsApiClient(NewClient(runtime));
        var stationId = Guid.NewGuid();
        var creatorId = Guid.NewGuid();
        var fromUtc = DateTimeOffset.Parse("2026-10-30T05:00:00Z");

        await operations.GetFlightsAsync(1, 25, "123 & 456", stationId, fromUtc: fromUtc, sort: "sta desc", createdByUserId: creatorId);

        var filters = $"&search=123%20%26%20456&stationId={stationId}&createdByUserId={creatorId}" +
            "&fromUtc=2026-10-30T05%3A00%3A00.0000000%2B00%3A00&sort=sta%20desc";
        runtime.Arguments![1].ShouldBe("/operations/flights?page=1&pageSize=25" + filters);

        await operations.DownloadFlightsExportAsync("csv", "123 & 456", stationId, null, null, fromUtc, null,
            "sta desc", null, null, createdByUserId: creatorId);
        runtime.Arguments![0].ShouldBe("/operations/flights/export?format=csv" + filters);
    }

    [Fact]
    public async Task Calendar_streams_large_results_after_refreshing_an_expired_session()
    {
        var start = DateTimeOffset.Parse("2026-12-14T00:00:00Z");
        var expected = Enumerable.Range(1, 1200)
            .Select(i => new CalendarFlight(Guid.NewGuid(), $"AB{i}", "Test airline", "JED", "Jeddah",
                "Asia/Riyadh", "Scheduled", false, false, false, start.AddMinutes(i), start.AddMinutes(i + 60)))
            .ToArray();
        var runtime = new CalendarJsRuntime(JsonSerializer.SerializeToUtf8Bytes(expected, JsonSerializerOptions.Web));
        runtime.Length.ShouldBeGreaterThan(256 * 1024);
        var operations = new OperationsApiClient(NewClient(runtime));

        var flights = await operations.GetCalendarAsync(start, start.AddDays(1));

        runtime.RefreshCount.ShouldBe(1);
        Assert.Equal(expected, flights);
    }

    [Fact]
    public async Task Change_user_access_forwards_role_and_row_version()
    {
        var runtime = new CapturingDownloadJsRuntime();
        var identity = new IdentityApiClient(NewClient(runtime));
        var userId = Guid.NewGuid();
        var roleId = Guid.NewGuid();

        await identity.ChangeUserAccessAsync(
            userId,
            new AssignRoleRequest(roleId),
            "user-row-version");

        runtime.Identifier.ShouldBe("operationsSystem.api.request");
        runtime.Arguments.ShouldNotBeNull();
        runtime.Arguments![0].ShouldBe("PUT");
        runtime.Arguments[1].ShouldBe($"/identity/users/{userId}/role");
        ((AssignRoleRequest)runtime.Arguments[2]!).RoleId.ShouldBe(roleId);
        runtime.Arguments[5].ShouldBe("user-row-version");
    }

    [Fact]
    public async Task Direct_refresh_retries_once_when_another_tab_consumed_the_predecessor()
    {
        var runtime = new ConsumedThenSuccessJsRuntime();
        var api = NewClient(runtime);

        var token = await api.PostAsync<object, AccessTokenResponse>(
            "/identity/auth/refresh",
            new { });

        token.AccessToken.ShouldBe("successor-access-token");
        runtime.CallCount.ShouldBe(2);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Portal_work_saves_send_signatures_and_attachments_as_base64_json(bool returnToRamp)
    {
        var runtime = new CapturingDownloadJsRuntime { Response = "{}" };
        var operations = new OperationsApiClient(NewClient(runtime));
        var flightId = Guid.NewGuid();
        var occurrenceId = Guid.NewGuid();
        var start = new DateTimeOffset(2026, 11, 22, 10, 0, 0, TimeSpan.Zero);
        var end = start.AddHours(1);
        byte[] signature = [0x89, 0x50, 0x4e, 0x47];
        byte[] attachment = [0x00, 0x10, 0xff];
        var service = new PortalServiceChange(Guid.NewGuid(),
            new(Guid.NewGuid(), start, end, null, null, [],
                [new(Guid.NewGuid(), 0, "photo.png", "image/png", attachment)]));

        if (returnToRamp)
        {
            await operations.SavePortalReturnToRampAsync(flightId, occurrenceId,
                new(new(start, null), new(end, null, signature, end, false), [service], []), "flight-version");
        }
        else
        {
            await operations.SavePortalFlightWorkAsync(flightId,
                new(null, new(end, signature, end, null, false, null), [service], []), "flight-version");
        }

        runtime.Identifier.ShouldBe("operationsSystem.api.request");
        runtime.Arguments.ShouldNotBeNull();
        runtime.Arguments![0].ShouldBe("PUT");
        var route = returnToRamp ? $"returns-to-ramp/{occurrenceId}" : "batch";
        runtime.Arguments[1].ShouldBe($"/operations/flights/{flightId}/operations/{route}");
        runtime.Arguments[5].ShouldBe("flight-version");
        var body = runtime.Arguments[2].ShouldBeOfType<JsonElement>();
        body.GetProperty("departure").GetProperty("signatureContent").GetString().ShouldBe(Convert.ToBase64String(signature));
        body.GetProperty(returnToRamp ? "services" : "serviceChanges")[0].GetProperty("input")
            .GetProperty("attachments")[0].GetProperty("content").GetString().ShouldBe(Convert.ToBase64String(attachment));
    }

    private static BrowserApiClient NewClient(IJSRuntime jsRuntime)
    {
        var tokenStore = new AuthTokenStore();
        var locale = new LocaleState(jsRuntime);
        var refresher = new ClientTokenRefresher(jsRuntime, tokenStore, locale);
        return new BrowserApiClient(jsRuntime, tokenStore, locale, refresher);
    }

    private sealed class StubJsRuntime(string response) : IJSRuntime
    {
        public ValueTask<TValue> InvokeAsync<TValue>(string identifier, object?[]? args) =>
            InvokeAsync<TValue>(identifier, CancellationToken.None, args);

        public ValueTask<TValue> InvokeAsync<TValue>(string identifier, CancellationToken cancellationToken, object?[]? args)
        {
            if (typeof(TValue) == typeof(string))
                return ValueTask.FromResult((TValue)(object)response);

            throw new InvalidOperationException($"Unexpected JS interop return type {typeof(TValue).Name}.");
        }
    }

    private sealed class CapturingDownloadJsRuntime : IJSRuntime, IJSStreamReference
    {
        public string? Identifier { get; private set; }
        public object?[]? Arguments { get; private set; }
        public string? Response { get; set; }
        public long Length => System.Text.Encoding.UTF8.GetByteCount(Response!);

        public ValueTask<Stream> OpenReadStreamAsync(long maxAllowedSize, CancellationToken cancellationToken) =>
            ValueTask.FromResult<Stream>(new MemoryStream(System.Text.Encoding.UTF8.GetBytes(Response!)));

        public ValueTask DisposeAsync() => ValueTask.CompletedTask;

        public ValueTask<TValue> InvokeAsync<TValue>(string identifier, object?[]? args) =>
            InvokeAsync<TValue>(identifier, CancellationToken.None, args);

        public ValueTask<TValue> InvokeAsync<TValue>(
            string identifier,
            CancellationToken cancellationToken,
            object?[]? args)
        {
            Identifier = identifier;
            Arguments = args;
            if (typeof(TValue) == typeof(IJSStreamReference))
                return ValueTask.FromResult((TValue)(object)this);
            return ValueTask.FromResult(typeof(TValue) == typeof(string) && Response is not null
                ? (TValue)(object)Response
                : default!);
        }
    }

    private sealed class CalendarJsRuntime(byte[] response) : IJSRuntime, IJSStreamReference
    {
        public int RefreshCount { get; private set; }
        public long Length => response.Length;

        public ValueTask<TValue> InvokeAsync<TValue>(string identifier, object?[]? args) =>
            InvokeAsync<TValue>(identifier, CancellationToken.None, args);

        public ValueTask<TValue> InvokeAsync<TValue>(string identifier, CancellationToken cancellationToken, object?[]? args)
        {
            identifier.ShouldBe("operationsSystem.api.request");
            if (args is ["POST", "/identity/auth/refresh", ..])
            {
                RefreshCount++;
                var token = new AccessTokenResponse("renewed", DateTimeOffset.UtcNow.AddMinutes(15));
                return ValueTask.FromResult((TValue)(object)JsonSerializer.Serialize(token));
            }

            if (args is not ["GET", string path, null, var accessToken, _, null, true] ||
                !path.StartsWith("/operations/flights/calendar?", StringComparison.Ordinal))
                throw new InvalidOperationException("Expected a streamed calendar request.");

            if (accessToken is not "renewed")
                throw new JSException("""{"status":401,"body":""}""");

            return ValueTask.FromResult((TValue)(object)this);
        }

        public ValueTask<Stream> OpenReadStreamAsync(long maxAllowedSize, CancellationToken cancellationToken)
        {
            Length.ShouldBeLessThanOrEqualTo(maxAllowedSize);
            return ValueTask.FromResult<Stream>(new MemoryStream(response));
        }

        public ValueTask DisposeAsync() => ValueTask.CompletedTask;
    }

    private sealed class ConsumedThenSuccessJsRuntime : IJSRuntime
    {
        public int CallCount { get; private set; }

        public ValueTask<TValue> InvokeAsync<TValue>(
            string identifier,
            object?[]? args) =>
            InvokeAsync<TValue>(
                identifier,
                CancellationToken.None,
                args);

        public ValueTask<TValue> InvokeAsync<TValue>(
            string identifier,
            CancellationToken cancellationToken,
            object?[]? args)
        {
            CallCount++;
            if (CallCount == 1)
            {
                var body = JsonSerializer.Serialize(new
                {
                    code = ClientTokenRefresher.ConsumedRefreshTokenProblemCode
                });
                var error = JsonSerializer.Serialize(new
                {
                    status = 401,
                    body
                });
                throw new JSException(error);
            }

            var response = JsonSerializer.Serialize(new AccessTokenResponse(
                "successor-access-token",
                DateTimeOffset.UtcNow.AddMinutes(15)));
            return ValueTask.FromResult((TValue)(object)response);
        }
    }
}
