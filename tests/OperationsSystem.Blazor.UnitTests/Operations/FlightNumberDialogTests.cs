using System.Reflection;
using System.Text.Json;
using Microsoft.JSInterop;
using OperationsSystem.Blazor.Client.Api;
using OperationsSystem.Blazor.Client.Auth;
using OperationsSystem.Blazor.Client.Features.Operations.Components;
using OperationsSystem.Blazor.Client.Shared;
using OperationsSystem.Blazor.Client.State;
using Shouldly;

namespace OperationsSystem.Blazor.UnitTests.Operations;

public sealed class FlightNumberDialogTests
{
    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Scheduling_prefills_an_editable_code_and_sends_separate_numbers_preserving_leading_zeroes(bool bulk)
    {
        var (dialog, runtime) = CreateDialog("xy", "0001", bulk);
        var numbers = Numbers(dialog);
        numbers.CustomerCode.ShouldBe("XY");
        numbers.CustomerCode = "5y";
        numbers.DepartureFlightNumber = "002";

        await InvokeAsync(dialog, bulk ? "CreateBulkAsync" : "CreateAsync", [null]);

        runtime.LastRequest.GetProperty("customerCode").GetString().ShouldBe("5Y");
        runtime.LastRequest.GetProperty("arrivalFlightNumber").GetString().ShouldBe("0001");
        runtime.LastRequest.GetProperty("departureFlightNumber").GetString().ShouldBe("002");
        runtime.LastRequest.TryGetProperty("flightNumber", out _).ShouldBeFalse();
    }

    [Theory]
    [InlineData("xy", "123", null, false)]
    [InlineData("XY", "0123", null, true)]
    [InlineData("5Y", "123", null, true)]
    [InlineData("", "123", null, true)]
    [InlineData("XY", "123", "01", true)]
    public async Task Planning_sends_all_three_fields_together_only_when_changed(
        string code, string arrival, string? departure, bool changed)
    {
        var (dialog, runtime) = CreateDialog(code, arrival);
        Numbers(dialog).DepartureFlightNumber = departure;
        var original = SetOriginal(dialog, "XY", "123");

        await InvokeAsync(dialog, "UpdateAsync", original.Id, null);

        runtime.Requests.ShouldBe(1);
        var request = runtime.Planning.ShouldNotBeNull();
        request.FlightNumbersChanged.ShouldBe(changed);
        request.CustomerCode.ShouldBe(changed && code.Length > 0 ? code.ToUpperInvariant() : null);
        request.ArrivalFlightNumber.ShouldBe(changed ? arrival : null);
        request.DepartureFlightNumber.ShouldBe(changed ? departure : null);
        runtime.PlanningVersion.ShouldBe(original.RowVersion);
    }

    [Fact]
    public async Task Non_flight_planning_can_clear_all_three_fields()
    {
        var (dialog, runtime) = CreateDialog(null, "");
        SetModel(dialog, "IsFlight", false);
        var original = SetOriginal(dialog, "XY", "123", isFlight: false);

        await InvokeAsync(dialog, "UpdateAsync", original.Id, null);

        var request = runtime.Planning.ShouldNotBeNull();
        request.FlightNumbersChanged.ShouldBeTrue();
        request.CustomerCode.ShouldBeNull();
        request.ArrivalFlightNumber.ShouldBeNull();
        request.DepartureFlightNumber.ShouldBeNull();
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
        Numbers(dialog).ArrivalFlightNumber = "";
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
            SetOriginal(dialog, "XY", "123");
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
        ReadField<string?>(dialog, "errorMessage").ShouldBeNull();
        var validation = ReadField<DialogValidation>(dialog, "validation");
        validation.HasError(field).ShouldBeTrue();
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
        ReadField<string?>(dialog, "errorMessage").ShouldBeNull();
        var validation = ReadField<DialogValidation>(dialog, "validation");
        validation.For("AircraftTypeId").ShouldContain("Aircraft type is required.");
        runtime.Requests.ShouldBe(0);
    }

    [Theory]
    [InlineData("XY", "", null)]
    [InlineData("RJ1", "123", null)]
    [InlineData("X-", "123", null)]
    [InlineData("５Y", "123", null)]
    [InlineData("XY", "12345", null)]
    [InlineData("XY", "XY12", null)]
    [InlineData("XY", "123A", null)]
    [InlineData("XY", "12/3", null)]
    [InlineData("XY", " 13 ", null)]
    [InlineData("XY", "١٢٣", null)]
    [InlineData("XY", "123", "12345")]
    [InlineData("XY", "123", "XY1")]
    [InlineData("XY", "123", "12/3")]
    [InlineData("XY", "123", "١٢٣")]
    public async Task First_next_rejects_bad_numbers_locally(string? code, string arrival, string? departure)
    {
        var (dialog, runtime) = CreateDialog(code, arrival);
        Numbers(dialog).DepartureFlightNumber = departure;

        await InvokeAsync(dialog, "NextAsync");

        ReadField<int>(dialog, "step").ShouldBe(0);
        ReadField<string?>(dialog, "errorMessage").ShouldBeNull();
        var validation = ReadField<DialogValidation>(dialog, "validation");
        var field = departure is not null ? "DepartureFlightNumber" : code != "XY" ? "CustomerCode" : "ArrivalFlightNumber";
        validation.HasError(field).ShouldBeTrue();
        runtime.Requests.ShouldBe(0);
        runtime.Writes.ShouldBe(0);
    }

    [Theory]
    [InlineData(false, null, "1", null)]
    [InlineData(false, "XY", "1", null)]
    [InlineData(true, "0", "0012", "0034")]
    [InlineData(true, "XY", "1234", "0123")]
    [InlineData(false, "5Y", "0000", "0")]
    [InlineData(true, "12", "12", "12")]
    public async Task First_next_accepts_valid_numbers_locally_without_writes(
        bool bulkMode, string? code, string arrival, string? departure)
    {
        var (dialog, runtime) = CreateDialog(code, arrival, bulkMode);
        Numbers(dialog).DepartureFlightNumber = departure;

        await InvokeAsync(dialog, "NextAsync");

        ReadField<int>(dialog, "step").ShouldBe(1);
        ReadField<string?>(dialog, "errorMessage").ShouldBeNull();
        Numbers(dialog).ArrivalFlightNumber.ShouldBe(arrival);
        runtime.Requests.ShouldBe(0);
        runtime.Writes.ShouldBe(0);
    }

    [Fact]
    public async Task Unrelated_planning_edits_do_not_require_reentering_a_legacy_number()
    {
        var (dialog, runtime) = CreateDialog(null, "");
        var original = SetOriginal(dialog, null, null);

        await InvokeAsync(dialog, "NextAsync");

        ReadField<int>(dialog, "step").ShouldBe(1);
        await InvokeAsync(dialog, "UpdateAsync", original.Id, null);
        runtime.Planning.ShouldNotBeNull().FlightNumbersChanged.ShouldBeFalse();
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
        ReadField<string?>(dialog, "errorMessage").ShouldBeNull();
        var validation = ReadField<DialogValidation>(dialog, "validation");
        validation.For("StationId").ShouldContain("Station is required.");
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
            request.CustomerCode.ShouldBe("XY");
            request.ArrivalFlightNumber.ShouldBeNull();
            request.DepartureFlightNumber.ShouldBeNull();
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
            request.CustomerCode.ShouldBe("XY");
            request.ArrivalFlightNumber.ShouldBeNull();
            request.DepartureFlightNumber.ShouldBeNull();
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

        ReadField<string?>(dialog, "errorMessage").ShouldBeNull();
        var validation = ReadField<DialogValidation>(dialog, "validation");
        validation.For("PlannedServiceIds").Single().ShouldContain("must be the only planned service");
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
        ReadField<string?>(dialog, "errorMessage").ShouldBeNull();
        var validation = ReadField<DialogValidation>(dialog, "validation");
        validation.For("ScheduledArrivalUtc").Single().ShouldContain(message);
        runtime.Writes.ShouldBe(0);
    }

    [Fact]
    public async Task Bulk_save_returns_to_the_first_invalid_step_with_all_its_errors_and_no_summary()
    {
        var (dialog, runtime) = CreateDialog("XY", "", bulkMode: true);
        SetModel(dialog, "AircraftTypeId", null);
        SetModel(dialog, "Weekdays", new HashSet<DayOfWeek>());
        SetField(dialog, "step", 2);

        await InvokeAsync(dialog, "SubmitAsync");

        var validation = ReadField<DialogValidation>(dialog, "validation");
        ReadField<int>(dialog, "step").ShouldBe(0);
        validation.HasError("ArrivalFlightNumber").ShouldBeTrue();
        validation.HasError("AircraftTypeId").ShouldBeTrue();
        validation.HasError("Weekdays").ShouldBeTrue();
        ReadField<string?>(dialog, "errorMessage").ShouldBeNull();

        Numbers(dialog).ArrivalFlightNumber = "123";
        SetModel(dialog, "AircraftTypeId", Guid.NewGuid());
        SetModel(dialog, "Weekdays", new HashSet<DayOfWeek> { DayOfWeek.Thursday });
        await InvokeAsync(dialog, "SubmitAsync");

        ReadField<int>(dialog, "step").ShouldBe(1);
        validation.Count.ShouldBe(1);
        validation.HasError("SelectedScheduleDates").ShouldBeTrue();
        ReadField<string?>(dialog, "errorMessage").ShouldBeNull();

        SetModel(dialog, "SelectedScheduleDates", new HashSet<DateOnly> { new(2026, 11, 5) });
        await InvokeAsync(dialog, "SubmitAsync");

        ReadField<int>(dialog, "step").ShouldBe(2);
        validation.Count.ShouldBe(1);
        validation.HasError("PlannedServiceIds").ShouldBeTrue();
        ReadField<string?>(dialog, "errorMessage").ShouldBeNull();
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
        typeof(ScheduleFlightDialog).GetMethod("OnCustomerChanged", BindingFlags.Instance | BindingFlags.NonPublic)!.Invoke(dialog, null);
        Numbers(dialog).ArrivalFlightNumber = flightNumber;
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

    private static FlightNumberInput Numbers(ScheduleFlightDialog dialog)
    {
        var model = ReadField<object>(dialog, "model");
        return (FlightNumberInput)model.GetType().GetProperty("Numbers")!.GetValue(model)!;
    }

    private static FlightDetail SetOriginal(ScheduleFlightDialog dialog, string? customerCode, string? arrival, bool isFlight = true)
    {
        var date = new DateTimeOffset(2026, 11, 5, 10, 0, 0, TimeSpan.Zero);
        var original = new FlightDetail(Guid.NewGuid(), arrival is null ? null : $"{customerCode} {arrival}", Guid.NewGuid(), customerCode, "Test customer",
            Guid.NewGuid(), "MED", "Medina", Guid.NewGuid(), "Transit", null, null, date, date.AddHours(2), false,
            [], [], date, null, "saved-version", "Asia/Riyadh", CanEditSchedule: true, IsFlight: isFlight,
            CustomerCode: customerCode, ArrivalFlightNumber: arrival);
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
            if (method != "GET")
                LastRequest = JsonSerializer.SerializeToElement(args[2], JsonSerializerOptions.Web);
            if (Rejection is not null)
                throw Rejection;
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
                ScheduledTimeZoneId = bulk.TimeZoneId;
                response = JsonSerializer.Serialize(new[] { Guid.NewGuid() });
            }
            else
            {
                Writes++;
                var scheduled = (ScheduleFlightRequestModel)args[2]!;
                SingleSchedule = scheduled;
                ScheduledArrivalUtc = scheduled.ScheduledArrivalUtc;
                response = JsonSerializer.Serialize(Guid.NewGuid());
            }
            return (TValue)(object)response;
        }
    }
}
