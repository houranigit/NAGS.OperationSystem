using System.Reflection;
using System.Text.Json;
using Microsoft.JSInterop;
using OperationsSystem.Blazor.Client.Api;
using OperationsSystem.Blazor.Client.Auth;
using OperationsSystem.Blazor.Client.Features.Operations.Components;
using OperationsSystem.Blazor.Client.State;
using Shouldly;

namespace OperationsSystem.Blazor.UnitTests.Operations;

public sealed class FlightNumberDialogTests
{
    [Theory]
    [InlineData(false, "XY", "123", "123")]
    [InlineData(true, "XY", "123", "123")]
    [InlineData(false, "XY", " xy123 ", " xy123 ")]
    [InlineData(true, "XY", " xy123 ", " xy123 ")]
    [InlineData(false, null, "123", "123")]
    [InlineData(false, "XY", "123/1", "123/1")]
    [InlineData(true, "XY", " xy123/12 ", " xy123/12 ")]
    public async Task Scheduling_preserves_the_entered_number_for_server_validation(bool bulkMode, string? code, string input, string expected)
    {
        var (dialog, runtime) = CreateDialog(code, input, bulkMode);

        await InvokeAsync(dialog, bulkMode ? "CreateBulkAsync" : "CreateAsync", [null]);

        runtime.ScheduledNumber.ShouldBe(expected);
    }

    [Theory]
    [InlineData("XY123", null)]
    [InlineData("xy123", null)]
    [InlineData("456", "456")]
    [InlineData(" XY123 ", " XY123 ")]
    [InlineData(" xy456 ", " xy456 ")]
    [InlineData("456/12", "456/12")]
    [InlineData(" xy456/1 ", " xy456/1 ")]
    public async Task Planning_edits_send_only_changed_numbers_in_the_same_versioned_request(string input, string? expected)
    {
        var (dialog, runtime) = CreateDialog("XY", input);
        var original = SetOriginal(dialog, "XY", "XY123");

        await InvokeAsync(dialog, "UpdateAsync", original.Id, null);

        runtime.Requests.ShouldBe(1);
        runtime.Planning.ShouldNotBeNull().FlightNumber.ShouldBe(expected);
        runtime.PlanningVersion.ShouldBe(original.RowVersion);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Duplicate_schedule_offers_the_existing_flight_until_the_next_validation(bool bulk)
    {
        var (dialog, runtime) = CreateDialog("XY", "123", bulk);
        SetModel(dialog, "PlannedServiceIds", new HashSet<Guid> { Guid.NewGuid() });
        if (bulk)
            SetModel(dialog, "SelectedScheduleDates", new HashSet<DateOnly> { new(2026, 11, 5) });
        var existingId = Guid.NewGuid();
        runtime.Rejection = new ApiException(409, JsonSerializer.Serialize(new
        {
            code = "Operations.Flight.DuplicateArrival", detail = "Flight already exists.",
            existingFlightId = existingId, existingFlightNumber = "XY123", existingFlightIsDiscoveryOnly = true
        }));

        await InvokeAsync(dialog, "SubmitAsync");

        ReadField<string>(dialog, "errorMessage").ShouldBe("Flight already exists.");
        ReadField<DuplicateFlight>(dialog, "existingFlight").ShouldBe(new DuplicateFlight(existingId, "XY123", true));
        SetModel(dialog, "FlightNumber", "");
        await InvokeAsync(dialog, "SubmitAsync");
        ReadField<DuplicateFlight?>(dialog, "existingFlight").ShouldBeNull();
        runtime.Requests.ShouldBe(1);
    }

    [Theory]
    [InlineData(false, false)]
    [InlineData(true, false)]
    [InlineData(false, true)]
    public async Task Only_proceed_resends_a_nearby_confirmation_and_a_new_exact_match_stops_the_retry(bool bulk, bool edit)
    {
        var (dialog, runtime) = CreateDialog("XY", "123", bulk);
        if (edit)
            SetOriginal(dialog, "XY", "XY123");
        SetModel(dialog, "PlannedServiceIds", new HashSet<Guid> { Guid.NewGuid() });
        if (bulk)
            SetModel(dialog, "SelectedScheduleDates", new HashSet<DateOnly> { new(2026, 11, 5) });
        var existingId = Guid.NewGuid();
        runtime.Rejection = new ApiException(409, JsonSerializer.Serialize(new
        {
            code = "Operations.Flight.NearbyArrival", detail = "Check the scheduled arrival.",
            existingFlightId = existingId, existingFlightNumber = "XY124", arrivalWarningConfirmation = "nearby"
        }));

        await InvokeAsync(dialog, "SubmitAsync");
        ReadField<DuplicateFlight>(dialog, "existingFlight").ExistingFlightId.ShouldBe(existingId);
        runtime.LastRequest.GetProperty("arrivalWarningConfirmation").ValueKind.ShouldBe(JsonValueKind.Null);
        await InvokeAsync(dialog, "SubmitAsync");
        runtime.Requests.ShouldBe(1);

        runtime.Rejection = new ApiException(409, JsonSerializer.Serialize(new
        {
            code = "Operations.Flight.DuplicateArrival", detail = "Flight already exists.",
            existingFlightId = existingId, arrivalWarningConfirmation = "ignore"
        }));
        await InvokeAsync(dialog, "ProceedAsync");
        runtime.LastRequest.GetProperty("arrivalWarningConfirmation").GetString().ShouldBe("nearby");
        ReadField<string>(dialog, "errorMessage").ShouldBe("Flight already exists.");
        await InvokeAsync(dialog, "ProceedAsync");
        runtime.Requests.ShouldBe(2);
    }

    [Theory]
    [InlineData("CustomerId")]
    [InlineData("StationId")]
    [InlineData("OperationTypeId")]
    [InlineData("AircraftTypeId")]
    public async Task First_next_blocks_missing_required_selections(string field)
    {
        var (dialog, runtime) = CreateDialog("XY", "123");
        SetModel(dialog, field, Guid.Empty);

        await InvokeAsync(dialog, "NextAsync");

        ReadField<int>(dialog, "step").ShouldBe(0);
        ReadField<string?>(dialog, "errorMessage").ShouldNotBeNull();
        runtime.Requests.ShouldBe(0);
        runtime.Writes.ShouldBe(0);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Flight_details_require_an_aircraft_type_before_continuing(bool bulkMode)
    {
        var (dialog, runtime) = CreateDialog("XY", "123", bulkMode);
        SetModel(dialog, "AircraftTypeId", null);

        await InvokeAsync(dialog, "NextAsync");

        ReadField<int>(dialog, "step").ShouldBe(0);
        ReadField<string?>(dialog, "errorMessage").ShouldBe("Aircraft type is required.");
        runtime.Requests.ShouldBe(0);
    }

    [Theory]
    [InlineData("XY", "12345")]
    [InlineData("XY", "XY")]
    [InlineData("XY", "XY12345")]
    [InlineData("5Y", "5Y12345")]
    [InlineData("XY", " 123 ")]
    [InlineData("XY", "12 3")]
    [InlineData("XY", "12-3")]
    [InlineData("XY", "123/")]
    [InlineData("XY", "1234/12345")]
    [InlineData("XY", "12345/1234")]
    [InlineData("XY", "123AB/1")]
    [InlineData("XY", "XY123AB/1")]
    [InlineData("XY", "123A/1")]
    [InlineData(null, "1234A/12")]
    [InlineData("XY", "ZZ123/1")]
    [InlineData("XY", "AB123456789")]
    [InlineData("XY", "١٢٣")]
    public async Task First_next_rejects_bad_numbers_locally(string? code, string input)
    {
        var (dialog, runtime) = CreateDialog(code, input);

        await InvokeAsync(dialog, "NextAsync");

        ReadField<int>(dialog, "step").ShouldBe(0);
        ReadField<string?>(dialog, "errorMessage").ShouldNotBeNull();
        runtime.Requests.ShouldBe(0);
        runtime.Writes.ShouldBe(0);
    }

    [Theory]
    [InlineData(false, "XY", "1")]
    [InlineData(false, "XY", "1234")]
    [InlineData(false, "XY", "123a")]
    [InlineData(false, "XY", "123/1")]
    [InlineData(false, "XY", "1234/1234")]
    [InlineData(false, "XY", "XY123")]
    [InlineData(false, "XY", "xy123a")]
    [InlineData(false, "XY", "123AB")]
    [InlineData(false, "XY", "test")]
    [InlineData(false, "XY", "XYAB12345678")]
    [InlineData(true, "XY", "AB123")]
    [InlineData(true, "XY", "123/01")]
    [InlineData(true, "XY", "xy1234/1234")]
    [InlineData(true, null, "1234/12")]
    [InlineData(false, null, "123")]
    [InlineData(false, null, "123A")]
    [InlineData(false, "5Y", "5Y")]
    [InlineData(false, "12", "12")]
    [InlineData(false, "12", "12/1")]
    public async Task First_next_accepts_valid_numbers_locally_without_writes(bool bulkMode, string? code, string input)
    {
        var (dialog, runtime) = CreateDialog(code, input, bulkMode);

        await InvokeAsync(dialog, "NextAsync");

        ReadField<int>(dialog, "step").ShouldBe(1);
        ReadField<string?>(dialog, "errorMessage").ShouldBeNull();
        ReadField<object>(dialog, "model").GetType().GetProperty("FlightNumber")!
            .GetValue(ReadField<object>(dialog, "model")).ShouldBe(input);
        runtime.Requests.ShouldBe(0);
        runtime.Writes.ShouldBe(0);
    }

    [Theory]
    [InlineData("XY", "XY123", true)]
    [InlineData("XY", "ZZ123/1", false)]
    [InlineData(null, "123", true)]
    [InlineData(null, "ZZ123", true)]
    [InlineData(null, "ZZ123/1", false)]
    public async Task First_next_uses_the_saved_customer_code_for_number_edits(string? savedCode, string input, bool valid)
    {
        var (dialog, runtime) = CreateDialog("ZZ", input);
        SetOriginal(dialog, savedCode, "100");

        await InvokeAsync(dialog, "NextAsync");

        ReadField<int>(dialog, "step").ShouldBe(valid ? 1 : 0);
        if (valid)
            ReadField<string?>(dialog, "errorMessage").ShouldBeNull();
        else
            ReadField<string?>(dialog, "errorMessage").ShouldNotBeNull();
        runtime.Requests.ShouldBe(0);
        runtime.Writes.ShouldBe(0);
    }

    [Fact]
    public async Task First_next_preserves_an_unchanged_legacy_number_during_a_planning_edit()
    {
        var (dialog, runtime) = CreateDialog("XY", "LEGACY-123");
        SetOriginal(dialog, "XY", "LEGACY-123");

        await InvokeAsync(dialog, "NextAsync");

        ReadField<int>(dialog, "step").ShouldBe(1);
        runtime.Requests.ShouldBe(0);
        runtime.Writes.ShouldBe(0);
    }

    [Fact]
    public async Task First_next_rechecks_required_details_after_waiting_for_station_staff()
    {
        var (dialog, runtime) = CreateDialog("XY", "123");
        var auth = (AuthSession)typeof(ScheduleFlightDialog).GetProperty("Auth", BindingFlags.Instance | BindingFlags.NonPublic)!
            .GetValue(dialog)!;
        typeof(AuthSession).GetProperty(nameof(AuthSession.User))!.SetValue(auth, new AuthenticatedUser(
            Guid.NewGuid(), "dispatcher@example.com", "Dispatcher", Guid.NewGuid(), "Dispatcher", "StationStaff", null,
            "Portal", false, false, [OperationsPermissions.FlightsAssign]));
        var started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var response = new TaskCompletionSource<string>(TaskCreationOptions.RunContinuationsAsynchronously);
        runtime.StaffOptionsResponse = () =>
        {
            started.SetResult();
            return response.Task;
        };
        var next = InvokeAsync(dialog, "NextAsync");
        await started.Task.WaitAsync(TimeSpan.FromSeconds(5));

        SetModel(dialog, "StationId", Guid.Empty);
        response.SetResult("[]");
        await next;

        ReadField<int>(dialog, "step").ShouldBe(0);
        ReadField<string?>(dialog, "errorMessage").ShouldBe("Station is required.");
        runtime.Writes.ShouldBe(0);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Non_flight_scheduling_can_submit_only_customer_and_station(bool bulkMode)
    {
        var (dialog, runtime) = CreateDialog("XY", "", bulkMode);
        SetModel(dialog, "IsFlight", false);
        SetModel(dialog, "OperationTypeId", null);
        SetModel(dialog, "AircraftTypeId", null);
        typeof(ScheduleFlightDialog).GetMethod("OnFlightTypeChanged", BindingFlags.Instance | BindingFlags.NonPublic)!
            .Invoke(dialog, null);

        await InvokeAsync(dialog, "NextAsync");
        if (bulkMode)
            await InvokeAsync(dialog, "NextAsync");

        ReadField<int>(dialog, "step").ShouldBe(bulkMode ? 2 : 1);
        ReadField<string?>(dialog, "errorMessage").ShouldBeNull();

        await InvokeAsync(dialog, bulkMode ? "CreateBulkAsync" : "CreateAsync", [null]);

        if (bulkMode)
        {
            var request = runtime.BulkSchedule.ShouldNotBeNull();
            request.IsFlight.ShouldBeFalse();
            request.FlightNumber.ShouldBeNull();
            request.OperationTypeId.ShouldBeNull();
            request.ScheduledArrivalTimeUtc.ShouldBeNull();
            request.ScheduledDepartureTimeUtc.ShouldBeNull();
            request.SelectedDates.ShouldBeEmpty();
            request.PlannedServiceIds.ShouldBeEmpty();
            request.AssignedStaffMemberIds.ShouldBeEmpty();
        }
        else
        {
            var request = runtime.SingleSchedule.ShouldNotBeNull();
            request.IsFlight.ShouldBeFalse();
            request.FlightNumber.ShouldBeNull();
            request.OperationTypeId.ShouldBeNull();
            request.ScheduledArrivalUtc.ShouldBeNull();
            request.ScheduledDepartureUtc.ShouldBeNull();
            request.PlannedServiceIds.ShouldBeEmpty();
            request.AssignedStaffMemberIds.ShouldBeEmpty();
        }
    }

    [Fact]
    public async Task Non_flight_scheduling_rejects_combining_per_landing_with_other_services()
    {
        var (dialog, runtime) = CreateDialog("XY", "");
        SetModel(dialog, "IsFlight", false);
        var perLanding = new ServiceOption(Guid.NewGuid(), "Aircraft Per Landing", true);
        var other = new ServiceOption(Guid.NewGuid(), "Other service", false);
        SetField(dialog, "services", new[] { perLanding, other });
        SetModel(dialog, "PlannedServiceIds", new HashSet<Guid> { perLanding.Id, other.Id });

        await InvokeAsync(dialog, "NextAsync");
        await InvokeAsync(dialog, "SubmitAsync");

        ReadField<string>(dialog, "errorMessage").ShouldContain("must be the only planned service");
        runtime.Writes.ShouldBe(0);
    }

    [Fact]
    public async Task Scheduling_converts_entered_wall_clocks_using_the_selected_station()
    {
        var (dialog, runtime) = CreateDialog("XY", "123");

        await InvokeAsync(dialog, "CreateAsync", [null]);

        runtime.ScheduledArrivalUtc.ShouldBe(new DateTimeOffset(2026, 11, 5, 7, 0, 0, TimeSpan.Zero));
    }

    [Fact]
    public async Task Changing_station_reinterprets_the_wall_clock_in_the_new_station_zone()
    {
        var (dialog, runtime) = CreateDialog("XY", "123");
        var stationId = Guid.NewGuid();
        SetField(dialog, "stations", new StationOption[] { new(stationId, "ORD", "Chicago", "America/Chicago") });
        SetModel(dialog, "StationId", stationId);

        await InvokeAsync(dialog, "CreateAsync", [null]);

        runtime.ScheduledArrivalUtc.ShouldBe(new DateTimeOffset(2026, 11, 5, 16, 0, 0, TimeSpan.Zero));
    }

    [Fact]
    public async Task Recurring_scheduling_sends_the_station_zone()
    {
        var (dialog, runtime) = CreateDialog("XY", "123", bulkMode: true);

        await InvokeAsync(dialog, "CreateBulkAsync", [null]);

        runtime.ScheduledTimeZoneId.ShouldBe("Asia/Riyadh");
    }

    [Theory]
    [InlineData(2026, 3, 8, 2, 30, "does not exist")]
    [InlineData(2026, 11, 1, 1, 30, "occurs twice")]
    public async Task Scheduling_rejects_dst_gaps_and_overlaps_in_the_station_zone(int year, int month, int day, int hour, int minute, string message)
    {
        var (dialog, runtime) = CreateDialog("XY", "123");
        var stationId = Guid.NewGuid();
        SetField(dialog, "stations", new StationOption[] { new(stationId, "ORD", "Chicago", "America/Chicago") });
        SetModel(dialog, "StationId", stationId);
        SetModel(dialog, "ScheduledArrivalUtc", new DateTime(year, month, day, hour, minute, 0, DateTimeKind.Unspecified));
        SetModel(dialog, "ScheduledDepartureUtc", new DateTime(year, month, day, 5, 0, 0, DateTimeKind.Unspecified));

        await InvokeAsync(dialog, "NextAsync");

        ReadField<int>(dialog, "step").ShouldBe(0);
        ReadField<string>(dialog, "errorMessage").ShouldContain(message);
        runtime.Writes.ShouldBe(0);
    }

    private static (ScheduleFlightDialog, FlightRuntime) CreateDialog(string? code, string flightNumber, bool bulkMode = false)
    {
        var runtime = new FlightRuntime();
        var tokens = new AuthTokenStore();
        var locale = new LocaleState(runtime);
        var refresher = new ClientTokenRefresher(runtime, tokens, locale);
        var api = new BrowserApiClient(runtime, tokens, locale, refresher);
        var dialog = new ScheduleFlightDialog();
        typeof(ScheduleFlightDialog).GetProperty(nameof(ScheduleFlightDialog.BulkMode))!.SetValue(dialog, bulkMode);
        Inject("Operations", new OperationsApiClient(api));
        Inject("MasterData", new MasterDataApiClient(api));
        Inject("Auth", new AuthSession(api, tokens, refresher));
        var customerId = Guid.NewGuid();
        SetField(dialog, "customers", new CustomerOption[] { new(customerId, code, "Test customer") });
        var model = typeof(ScheduleFlightDialog).GetField("model", BindingFlags.Instance | BindingFlags.NonPublic)!.GetValue(dialog)!;
        SetModel("CustomerId", customerId);
        var stationId = Guid.NewGuid();
        SetModel("StationId", stationId);
        SetField(dialog, "stations", new StationOption[] { new(stationId, "MED", "Medina", "Asia/Riyadh") });
        SetModel("OperationTypeId", Guid.NewGuid());
        SetModel("AircraftTypeId", Guid.NewGuid());
        SetModel("FlightNumber", flightNumber);
        var date = new DateTime(2026, 11, 5, 10, 0, 0, DateTimeKind.Unspecified);
        SetModel("ScheduledArrivalUtc", date);
        SetModel("ScheduledDepartureUtc", date.AddHours(2));
        SetModel("PeriodStartDate", date.Date);
        SetModel("PeriodEndDate", date.Date);
        SetModel("ScheduledArrivalTimeUtc", date);
        SetModel("ScheduledDepartureTimeUtc", date.AddHours(2));
        return (dialog, runtime);

        void SetModel(string name, object value) => model.GetType().GetProperty(name)!.SetValue(model, value);
        void Inject(string name, object value) =>
            typeof(ScheduleFlightDialog).GetProperty(name, BindingFlags.Instance | BindingFlags.NonPublic)!.SetValue(dialog, value);
    }

    private static FlightDetail SetOriginal(ScheduleFlightDialog dialog, string? customerCode, string flightNumber)
    {
        var date = new DateTimeOffset(2026, 11, 5, 10, 0, 0, TimeSpan.Zero);
        var original = new FlightDetail(Guid.NewGuid(), flightNumber, Guid.NewGuid(), customerCode, "Test customer",
            Guid.NewGuid(), "MED", "Medina", Guid.NewGuid(), "Transit", null, null, date, date.AddHours(2), false,
            [], [], date, null, "saved-version", "Asia/Riyadh", CanEditSchedule: true);
        typeof(ScheduleFlightDialog).GetProperty(nameof(ScheduleFlightDialog.FlightId))!.SetValue(dialog, original.Id);
        SetField(dialog, "original", original);
        SetField(dialog, "rowVersion", original.RowVersion);
        return original;
    }

    private static Task InvokeAsync(ScheduleFlightDialog dialog, string method, params object?[] arguments) =>
        (Task)typeof(ScheduleFlightDialog).GetMethod(method, BindingFlags.Instance | BindingFlags.NonPublic)!.Invoke(dialog, arguments)!;

    private static T ReadField<T>(ScheduleFlightDialog dialog, string name) =>
        (T)typeof(ScheduleFlightDialog).GetField(name, BindingFlags.Instance | BindingFlags.NonPublic)!.GetValue(dialog)!;

    private static void SetModel(ScheduleFlightDialog dialog, string name, object? value)
    {
        var model = ReadField<object>(dialog, "model");
        model.GetType().GetProperty(name)!.SetValue(model, value);
    }

    private static void SetField(ScheduleFlightDialog dialog, string name, object value) =>
        typeof(ScheduleFlightDialog).GetField(name, BindingFlags.Instance | BindingFlags.NonPublic)!.SetValue(dialog, value);

    private sealed class FlightRuntime : IJSRuntime
    {
        public ApiException? Rejection { get; set; }
        public JsonElement LastRequest { get; private set; }
        public UpdateScheduledFlightRequestModel? Planning { get; private set; }
        public ScheduleFlightRequestModel? SingleSchedule { get; private set; }
        public ScheduleFlightsRequestModel? BulkSchedule { get; private set; }
        public string? ScheduledNumber { get; private set; }
        public DateTimeOffset? ScheduledArrivalUtc { get; private set; }
        public string? ScheduledTimeZoneId { get; private set; }
        public string? PlanningVersion { get; private set; }
        public int Requests { get; private set; }
        public int Writes { get; private set; }
        public Func<Task<string>>? StaffOptionsResponse { get; set; }

        public ValueTask<TValue> InvokeAsync<TValue>(string identifier, object?[]? args) =>
            InvokeAsync<TValue>(identifier, CancellationToken.None, args);

        public async ValueTask<TValue> InvokeAsync<TValue>(string identifier, CancellationToken cancellationToken, object?[]? args)
        {
            identifier.ShouldBe("operationsSystem.api.request");
            var method = (string)args![0]!;
            var path = (string)args[1]!;
            var response = string.Empty;
            Requests++;
            if (Rejection is not null)
            {
                LastRequest = JsonSerializer.SerializeToElement(args[2], JsonSerializerOptions.Web);
                throw Rejection;
            }
            if (method == "GET" && path.StartsWith("/masterdata/staff-members/options", StringComparison.Ordinal))
            {
                response = StaffOptionsResponse is null ? "[]" : await StaffOptionsResponse();
            }
            else if (method == "PUT")
            {
                Writes++;
                Planning = (UpdateScheduledFlightRequestModel)args[2]!;
                PlanningVersion = (string?)args[5];
            }
            else if (args[2] is ScheduleFlightsRequestModel bulk)
            {
                Writes++;
                BulkSchedule = bulk;
                ScheduledNumber = bulk.FlightNumber;
                ScheduledTimeZoneId = bulk.TimeZoneId;
                response = JsonSerializer.Serialize(new[] { Guid.NewGuid() });
            }
            else
            {
                Writes++;
                var scheduled = (ScheduleFlightRequestModel)args[2]!;
                SingleSchedule = scheduled;
                ScheduledNumber = scheduled.FlightNumber;
                ScheduledArrivalUtc = scheduled.ScheduledArrivalUtc;
                response = JsonSerializer.Serialize(Guid.NewGuid());
            }
            return (TValue)(object)response;
        }
    }
}
