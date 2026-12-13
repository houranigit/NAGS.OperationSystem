using System.Reflection;
using System.Text.Json;
using Microsoft.AspNetCore.Components;
using Microsoft.AspNetCore.Components.Web;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.JSInterop;
using OperationsSystem.Blazor.Client;
using OperationsSystem.Blazor.Client.Api;
using OperationsSystem.Blazor.Client.Auth;
using OperationsSystem.Blazor.Client.Features.Operations.Components;
using OperationsSystem.Blazor.Client.State;
using Shouldly;

namespace OperationsSystem.Blazor.UnitTests.Operations;

public sealed class PortalFlightAccessTests
{
    [Theory]
    [InlineData(false, true, true)]
    [InlineData(true, true, true)]
    [InlineData(true, false, true)]
    [InlineData(true, true, false)]
    public async Task Corrections_to_colleague_reports_follow_each_permission(bool unassigned, bool canSaveArrival, bool canSaveDeparture)
    {
        var colleague = new PortalStaffSnapshot(Guid.NewGuid(), "Colleague", "E2");
        var arrival = new DateTimeOffset(2026, 12, 1, 9, 0, 0, TimeSpan.Zero);
        var departure = arrival.AddHours(1);
        var details = Flight(unassigned) with
        {
            ArrivalSubmissions = [new(Guid.NewGuid(), colleague, arrival, Guid.NewGuid(), "A320", "HZ-100", null, colleague, null, true, arrival)],
            DepartureSubmissions = [new(Guid.NewGuid(), colleague, departure, colleague, null, true, departure, null, false)],
            CanSaveArrival = canSaveArrival,
            CanSaveDeparture = canSaveDeparture
        };

        foreach (var (step, heading, allowed) in new[] { (0, "Actual Arrival Details", canSaveArrival), (4, "Actual Departure Details", canSaveDeparture) })
        {
            var html = await RenderAsync<PortalFlightWorkDialog>(details, new()
            {
                [nameof(PortalFlightWorkDialog.FlightId)] = details.Id,
                [nameof(PortalFlightWorkDialog.InitialStep)] = step
            });

            html.ShouldContain(heading);
            html.ShouldContain(colleague.FullName);
            html.Contains("Unlock to update").ShouldBe(allowed);
        }
    }

    [Theory]
    [InlineData(-361, false)]
    [InlineData(-360, true)]
    [InlineData(360, true)]
    [InlineData(361, false)]
    public async Task Arrival_step_allows_six_elapsed_hours_either_side_of_sta_even_across_dst(int minutes, bool allowed)
    {
        var sta = new DateTimeOffset(2026, 3, 8, 6, 0, 0, TimeSpan.Zero);
        var details = Flight(unassigned: false) with { ScheduledArrivalUtc = sta, StationTimeZoneId = "America/Chicago" };
        var zone = StationTimeZone.FromId(details.StationTimeZoneId);
        var time = new PortalOperationTime(zone) { Local = zone.ToLocalDateTime(sta.AddMinutes(minutes)) };
        await using var dialog = new PortalFlightWorkDialog();
        const BindingFlags flags = BindingFlags.Instance | BindingFlags.NonPublic;
        var type = typeof(PortalFlightWorkDialog);
        type.GetField("flight", flags)!.SetValue(dialog, details);
        type.GetField("arrivalTime", flags)!.SetValue(dialog, time);
        type.GetField("aircraftTypeId", flags)!.SetValue(dialog, Guid.NewGuid());
        type.GetField("tailNumber", flags)!.SetValue(dialog, "HZ-100");

        type.GetMethod("NextStep", flags)!.Invoke(dialog, null);

        type.GetField("step", flags)!.GetValue(dialog).ShouldBe(allowed ? 1 : 0);
        var validation = (PortalFlightValidation)type.GetField("validation", flags)!.GetValue(dialog)!;
        validation.HasError("arrival-time").ShouldBe(!allowed);
    }

    [Fact]
    public async Task New_flight_allows_going_straight_to_resources_while_other_steps_follow_arrival()
    {
        var details = Flight(unassigned: true) with { CanSaveFlightResources = true };
        var html = await RenderAsync<PortalFlightWorkDialog>(details, new()
        {
            [nameof(PortalFlightWorkDialog.FlightId)] = details.Id
        });

        html.ShouldContain("Actual Arrival Details");
        html.ShouldContain("title=\"Services\" disabled");
        html.ShouldContain("title=\"Tasks\" disabled");
        html.ShouldContain("title=\"Resources\"");
        html.ShouldNotContain("title=\"Resources\" disabled");
        html.ShouldContain("title=\"Departure\" disabled");
    }

    [Theory]
    [InlineData(true, true, false, false)]
    [InlineData(false, true, false, false)]
    [InlineData(true, false, false, false)]
    [InlineData(true, true, true, false)]
    [InlineData(true, true, false, true)]
    public async Task Resource_only_work_order_shows_saved_rows_and_respects_edit_permissions(
        bool isFlight, bool allowed, bool viewOnly, bool locked)
    {
        var details = Flight(unassigned: false) with
        {
            IsFlight = isFlight,
            CanSaveFlightResources = allowed,
            ApprovalStatus = locked ? FlightApprovalStatuses.Approved : FlightApprovalStatuses.NotApproved,
            Tools = [Resource("Ladder")],
            Materials = [Resource("Grease")],
            GeneralSupports = [Resource("Transport")]
        };
        var html = await RenderAsync<PortalFlightWorkDialog>(details, new()
        {
            [nameof(PortalFlightWorkDialog.FlightId)] = details.Id,
            [nameof(PortalFlightWorkDialog.InitialStep)] = 3,
            [nameof(PortalFlightWorkDialog.ViewOnly)] = viewOnly
        });

        html.ShouldContain("Work order resources");
        var editable = allowed && !viewOnly && !locked;
        foreach (var (type, item) in new[] { ("tool", "Ladder"), ("material", "Grease"), ("general support", "Transport") })
        {
            html.ShouldContain($">{item}</strong>");
            html.Contains($"Delete {type} {item}").ShouldBe(editable);
        }

        static PortalFlightResource Resource(string name) =>
            new(Guid.NewGuid(), Guid.NewGuid(), name, ResourceCalculationType.Quantity, 2, null, null, null);
    }

    [Theory]
    [InlineData(false, true)]
    [InlineData(true, true)]
    [InlineData(true, false)]
    public async Task Flight_menu_offers_cancellation_when_permitted_regardless_of_discovery(bool discoveryOnly, bool allowed)
    {
        var details = Flight(discoveryOnly) with { CanSaveCancellation = allowed };
        var row = new FlightListItem(details.Id, details.FlightNumber, null, details.CustomerName, details.StationIata,
            null, null, null, false, details.StationTimeZoneId, IsDiscoveryOnly: discoveryOnly);
        var html = await RenderAsync<PortalFlightOperationsMenu>(details, new()
        {
            [nameof(PortalFlightOperationsMenu.Flight)] = row,
            [nameof(PortalFlightOperationsMenu.ShowWorkActions)] = true
        });

        html.ShouldContain("Create Work Order");
        html.Contains("Cancel flight").ShouldBe(allowed);
    }

    private static PortalFlightOperations Flight(bool unassigned) =>
        new(Guid.NewGuid(), "SV100", Guid.NewGuid(), null, "Customer", Guid.NewGuid(), "JED", null, null, null,
            null, null, "version", "UTC", Guid.NewGuid(), IsAdHocFlight: false, IsUnassignedSearchFlight: unassigned,
            PlannedServices: [], ArrivalSubmissions: [], CanSaveArrival: true, DepartureSubmissions: [], CanSaveDeparture: true,
            CancellationSubmissions: [], CanSaveCancellation: false, Services: [], CanSaveServices: false, AllowedServiceIds: [],
            Tasks: [], CanSaveTasks: false, CanAddServices: false, CanAddTasks: false,
            ReturnToRamps: [], CanSaveReturnsToRamp: false, LastReturnToRampSequence: 0);

    private static async Task<string> RenderAsync<T>(PortalFlightOperations details, Dictionary<string, object?> parameters)
        where T : IComponent
    {
        await using var services = new ServiceCollection().AddLogging()
            .AddSingleton<IJSRuntime>(new FlightRuntime(details))
            .AddSingleton<NavigationManager>(new TestNavigationManager())
            .AddPortalClientServices().BuildServiceProvider();
        await services.GetRequiredService<AuthSession>().InitializeAsync();
        await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());
        return await renderer.Dispatcher.InvokeAsync(async () =>
            (await renderer.RenderComponentAsync<T>(ParameterView.FromDictionary(parameters))).ToHtmlString());
    }

    private sealed class TestNavigationManager : NavigationManager
    {
        public TestNavigationManager() => Initialize("http://localhost/", "http://localhost/");
    }

    private sealed class FlightRuntime(PortalFlightOperations details) : IJSRuntime
    {
        public ValueTask<TValue> InvokeAsync<TValue>(string identifier, object?[]? args) =>
            InvokeAsync<TValue>(identifier, CancellationToken.None, args);

        public ValueTask<TValue> InvokeAsync<TValue>(string identifier, CancellationToken cancellationToken, object?[]? args)
        {
            identifier.ShouldBe("operationsSystem.api.request");
            var response = (string)args![1]! switch
            {
                "/identity/auth/refresh" => JsonSerializer.Serialize(new AccessTokenResponse("test", DateTimeOffset.UtcNow.AddMinutes(5))),
                "/identity/me" => JsonSerializer.Serialize(new AuthenticatedUser(Guid.NewGuid(), "staff@example.test", "Operator",
                    Guid.NewGuid(), "Operations", UserTypes.StationStaff, details.CurrentStaffMemberId, "Direct", false, false,
                    [OperationsPermissions.FlightsView, OperationsPermissions.FlightsOperate])),
                "/masterdata/aircraft-types/options" or "/masterdata/tools/options" or
                    "/masterdata/materials/options" or "/masterdata/general-supports/options" => "[]",
                var path when path == $"/operations/flights/{details.Id}/operations" => JsonSerializer.Serialize(details),
                _ => throw new InvalidOperationException("Unexpected API request.")
            };
            return ValueTask.FromResult((TValue)(object)response);
        }
    }
}
