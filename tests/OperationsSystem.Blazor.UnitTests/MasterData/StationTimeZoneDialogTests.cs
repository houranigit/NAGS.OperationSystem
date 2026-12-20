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
using OperationsSystem.Blazor.Client.Features.Stations.Components;
using OperationsSystem.Blazor.Client.Shared;
using OperationsSystem.Blazor.Client.State;
using Radzen;
using Shouldly;

namespace OperationsSystem.Blazor.UnitTests.MasterData;

public sealed class StationTimeZoneDialogTests
{
    [Fact]
    public async Task Edit_renders_the_saved_zone_in_a_combobox_using_server_options()
    {
        var runtime = new StationRuntime();
        await using var services = CreateServices(runtime);
        await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());

        var component = await renderer.Dispatcher.InvokeAsync(() => renderer.BeginRenderingComponent<StationFormDialog>(
            ParameterView.FromDictionary(new Dictionary<string, object?> { [nameof(StationFormDialog.StationId)] = runtime.Id })));
        await component.QuiescenceTask;
        var html = await renderer.Dispatcher.InvokeAsync(component.ToHtmlString);

        runtime.TimeZoneRequests.ShouldBe(1);
        var fieldIndex = html.IndexOf("id=\"station-time-zone\"", StringComparison.Ordinal);
        fieldIndex.ShouldBeGreaterThanOrEqualTo(0);
        var tag = html[html.LastIndexOf('<', fieldIndex)..(html.IndexOf('>', fieldIndex) + 1)];
        tag.ShouldContain("role=\"combobox\"");
        html.ShouldContain("Riyadh (Asia/Riyadh)");
    }

    [Fact]
    public async Task Creating_sends_the_selected_server_time_zone()
    {
        var runtime = new StationRuntime();
        await using var services = CreateServices(runtime);
        var dialog = CreateDialog(services);
        await InvokeAsync(dialog, "OnInitializedAsync");
        SetRequiredFields(dialog, runtime.Id);
        SetModel(dialog, "TimeZoneId", "America/Chicago");

        await InvokeAsync(dialog, "SubmitAsync");

        runtime.TimeZoneRequests.ShouldBe(1);
        runtime.SavedTimeZoneId.ShouldBe("America/Chicago");
    }

    [Fact]
    public async Task Editing_preserves_a_valid_stored_alias_missing_from_the_canonical_options()
    {
        var runtime = new StationRuntime { SavedZone = "US/Eastern" };
        await using var services = CreateServices(runtime);
        var dialog = CreateDialog(services, runtime.Id);
        await InvokeAsync(dialog, "OnInitializedAsync");

        await InvokeAsync(dialog, "SubmitAsync");

        runtime.SavedTimeZoneId.ShouldBe("US/Eastern");
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("Unknown/Station")]
    public async Task Creation_requires_a_time_zone_from_the_available_options(string? timeZoneId)
    {
        var runtime = new StationRuntime();
        await using var services = CreateServices(runtime);
        var dialog = CreateDialog(services);
        await InvokeAsync(dialog, "OnInitializedAsync");
        SetRequiredFields(dialog, runtime.Id);
        SetModel(dialog, "TimeZoneId", timeZoneId);

        await InvokeAsync(dialog, "SubmitAsync");

        runtime.SavedTimeZoneId.ShouldBeNull();
        ReadField<string?>(dialog, "errorMessage").ShouldBeNull();
        ReadField<DialogValidation>(dialog, "validation").HasError("TimeZoneId").ShouldBeTrue();
    }

    [Fact]
    public async Task Scheduling_shows_the_selected_station_offset_and_ground_time_without_configuration_prompts()
    {
        var runtime = new StationRuntime();
        await using var services = CreateServices(runtime);
        await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());

        var component = await renderer.Dispatcher.InvokeAsync(() => renderer.BeginRenderingComponent<ScheduleFlightDialog>());
        await component.QuiescenceTask;
        var html = await renderer.Dispatcher.InvokeAsync(component.ToHtmlString);

        html.ShouldContain("Scheduled arrival");
        html.ShouldContain("Scheduled departure");
        System.Net.WebUtility.HtmlDecode(html).ShouldContain("MED time · UTC+3");
        html.ShouldContain("2h");
        html.ShouldNotContain("Configure");
        html.ShouldNotContain("Asia/Riyadh");
        html.ShouldNotContain("Scheduled arrival (");
    }

    [Fact]
    public async Task Schedule_ground_time_uses_elapsed_time_when_the_station_clock_changes()
    {
        await using var services = CreateServices(new StationRuntime());
        await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());

        var panel = await renderer.Dispatcher.InvokeAsync(() => renderer.RenderComponentAsync<FlightSchedulePanel>(
            ParameterView.FromDictionary(new Dictionary<string, object?>
            {
                [nameof(FlightSchedulePanel.Station)] = "ORD",
                [nameof(FlightSchedulePanel.Zone)] = StationTimeZone.FromId("America/Chicago"),
                [nameof(FlightSchedulePanel.Arrival)] = new DateTime(2026, 3, 8, 1, 30, 0),
                [nameof(FlightSchedulePanel.Departure)] = new DateTime(2026, 3, 8, 3, 45, 0),
                [nameof(FlightSchedulePanel.ArrivalField)] = "arrival",
                [nameof(FlightSchedulePanel.DepartureField)] = "departure",
                [nameof(FlightSchedulePanel.Validation)] = new DialogValidation()
            })));
        var html = await renderer.Dispatcher.InvokeAsync(panel.ToHtmlString);

        System.Net.WebUtility.HtmlDecode(html).ShouldContain("ORD time · UTC-6");
        html.ShouldContain("1h 15m");
    }

    [Fact]
    public async Task Creating_validates_the_report_before_staff_and_submits_the_chosen_schedule_and_statuses()
    {
        var runtime = new StationRuntime();
        await using var services = CreateServices(runtime);
        SetUser(services, UserTypes.SystemAdministrator, MasterDataPermissions.StationsCreate, MasterDataPermissions.StaffMembersCreate,
            OperationsPermissions.FlightsView, OperationsPermissions.FlightsExport);
        var dialog = CreateDialog(services);
        await InvokeAsync(dialog, "OnInitializedAsync");
        SetRequiredFields(dialog, runtime.Id);
        SetModel(dialog, "TimeZoneId", "Asia/Riyadh");
        Next();

        var report = ReadField<StationFlightReportDraft>(dialog, "report");
        report.Enabled.ShouldBeFalse();
        report.Enabled = true;
        report.StartTime = new TimeOnly(19, 15);
        report.IntervalHours = 6;
        report.Recipients[0].Name = " Dispatch ";
        report.Recipients[0].Email = " team@example.org ";
        report.Recipients.Add(new() { Name = "Supervisor", Email = "TEAM@example.org" });
        report.SetStatus("DueSoon", true);
        report.SetStatus("ReturnedToRamp", true);

        Next();
        ReadField<int>(dialog, "step").ShouldBe(1);
        ReadField<string?>(dialog, "errorMessage").ShouldBeNull();
        var validation = ReadField<DialogValidation>(dialog, "validation");
        validation.Count.ShouldBe(2);
        foreach (var recipient in report.Recipients)
            validation.HasError(recipient.EmailField).ShouldBeTrue();

        report.Recipients.RemoveAt(1);
        Next();
        ReadField<int>(dialog, "step").ShouldBe(2);
        validation.Count.ShouldBe(0);
        Next();
        ReadField<int>(dialog, "step").ShouldBe(3);
        await InvokeAsync(dialog, "SubmitAsync");

        var request = runtime.SavedFlightReport.ShouldNotBeNull();
        request.Enabled.ShouldBeTrue();
        request.StartTime.ShouldBe(new TimeOnly(19, 15));
        request.IntervalHours.ShouldBe(6);
        request.Recipients.Single().ShouldBe(new StationFlightReportRecipient("Dispatch", "team@example.org"));
        request.Statuses.ShouldBe(["DueSoon", "ReturnedToRamp"]);

        void Next() => typeof(StationFormDialog).GetMethod("Next", BindingFlags.NonPublic | BindingFlags.Instance)!.Invoke(dialog, null);
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task Station_staff_need_station_wide_flight_access_to_change_reporting(bool stationWide)
    {
        var runtime = new StationRuntime
        {
            FlightReport = new StationFlightReport(true, new TimeOnly(12, 30), 8,
                [new("Dispatch", "team@example.org")], ["Scheduled", "AutoClosed"])
        };
        await using var services = CreateServices(runtime);
        var permissions = new List<string> { MasterDataPermissions.StationsUpdate, OperationsPermissions.FlightsView, OperationsPermissions.FlightsExport };
        if (stationWide)
            permissions.Add(OperationsPermissions.FlightsViewStation);
        SetUser(services, UserTypes.StationStaff, permissions.ToArray());
        var dialog = CreateDialog(services, runtime.Id);
        await InvokeAsync(dialog, "OnInitializedAsync");

        var report = ReadField<StationFlightReportDraft>(dialog, "report");
        report.Enabled.ShouldBe(stationWide);
        report.Enabled = false;
        await InvokeAsync(dialog, "SubmitAsync");

        runtime.SavedTimeZoneId.ShouldBe(runtime.SavedZone);
        if (stationWide)
        {
            var disabled = runtime.SavedFlightReport.ShouldNotBeNull();
            disabled.Enabled.ShouldBeFalse();
            disabled.Recipients.ShouldBe(runtime.FlightReport.Recipients);
            disabled.Statuses.ShouldBe(runtime.FlightReport.Statuses);
            disabled.StartTime.ShouldBe(runtime.FlightReport.StartTime);
        }
        else
        {
            runtime.SavedFlightReport.ShouldBeNull();
        }
    }

    private static void SetUser(IServiceProvider services, string userType, params string[] permissions)
    {
        var auth = services.GetRequiredService<AuthSession>();
        typeof(AuthSession).GetProperty(nameof(AuthSession.User))!.SetValue(auth, new AuthenticatedUser(
            Guid.NewGuid(), "dispatcher@example.org", "Dispatcher", Guid.NewGuid(), "Dispatcher", userType, null,
            "Portal", false, false, permissions));
    }

    private static ServiceProvider CreateServices(StationRuntime runtime) => new ServiceCollection()
        .AddLogging()
        .AddSingleton<IJSRuntime>(runtime)
        .AddSingleton<NavigationManager>(new TestNavigationManager())
        .AddPortalClientServices()
        .BuildServiceProvider();

    private static StationFormDialog CreateDialog(IServiceProvider services, Guid? stationId = null)
    {
        var dialog = new StationFormDialog();
        typeof(StationFormDialog).GetProperty(nameof(StationFormDialog.StationId))!.SetValue(dialog, stationId);
        Inject("MasterData", services.GetRequiredService<MasterDataApiClient>());
        Inject("Identity", services.GetRequiredService<IdentityApiClient>());
        Inject("Auth", services.GetRequiredService<AuthSession>());
        Inject("DialogService", services.GetRequiredService<DialogService>());
        return dialog;

        void Inject(string name, object value) => typeof(StationFormDialog)
            .GetProperty(name, BindingFlags.NonPublic | BindingFlags.Instance)!.SetValue(dialog, value);
    }

    private static Task InvokeAsync(StationFormDialog dialog, string method) =>
        (Task)typeof(StationFormDialog).GetMethod(method, BindingFlags.NonPublic | BindingFlags.Instance)!.Invoke(dialog, null)!;

    private static T ReadField<T>(StationFormDialog dialog, string field) =>
        (T)typeof(StationFormDialog).GetField(field, BindingFlags.NonPublic | BindingFlags.Instance)!.GetValue(dialog)!;

    private static void SetModel(StationFormDialog dialog, string property, object? value)
    {
        var model = ReadField<object>(dialog, "model");
        model.GetType().GetProperty(property)!.SetValue(model, value);
    }

    private static void SetRequiredFields(StationFormDialog dialog, Guid countryId)
    {
        SetModel(dialog, "IataCode", "MED");
        SetModel(dialog, "Name", "Medina");
        SetModel(dialog, "CountryId", countryId);
    }

    private sealed class StationRuntime : IJSRuntime
    {
        private static readonly JsonSerializerOptions JsonOptions = new(JsonSerializerDefaults.Web);
        public Guid Id { get; } = Guid.NewGuid();
        public string SavedZone { get; init; } = "Asia/Riyadh";
        public int TimeZoneRequests { get; private set; }
        public string? SavedTimeZoneId { get; private set; }
        public StationFlightReport? FlightReport { get; init; }
        public StationFlightReport? SavedFlightReport { get; private set; }

        public ValueTask<TValue> InvokeAsync<TValue>(string identifier, object?[]? args) =>
            InvokeAsync<TValue>(identifier, CancellationToken.None, args);

        public ValueTask<TValue> InvokeAsync<TValue>(string identifier, CancellationToken cancellationToken, object?[]? args)
        {
            identifier.ShouldBe("operationsSystem.api.request");
            var method = (string)args![0]!;
            var path = (string)args[1]!;
            string response;
            if (method != "GET")
            {
                (SavedTimeZoneId, SavedFlightReport) = args[2] switch
                {
                    CreateStationRequest create => (create.TimeZoneId, create.FlightReport),
                    UpdateStationRequest update => (update.TimeZoneId, update.FlightReport),
                    _ => throw new InvalidOperationException("Expected a station request.")
                };
                response = method == "POST" ? JsonSerializer.Serialize(Id) : string.Empty;
            }
            else if (path == "/masterdata/stations/time-zones")
            {
                TimeZoneRequests++;
                response = JsonSerializer.Serialize(new[]
                {
                    new StationTimeZoneOption("Asia/Riyadh", "Riyadh (Asia/Riyadh)"),
                    new StationTimeZoneOption("America/Chicago", "Chicago (America/Chicago)")
                }, JsonOptions);
            }
            else if (path == $"/masterdata/stations/{Id}")
            {
                response = JsonSerializer.Serialize(new StationDetail(Id, "MED", null, "Medina", "Medina", Id,
                    "Saudi Arabia", true, DateTimeOffset.UtcNow, null, "saved-version", SavedZone, FlightReport: FlightReport), JsonOptions);
            }
            else if (path == "/masterdata/stations/options")
            {
                response = JsonSerializer.Serialize(new[] { new StationOption(Id, "MED", "Medina", "Asia/Riyadh") }, JsonOptions);
            }
            else
            {
                path.ShouldContain("/options");
                response = "[]";
            }

            return ValueTask.FromResult((TValue)(object)response);
        }
    }

    private sealed class TestNavigationManager : NavigationManager
    {
        public TestNavigationManager() => Initialize("http://localhost/", "http://localhost/");
        protected override void NavigateToCore(string uri, bool forceLoad) { }
    }
}
