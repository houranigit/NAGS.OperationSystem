using System.Net;
using System.Text;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Http.Features;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;
using OperationsSystem.Blazor.Api;
using Shouldly;

namespace OperationsSystem.Blazor.UnitTests.Api;

public sealed class ApiProxyExtensionsTests
{
    [Theory]
    [InlineData("Connection")]
    [InlineData("Keep-Alive")]
    [InlineData("Proxy-Authenticate")]
    [InlineData("Proxy-Authorization")]
    [InlineData("TE")]
    [InlineData("Trailer")]
    [InlineData("Transfer-Encoding")]
    [InlineData("Upgrade")]
    public void IsHopByHopHeader_matches_standard_proxy_owned_headers(string headerName)
    {
        ApiProxyExtensions.IsHopByHopHeader(headerName).ShouldBeTrue();
    }

    [Theory]
    [InlineData("X-Trace-Id")]
    [InlineData("X-Upstream-Timeout")]
    public void IsHopByHopHeader_matches_headers_named_by_connection_header(string headerName)
    {
        var connectionHeaders = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "X-Trace-Id",
            "X-Upstream-Timeout"
        };

        ApiProxyExtensions.IsHopByHopHeader(headerName, connectionHeaders).ShouldBeTrue();
    }

    [Theory]
    [InlineData("Host")]
    [InlineData("Content-Length")]
    [InlineData("Connection")]
    public void IsProxyManagedRequestHeader_matches_request_headers_owned_by_the_proxy(string headerName)
    {
        ApiProxyExtensions.IsProxyManagedRequestHeader(headerName).ShouldBeTrue();
    }

    [Fact]
    public void IsProxyManagedRequestHeader_allows_end_to_end_headers()
    {
        ApiProxyExtensions.IsProxyManagedRequestHeader("Authorization").ShouldBeFalse();
        ApiProxyExtensions.IsProxyManagedRequestHeader("Content-Type").ShouldBeFalse();
    }

    [Theory]
    [InlineData("::ffff:192.0.2.20", "192.0.2.20")]
    [InlineData("2001:db8::7", "2001:db8::7")]
    [InlineData(null, null)]
    public async Task Proxy_forwards_only_the_observed_peer_and_preserves_the_api_rate_limit_response(
        string? peer, string? expected)
    {
        var context = PortalRequest("v1/identity/auth/login");
        context.Connection.RemoteIpAddress = peer is null ? null : IPAddress.Parse(peer);
        context.Request.Headers["x-FORWARDED-for"] = new[] { "192.0.2.10", "192.0.2.11" };
        context.Request.Headers.Connection = "X-Forwarded-For";
        context.Request.Headers["Forwarded"] = "for=192.0.2.12";
        context.Request.Headers["X-Real-IP"] = "192.0.2.13";
        context.Request.Headers["X-Request-ID"] = "client-supplied";
        var reference = Guid.NewGuid().ToString("N");
        using var upstream = new Upstream(request =>
        {
            var actual = request.Headers.TryGetValues("X-Forwarded-For", out var values) ? values.Single() : null;
            actual.ShouldBe(expected);
            request.Headers.Contains("Forwarded").ShouldBeFalse();
            request.Headers.Contains("X-Real-IP").ShouldBeFalse();
            request.Headers.Contains("X-Request-ID").ShouldBeFalse();
            var response = new HttpResponseMessage(HttpStatusCode.TooManyRequests);
            response.Headers.Add("X-Request-ID", reference);
            response.Headers.Add("Retry-After", "17");
            return response;
        });

        await SendAsync(context, upstream);

        context.Response.StatusCode.ShouldBe(429);
        context.Response.Headers.RetryAfter.ToString().ShouldBe("17");
        context.Response.Headers["X-Request-ID"].ToString().ShouldBe(reference);
    }

    [Theory]
    [InlineData("v1/identity/auth/login", 502)]
    [InlineData("v1/identity/auth/login/mfa", 504)]
    [InlineData("v1/identity/auth/refresh", 502)]
    [InlineData("v1/identity/me", 504)]
    public async Task Sign_in_transport_failures_return_a_safe_reference_that_matches_the_warning(string path, int status)
    {
        var context = PortalRequest(path);
        context.Request.QueryString = new QueryString("?detail=private-query");
        Exception failure = status == 504
            ? new TaskCanceledException("private-timeout")
            : new HttpRequestException("private-transport");
        using var upstream = new Upstream(_ => throw failure);
        using var logs = new WarningLog();

        await SendAsync(context, upstream, logs);

        context.Response.StatusCode.ShouldBe(status);
        var reference = context.Response.Headers["X-Request-ID"].ToString();
        Guid.TryParseExact(reference, "N", out _).ShouldBeTrue();
        logs.Warning.ShouldContain(reference);
        logs.Warning.ShouldNotContain("private-");
        var body = Encoding.UTF8.GetString(((MemoryStream)context.Response.Body).ToArray());
        body.ShouldNotBeEmpty();
        body.ShouldNotContain("private-");
    }

    [Fact]
    public async Task Client_cancellation_and_unrelated_routes_do_not_produce_sign_in_gateway_errors()
    {
        var login = PortalRequest("v1/identity/auth/login");
        login.RequestAborted = new CancellationToken(canceled: true);
        using var cancelled = new Upstream(_ => throw new OperationCanceledException(login.RequestAborted));
        await Should.ThrowAsync<OperationCanceledException>(() => SendAsync(login, cancelled));
        login.Response.Headers.ContainsKey("X-Request-ID").ShouldBeFalse();

        using var unavailable = new Upstream(_ => throw new HttpRequestException());
        await Should.ThrowAsync<HttpRequestException>(() => SendAsync(PortalRequest("v1/operations/flights"), unavailable));
    }

    private static DefaultHttpContext PortalRequest(string path)
    {
        var context = new DefaultHttpContext();
        context.Request.Method = path == "v1/identity/me" ? HttpMethods.Get : HttpMethods.Post;
        context.Request.RouteValues["path"] = path;
        context.Response.Body = new MemoryStream();
        return context;
    }

    private static Task SendAsync(HttpContext context, IHttpClientFactory upstream, ILoggerFactory? logs = null) =>
        ApiProxyExtensions.ProxyAsync(context, upstream, Options.Create(new ApiProxyOptions()), logs ?? NullLoggerFactory.Instance);

    private sealed class Upstream(Func<HttpRequestMessage, HttpResponseMessage> send) : HttpMessageHandler, IHttpClientFactory
    {
        public HttpClient CreateClient(string name) => new(this, disposeHandler: false);

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) =>
            Task.FromResult(send(request));
    }

    private sealed class WarningLog : ILoggerFactory, ILogger
    {
        public string Warning { get; private set; } = string.Empty;
        public ILogger CreateLogger(string categoryName) => this;
        public void AddProvider(ILoggerProvider provider) { }
        public void Dispose() { }
        public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
        public bool IsEnabled(LogLevel logLevel) => logLevel == LogLevel.Warning;
        public void Log<TState>(LogLevel logLevel, EventId eventId, TState state,
            Exception? exception, Func<TState, Exception?, string> formatter)
        {
            logLevel.ShouldBe(LogLevel.Warning);
            exception.ShouldBeNull();
            Warning = formatter(state, exception);
        }
    }

    [Fact]
    public void ApiProxyHttpClient_disables_handler_cookie_storage()
    {
        using var handler = ApiProxyHttpClient.CreatePrimaryHandler();

        var socketsHandler = handler.ShouldBeOfType<SocketsHttpHandler>();
        socketsHandler.UseCookies.ShouldBeFalse();
        socketsHandler.AllowAutoRedirect.ShouldBeFalse();
    }

    [Theory]
    [InlineData("operations/batch", 157_286_400L)]
    [InlineData("operations/returns-to-ramp/556ddd96-a407-4bd0-bb4c-02ebe795e518", 157_286_400L)]
    [InlineData("operations-batch", 157_286_400L)]
    [InlineData("returns-to-ramp/556ddd96-a407-4bd0-bb4c-02ebe795e518", 157_286_400L)]
    [InlineData("services/556ddd96-a407-4bd0-bb4c-02ebe795e518", 39_146_840L)]
    [InlineData("tasks/556ddd96-a407-4bd0-bb4c-02ebe795e518", 39_146_840L)]
    [InlineData("operations/cancellation", null)]
    [InlineData("operations/returns-to-ramp/invalid", null)]
    [InlineData("returns-to-ramp/invalid", null)]
    [InlineData("tasks/invalid", null)]
    [InlineData("services/556ddd96-a407-4bd0-bb4c-02ebe795e518/other", null)]
    public void Flight_upload_limits_match_the_mobile_and_portal_API_routes(string suffix, long? expected)
    {
        ApiProxyExtensions.FlightUploadJsonLimit($"v1/operations/flights/{Guid.NewGuid()}/{suffix}").ShouldBe(expected);
        ApiProxyExtensions.FlightUploadJsonLimit($"v1/operations/flights/invalid/{suffix}").ShouldBeNull();
    }

    [Theory]
    [InlineData("POST", "v1/identity/auth/mobile/login")]
    [InlineData("PUT", "v1/operations/flights/5cab7ecd-a547-47ea-9603-c603d1e5abe6/operations-batch")]
    public async Task Mobile_json_reaches_the_API_even_without_HTTP2_length_headers(string method, string path)
    {
        var context = PortalRequest(path);
        context.Request.Method = method;
        context.Request.Protocol = "HTTP/2";
        context.Features.Set<IHttpRequestBodyDetectionFeature>(new BodyPresent());
        context.Request.Body = new MemoryStream("{}"u8.ToArray());
        context.Request.ContentType = "application/json";
        if (method == HttpMethods.Put)
        {
            context.Request.Headers.Authorization = "Bearer sample";
            context.Request.Headers.IfMatch = "\"version\"";
        }

        using var upstream = new Upstream(request =>
        {
            request.Method.Method.ShouldBe(method);
            request.RequestUri!.AbsolutePath.ShouldBe($"/api/{path}");
            request.Content!.Headers.ContentType!.MediaType.ShouldBe("application/json");
            request.Headers.Authorization?.ToString().ShouldBe(context.Request.Headers.Authorization.ToString());
            request.Headers.IfMatch.ToString().ShouldBe(context.Request.Headers.IfMatch.ToString());
            return new HttpResponseMessage(HttpStatusCode.OK) { Content = request.Content };
        });

        await SendAsync(context, upstream);
        Encoding.UTF8.GetString(((MemoryStream)context.Response.Body).ToArray()).ShouldBe("{}");
    }

    private sealed class BodyPresent : IHttpRequestBodyDetectionFeature
    {
        public bool CanHaveBody => true;
    }

    [Fact]
    public void Notifications_hub_target_preserves_path_query_and_converts_to_websocket_scheme()
    {
        var context = new DefaultHttpContext();
        context.Request.RouteValues["path"] = "negotiate";
        context.Request.QueryString = new QueryString("?negotiateVersion=1&access_token=token");

        var httpTarget = ApiProxyExtensions.BuildNotificationsHubTargetUri(
            context,
            new ApiProxyOptions { BaseUrl = "https://api.example.test/" });
        var webSocketTarget = ApiProxyExtensions.ToWebSocketUri(httpTarget);

        httpTarget.ToString().ShouldBe("https://api.example.test/hubs/notifications/negotiate?negotiateVersion=1&access_token=token");
        webSocketTarget.ToString().ShouldBe("wss://api.example.test/hubs/notifications/negotiate?negotiateVersion=1&access_token=token");
    }

}
