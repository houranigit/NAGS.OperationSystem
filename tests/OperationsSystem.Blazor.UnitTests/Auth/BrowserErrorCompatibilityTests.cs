using System.Text.Encodings.Web;
using System.Text.Json;
using Microsoft.JSInterop;
using OperationsSystem.Blazor.Client.Api;
using OperationsSystem.Blazor.Client.Auth;
using OperationsSystem.Blazor.Client.Localization;
using OperationsSystem.Blazor.Client.Pages;
using OperationsSystem.Blazor.Client.State;
using Shouldly;

namespace OperationsSystem.Blazor.UnitTests.Auth;

public sealed class BrowserErrorCompatibilityTests
{
    private static readonly JsonSerializerOptions BrowserJson = new()
    {
        Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping
    };

    public static TheoryData<string> BrowserStacks => new()
    {
        "",
        "\nError: API request failed\n    at execute (http://portal/js/api-client.js:100:15)",
        "\n@http://127.0.0.1:5172/js/api-client.gxl91o44am.js:83:24",
        "\nexecute@http://portal/js/api-client.js:100:24\nasyncFunctionResume@[native code]",
        "\nexecute@http://portal/js/api-client.js:100:15\nrequest@http://portal/js/api-client.js:123:18"
    };

    [Theory]
    [MemberData(nameof(BrowserStacks))]
    public void Api_error_details_survive_browser_specific_exception_stacks(string stack)
    {
        const string body = "{\"detail\":\"A {brace} and \\\"quoted\\\" value\\nremain intact\",\"code\":\"Identity.Auth.RefreshTokenMissing\"}";
        var message = ApiError(401, body, stack);

        var parsed = BrowserApiClient.TryReadApiError(message, out var error);

        parsed.ShouldBeTrue();
        error.ShouldNotBeNull();
        error.StatusCode.ShouldBe(401);
        error.ResponseBody.ShouldBe(body);
    }

    [Theory]
    [MemberData(nameof(BrowserStacks))]
    public async Task Fresh_browser_without_refresh_cookie_finishes_authorization_as_anonymous(string stack)
    {
        var runtime = new QueuedJsRuntime(new JSException(ApiError(
            401,
            "{\"code\":\"Identity.Auth.RefreshTokenMissing\"}",
            stack)));
        var tokenStore = new AuthTokenStore();
        tokenStore.SetAccessToken("stale-access-token");
        var locale = new LocaleState(runtime);
        var refresher = new ClientTokenRefresher(runtime, tokenStore, locale);
        var auth = new AuthSession(new BrowserApiClient(runtime, tokenStore, locale, refresher), tokenStore, refresher);
        using var provider = new PortalAuthStateProvider(auth);

        var state = await provider.GetAuthenticationStateAsync();

        state.User.Identity!.IsAuthenticated.ShouldBeFalse();
        auth.Status.ShouldBe(AuthStatus.Anonymous);
        auth.User.ShouldBeNull();
        tokenStore.AccessToken.ShouldBeNull();
        runtime.Paths.ShouldBe(["/identity/auth/refresh"]);
    }

    [Theory]
    [InlineData("TypeError: Load failed")]
    [InlineData("{not valid JSON}")]
    [InlineData("{}")]
    [InlineData("{\"status\":401}")]
    [InlineData("{\"status\":\"401\",\"body\":\"missing cookie\"}")]
    [InlineData("{\"status\":401,\"body\":{}}")]
    [InlineData("{\"status\":2147483648,\"body\":\"missing cookie\"}")]
    [InlineData("{\"status\":401,\"body\":\"unterminated")]
    public void Unrelated_or_malformed_js_errors_are_not_mistaken_for_api_errors(string message)
    {
        var parsed = BrowserApiClient.TryReadApiError(message, out var error);

        parsed.ShouldBeFalse();
        error.ShouldBeNull();
    }

    [Theory]
    [InlineData("/identity/auth/login", false)]
    [InlineData("/identity/auth/login/mfa", true)]
    public async Task Rejected_credentials_are_not_replayed_or_followed_by_refresh(string path, bool mfa)
    {
        var runtime = new QueuedJsRuntime(new JSException(ApiError(401, "{}", "")));
        var tokens = new AuthTokenStore();
        var locale = new LocaleState(runtime);
        var api = new BrowserApiClient(runtime, tokens, locale, new ClientTokenRefresher(runtime, tokens, locale));

        var error = await Should.ThrowAsync<ApiException>(() => api.PostAsync(path, new { }));

        runtime.Paths.ShouldBe([path]);
        Login.SignInError(error, mfa, UiStrings.Auth).ShouldBe(mfa ? UiStrings.Auth.InvalidMfaCode : UiStrings.Auth.InvalidCredentials);
    }

    [Theory]
    [MemberData(nameof(BrowserStacks))]
    public void Throttling_includes_server_delay_and_only_a_short_support_reference(string stack)
    {
        var message = JsonSerializer.Serialize(new
        {
            status = 429,
            body = "Internal details",
            requestId = "ab0123456789abcdef0123456789abcd",
            retryAfter = "17"
        }) + stack;

        BrowserApiClient.TryReadApiError(message, out var error).ShouldBeTrue();

        var expected = UiStrings.Auth.SignInRetryAfter(17) + " " + UiStrings.Auth.SupportReference("ab0123456789");
        Login.SignInError(error!, false, UiStrings.Auth).ShouldBe(expected);
        Login.SignInError(error!, true, UiStrings.Auth).ShouldBe(expected);
    }

    [Fact]
    public void Sign_in_keeps_the_selected_language_when_another_session_uses_a_different_language()
    {
        var english = new UiStrings.AuthStrings(UiText.English);
        var arabic = new UiStrings.AuthStrings(UiText.Arabic);
        var error = new ApiException(429, "", retryAfterSeconds: 17);

        english.SignInButton.ShouldBe("Sign in");
        arabic.SignInButton.ShouldBe("تسجيل الدخول");
        Login.SignInError(error, true, arabic).ShouldContain("بعد 17 ثانية");
        Login.SignInError(error, false, english).ShouldContain("in 17 seconds");
    }

    [Fact]
    public void Invalid_headers_and_error_details_are_not_displayed_during_sign_in()
    {
        const string message = """{"status":429,"body":"Internal details","requestId":"untrusted","retryAfter":"-1"}""";

        BrowserApiClient.TryReadApiError(message, out var error).ShouldBeTrue();

        Login.SignInError(error!, false, UiStrings.Auth).ShouldBe(UiStrings.Auth.SignInRateLimited);
    }

    [Fact]
    public void Sign_in_distinguishes_service_connectivity_timeout_and_account_failures()
    {
        var locked = new ApiException(401, """{"code":"Identity.Auth.LockedOut"}""");
        Login.SignInError(locked, false, UiStrings.Auth).ShouldBe(UiStrings.Auth.AccountLocked);
        Login.SignInError(new ApiException(400, ""), true, UiStrings.Auth).ShouldBe(UiStrings.Auth.InvalidMfaCode);
        Login.SignInError(new ApiException(0, ""), false, UiStrings.Auth).ShouldBe(UiStrings.Auth.SignInConnection);
        Login.SignInError(new ApiException(504, ""), true, UiStrings.Auth).ShouldBe(UiStrings.Auth.SignInTimeout);
        Login.SignInError(new ApiException(503, "Internal details"), false, UiStrings.Auth).ShouldBe(UiStrings.Auth.SignInUnavailable);
    }

    [Fact]
    public async Task Safari_consumed_refresh_error_retries_with_the_successor_cookie()
    {
        var runtime = new QueuedJsRuntime(
            new JSException(ApiError(
                401,
                JsonSerializer.Serialize(new { code = ClientTokenRefresher.ConsumedRefreshTokenProblemCode }),
                "\nexecute@http://portal/js/api-client.js:100:24\nasyncFunctionResume@[native code]")),
            JsonSerializer.Serialize(new AccessTokenResponse("successor-access-token", DateTimeOffset.UtcNow.AddMinutes(15))));
        var tokenStore = new AuthTokenStore();
        var locale = new LocaleState(runtime);
        var refresher = new ClientTokenRefresher(runtime, tokenStore, locale);
        var api = new BrowserApiClient(runtime, tokenStore, locale, refresher);

        var token = await api.PostAsync<object, AccessTokenResponse>("/identity/auth/refresh", new { });

        token.AccessToken.ShouldBe("successor-access-token");
        runtime.Paths.ShouldBe(["/identity/auth/refresh", "/identity/auth/refresh"]);
    }

    private static string ApiError(int status, string body, string stack) =>
        JsonSerializer.Serialize(new { status, body }, BrowserJson) + stack;

    private sealed class QueuedJsRuntime(params object[] results) : IJSRuntime
    {
        private readonly Queue<object> _results = new(results);

        public List<string> Paths { get; } = [];

        public ValueTask<TValue> InvokeAsync<TValue>(string identifier, object?[]? args) =>
            InvokeAsync<TValue>(identifier, CancellationToken.None, args);

        public ValueTask<TValue> InvokeAsync<TValue>(string identifier, CancellationToken cancellationToken, object?[]? args)
        {
            identifier.ShouldBe("operationsSystem.api.request");
            Paths.Add((string)args![1]!);
            var result = _results.Dequeue();
            if (result is Exception error)
                throw error;

            return ValueTask.FromResult((TValue)result);
        }
    }
}
