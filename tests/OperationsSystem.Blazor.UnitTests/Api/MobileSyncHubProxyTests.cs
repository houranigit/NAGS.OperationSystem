using System.Net;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Http.Connections;
using Microsoft.AspNetCore.SignalR;
using Microsoft.AspNetCore.SignalR.Client;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;
using OperationsSystem.Blazor.Api;
using Shouldly;

namespace OperationsSystem.Blazor.UnitTests.Api;

public sealed class MobileSyncHubProxyTests
{
    [Fact]
    public async Task Mobile_sync_forwards_authorization_on_negotiate_and_websocket_upgrade()
    {
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(20));
        var apiBuilder = LoopbackHost();
        apiBuilder.Services.AddSignalR();
        await using var api = apiBuilder.Build();
        api.Use(async (context, next) =>
        {
            if (context.Request.Headers.Authorization != "Bearer sample")
            {
                context.Response.StatusCode = StatusCodes.Status401Unauthorized;
                return;
            }
            await next(context);
        });
        api.MapHub<TestHub>("/hubs/mobile-sync");
        await api.StartAsync(timeout.Token);

        var portalBuilder = LoopbackHost();
        portalBuilder.Services.AddApiProxyHttpClient();
        portalBuilder.Services.AddSingleton(Options.Create(new ApiProxyOptions { BaseUrl = api.Urls.Single() }));
        await using var portal = portalBuilder.Build();
        portal.UseWebSockets();
        portal.MapMobileSyncHubProxy();
        await portal.StartAsync(timeout.Token);

        var hub = portal.Urls.Single() + "/hubs/mobile-sync";
        using var client = new HttpClient();
        using var anonymous = await client.PostAsync(hub + "/negotiate?negotiateVersion=1", null, timeout.Token);
        anonymous.StatusCode.ShouldBe(HttpStatusCode.Unauthorized);

        await using var connection = new HubConnectionBuilder()
            .WithUrl(hub, options =>
            {
                options.Transports = HttpTransportType.WebSockets;
                options.AccessTokenProvider = () => Task.FromResult<string?>("sample");
            })
            .Build();
        await connection.StartAsync(timeout.Token);
        (await connection.InvokeAsync<string>("Echo", "change", timeout.Token)).ShouldBe("change");
    }

    private static WebApplicationBuilder LoopbackHost()
    {
        var builder = WebApplication.CreateSlimBuilder();
        builder.Logging.ClearProviders();
        builder.WebHost.ConfigureKestrel(options => options.Listen(IPAddress.Loopback, 0));
        return builder;
    }

    public sealed class TestHub : Hub
    {
        public string Echo(string value) => value;
    }
}
