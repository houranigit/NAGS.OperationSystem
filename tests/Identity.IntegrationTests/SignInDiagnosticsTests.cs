using System.Net;
using MediatR;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using Shouldly;

namespace Identity.IntegrationTests;

// Exercise the real production middleware without credentials, SQL or background processing.
public sealed class SignInDiagnosticsTests : IAsyncDisposable
{
    private readonly DirectoryInfo _directory = Directory.CreateTempSubdirectory();
    private readonly WebApplicationFactory<Program> _factory;

    public SignInDiagnosticsTests()
    {
        _factory = new WebApplicationFactory<Program>().WithWebHostBuilder(builder =>
        {
            builder.UseEnvironment("Production");
            builder.UseSetting("Security:TrustedProxies:0", "192.0.2.10");
            builder.UseSetting("Security:RateLimit:AnonymousAuthPermitLimit", "1");
            builder.UseSetting("Security:RateLimit:AnonymousAuthWindowSeconds", "60");
            builder.UseSetting("Logging:SignInLogDirectory", _directory.FullName);
            builder.UseSetting("DataProtection:KeyRingPath", Path.Combine(_directory.FullName, "keys"));
            builder.UseSetting("Identity:Jwt:SigningKey", Guid.NewGuid().ToString("N"));
            builder.UseSetting("Identity:Admin:Password", Guid.NewGuid().ToString("N") + "Aa1!");
            builder.UseSetting("Database:ApplyMigrationsOnStartup", "false");
            builder.UseSetting("Messaging:OutboxDispatchEnabled", "false");
            builder.UseSetting("Notifications:Fcm:Enabled", "false");
            builder.UseSetting("Notifications:Fcm:Required", "false");
            builder.UseSetting("EmailSettings:EnableEmailNotifications", "false");
            builder.UseSetting("Operations:FlightReminders:Enabled", "false");
            builder.UseSetting("Operations:FlightAutoClose:Enabled", "false");
            builder.UseSetting("OpenTelemetry:Enabled", "false");
        });
    }

    [Theory]
    [InlineData("127.0.0.1")]
    [InlineData("::1")]
    [InlineData("192.0.2.10")]
    public async Task Portal_clients_have_independent_limits_and_refresh_cannot_exhaust_login(string proxy)
    {
        const string client = "192.0.2.20";
        (await Post(proxy, client, "refresh")).StatusCode.ShouldBe(401);
        (await Post(proxy, client, "mobile/refresh")).StatusCode.ShouldBe(429);

        // Empty login requests reach model binding (400) when the limiter admits them.
        (await Post(proxy, client, "login")).StatusCode.ShouldBe(400);
        var limited = await Post(proxy, "::ffff:192.0.2.20", "login");
        limited.StatusCode.ShouldBe(429);
        int.Parse(limited.Headers.RetryAfter.ToString()).ShouldBeInRange(1, 60);
        (await Post(proxy, "192.0.2.21", "login")).StatusCode.ShouldBe(400);
        (await Post(proxy, "2001:db8::11", "login")).StatusCode.ShouldBe(400);
        (await Post(proxy, "2001:db8::12", "login")).StatusCode.ShouldBe(400);

        var id = limited.Headers["X-Request-ID"].ToString();
        Guid.TryParseExact(id, "N", out _).ShouldBeTrue();
        var entries = ReadLog();
        var row = entries.Single(line => line.Contains(id));
        row.ShouldContain("/api/v1/identity/auth/login status=429");
        row.ShouldContain("retrySeconds=" + limited.Headers.RetryAfter);
        string.Join(" ", entries).ShouldNotContain(client);
    }

    [Fact]
    public async Task A_direct_client_cannot_change_its_limit_using_forwarded_headers()
    {
        const string direct = "192.0.2.30";
        (await Post(direct, "192.0.2.20", "login")).StatusCode.ShouldBe(400);
        (await Post(direct, "192.0.2.21", "mobile/login")).StatusCode.ShouldBe(429);
        (await Post("192.0.2.31", "192.0.2.21", "login")).StatusCode.ShouldBe(400);
    }

    [Fact]
    public async Task Profile_requests_are_searchable_and_unrelated_requests_are_excluded()
    {
        using var client = _factory.CreateClient();
        using var live = await client.GetAsync("/health/live");
        live.StatusCode.ShouldBe(HttpStatusCode.OK);
        using var profile = await client.GetAsync("/api/v1/identity/me");
        profile.StatusCode.ShouldBe(HttpStatusCode.Unauthorized);

        var entry = ReadLog().Single();
        entry.ShouldContain(profile.Headers.GetValues("X-Request-ID").Single());
        entry.ShouldContain("/api/v1/identity/me status=401");
    }

    [Fact]
    public async Task Handled_exception_preserves_support_reference_and_excludes_private_data()
    {
        string reference;
        await using (var failing = _factory.WithWebHostBuilder(builder => builder.ConfigureTestServices(services =>
            services.AddScoped<ISender>(_ => throw new TimeoutException("private-exception")))))
        {
            using var client = failing.CreateClient();
            client.DefaultRequestHeaders.Add("X-Request-ID", "private-request");
            client.DefaultRequestHeaders.Add("X-Correlation-ID", "private-correlation");
            using var response = await client.PostAsync("/api/v1/identity/auth/refresh?source=private-query", null);
            response.StatusCode.ShouldBe(HttpStatusCode.InternalServerError);
            response.Headers.GetValues("X-Correlation-ID").Single().ShouldBe("private-correlation");
            reference = response.Headers.GetValues("X-Request-ID").Single();
            Guid.TryParseExact(reference, "N", out _).ShouldBeTrue();
        }

        var entry = ReadLog().Single();
        entry.ShouldContain(reference);
        entry.ShouldContain("status=500");
        entry.ShouldContain("error=TimeoutException");
        entry.ShouldNotContain("private-");
    }

    private async Task<HttpResponse> Post(string peer, string forwarded, string route)
    {
        var result = await _factory.Server.SendAsync(context =>
        {
            context.Connection.RemoteIpAddress = IPAddress.Parse(peer);
            context.Request.Method = HttpMethods.Post;
            context.Request.Path = "/api/v1/identity/auth/" + route;
            context.Request.Headers["X-Forwarded-For"] = forwarded;
        });
        await result.Response.Body.CopyToAsync(Stream.Null);
        return result.Response;
    }

    private string[] ReadLog() =>
        _directory.GetFiles("sign-in-*.log").SelectMany(file => File.ReadLines(file.FullName)).ToArray();

    public async ValueTask DisposeAsync()
    {
        await _factory.DisposeAsync();
        _directory.Delete(recursive: true);
    }
}
