using System.Text.Json;
using Microsoft.JSInterop;
using OperationsSystem.Blazor.Client.Api;
using OperationsSystem.Blazor.Client.Auth;
using OperationsSystem.Blazor.Client.State;
using Shouldly;

namespace OperationsSystem.Blazor.UnitTests.Auth;

public sealed class AuthSessionStartupTests
{
    [Fact]
    public async Task Concurrent_startup_refreshes_once_and_later_calls_stay_anonymous()
    {
        var runtime = new StartupRuntime();
        var (session, tokens) = CreateSession(runtime);
        var notifications = 0;
        session.StateChanged += () => notifications++;

        var first = session.InitializeAsync();
        var concurrent = session.InitializeAsync();
        try
        {
            runtime.Paths.ShouldBe(["/identity/auth/refresh"]);
            first.IsCompleted.ShouldBeFalse();
            concurrent.IsCompleted.ShouldBeFalse();
        }
        finally
        {
            runtime.RejectRefresh();
        }
        await Task.WhenAll(first, concurrent);
        await session.InitializeAsync();
        await session.InitializeAsync();

        session.Status.ShouldBe(AuthStatus.Anonymous);
        session.User.ShouldBeNull();
        tokens.AccessToken.ShouldBeNull();
        notifications.ShouldBe(1);
        runtime.Paths.ShouldBe(["/identity/auth/refresh"]);
    }

    [Fact]
    public async Task Explicit_sign_in_waits_for_pending_startup_without_starting_another_refresh()
    {
        var runtime = new StartupRuntime();
        var (session, tokens) = CreateSession(runtime);

        var startup = session.InitializeAsync();
        var signIn = session.LoginAsync(runtime.Profile.Email, "test-password");
        try
        {
            signIn.IsCompleted.ShouldBeFalse();
            runtime.Paths.ShouldBe(["/identity/auth/refresh"]);
        }
        finally
        {
            runtime.RejectRefresh();
        }

        await startup;
        (await signIn).ShouldBe(LoginOutcome.SignedIn);
        await session.InitializeAsync();

        session.Status.ShouldBe(AuthStatus.Authenticated);
        session.User?.Id.ShouldBe(runtime.Profile.Id);
        tokens.AccessToken.ShouldBe("signed-in-token");
        runtime.Paths.ShouldBe(["/identity/auth/refresh", "/identity/auth/login", "/identity/me"]);
    }

    private static (AuthSession Session, AuthTokenStore Tokens) CreateSession(IJSRuntime runtime)
    {
        var tokens = new AuthTokenStore();
        tokens.SetAccessToken("expired-token");
        var locale = new LocaleState(runtime);
        var refresher = new ClientTokenRefresher(runtime, tokens, locale);
        return (new AuthSession(new BrowserApiClient(runtime, tokens, locale, refresher), tokens, refresher), tokens);
    }

    private sealed class StartupRuntime : IJSRuntime
    {
        private readonly TaskCompletionSource _refreshResponse = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private static readonly JsonSerializerOptions JsonOptions = new(JsonSerializerDefaults.Web);

        public AuthenticatedUser Profile { get; } = new(Guid.NewGuid(), "employee@example.com", "Employee", Guid.NewGuid(),
            "Staff", UserTypes.StationStaff, Guid.NewGuid(), "MasterData", false, false, []);
        public List<string> Paths { get; } = [];

        public void RejectRefresh() => _refreshResponse.TrySetResult();

        public ValueTask<TValue> InvokeAsync<TValue>(string identifier, object?[]? args) =>
            InvokeAsync<TValue>(identifier, CancellationToken.None, args);

        public async ValueTask<TValue> InvokeAsync<TValue>(string identifier, CancellationToken cancellationToken, object?[]? args)
        {
            identifier.ShouldBe("operationsSystem.api.request");
            var path = (string)args![1]!;
            Paths.Add(path);

            if (path == "/identity/auth/refresh")
            {
                await _refreshResponse.Task.WaitAsync(cancellationToken);
                var body = JsonSerializer.Serialize(new { code = "Identity.Auth.RefreshTokenMissing" });
                throw new JSException(JsonSerializer.Serialize(new { status = 401, body }));
            }

            var json = path switch
            {
                "/identity/auth/login" => JsonSerializer.Serialize(
                    new LoginResponse(false, null, "signed-in-token", DateTimeOffset.UtcNow.AddMinutes(15)), JsonOptions),
                "/identity/me" => JsonSerializer.Serialize(Profile, JsonOptions),
                _ => throw new InvalidOperationException($"Unexpected path {path}.")
            };
            return (TValue)(object)json;
        }
    }
}
