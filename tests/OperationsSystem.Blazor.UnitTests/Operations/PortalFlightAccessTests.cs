using System.Reflection;
using System.Text.Json;
using Microsoft.AspNetCore.Components;
using Microsoft.AspNetCore.Components.Web;
using Microsoft.AspNetCore.WebUtilities;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.JSInterop;
using OperationsSystem.Blazor.Client;
using OperationsSystem.Blazor.Client.Api;
using OperationsSystem.Blazor.Client.Auth;
using OperationsSystem.Blazor.Client.Features.Operations.Components;
using OperationsSystem.Blazor.Client.Features.Operations.Pages;
using OperationsSystem.Blazor.Client.Localization;
using OperationsSystem.Blazor.Client.Shared;
using OperationsSystem.Blazor.Client.State;
using Radzen.Blazor;
using Shouldly;

namespace OperationsSystem.Blazor.UnitTests.Operations;

public sealed class PortalFlightAccessTests
{
    [Fact]
    public async Task Duplicate_links_require_a_visible_existing_flight_and_the_expected_error_code()
    {
        var details = Flight(unassigned: true);
        var issue = JsonSerializer.Deserialize<FlightScheduleImportIssue>(JsonSerializer.Serialize(new
        {
            row = 5, code = "Operations.FlightImport.DuplicateExisting", message = "Flight already exists.",
            existingFlightId = details.Id, existingFlightNumber = details.FlightNumber, existingFlightIsDiscoveryOnly = true
        }), JsonSerializerOptions.Web)!;
        var html = await RenderAsync<DuplicateFlightLink>(details, new()
        {
            [nameof(DuplicateFlightLink.Flight)] = issue.ExistingFlight
        });

        html.ShouldContain("Open existing flight SV100");
        html.ShouldContain("type=\"button\"");
        (issue with { Code = "Operations.Flight.NearbyArrival" }).ExistingFlight.ShouldBe(issue.ExistingFlight);
        (issue with { Code = "Operations.FlightImport.DuplicateWorkbook" }).ExistingFlight.ShouldBeNull();
        (issue with { ExistingFlightId = null }).ExistingFlight.ShouldBeNull();
        DuplicateFlight.From(new ApiException(409, """{"code":"Operations.Flight.DuplicateArrival"}"""), out _).ShouldBeNull();
        DuplicateFlight.From(new ApiException(409, """{"code":"Operations.Flight.DuplicateArrival","existingFlightId":"bad"}"""), out _).ShouldBeNull();
    }

    [Theory]
    [InlineData(true, false, true)]
    [InlineData(false, false, false)]
    [InlineData(true, true, false)]
    public async Task Flight_inputs_show_only_the_arrival_as_required_for_new_flights(bool flight, bool legacy, bool required)
    {
        var html = await RenderAsync<FlightNumberFields>(Flight(false), new()
        {
            [nameof(FlightNumberFields.IsFlight)] = flight,
            [nameof(FlightNumberFields.AllowUnnumberedEdit)] = legacy,
            [nameof(FlightNumberFields.Numbers)] = legacy ? new FlightNumberInput() : new FlightNumberInput("rj", "012", "0034")
        });

        var inputs = html.Split("<input").Skip(1).Select(part => part.Split('>')[0]).ToArray();
        html.ShouldContain($"role=\"group\" aria-label=\"{UiStrings.OperationsDashboard.FlightNumber}\"");
        inputs.Length.ShouldBe(3);
        inputs[0].ShouldContain($"aria-label=\"{UiStrings.Flights.CustomerCode}\"");
        inputs[1].ShouldContain($"aria-label=\"{UiStrings.Flights.ArrivalFlightNumber}\"");
        inputs[2].ShouldContain($"aria-label=\"{UiStrings.Flights.DepartureFlightNumber}\"");
        inputs[0].ShouldNotContain("aria-required");
        inputs[0].ShouldContain("maxlength=\"2\"");
        inputs[1].Contains("aria-required=\"true\"").ShouldBe(required);
        inputs[2].ShouldNotContain("aria-required");
        foreach (var input in inputs.Skip(1))
        {
            input.ShouldContain("inputmode=\"numeric\"");
            input.ShouldContain("maxlength=\"4\"");
        }
        if (!legacy)
        {
            inputs[0].ShouldContain("value=\"RJ\"");
            inputs[1].ShouldContain("value=\"012\"");
            inputs[2].ShouldContain("value=\"0034\"");
        }
    }

    [Theory]
    [InlineData("sv", "0001", "0023", true, true)]
    [InlineData(null, "0123", null, true, true)]
    [InlineData("12", "12", null, true, true)]
    [InlineData("5Y1", "0001", "0023", true, false)]
    [InlineData("SV", "SV11", null, true, false)]
    [InlineData("SV", "12/1", null, true, false)]
    [InlineData("SV", "12345", null, true, false)]
    [InlineData("SV", "1", "SV1", true, false)]
    [InlineData("SV", "1", "12345", true, false)]
    [InlineData("SV", "", null, true, false)]
    [InlineData("SV", "", null, false, true)]
    [InlineData(null, "", "0001", false, true)]
    [InlineData("SV", "12-3", null, false, false)]
    public async Task Ad_hoc_creation_uses_the_customer_code_and_validates_each_number(
        string? code, string arrival, string? departure, bool isFlight, bool valid)
    {
        var customer = new CustomerOption(Guid.NewGuid(), code, "Customer");
        var request = await ReadAdHocRequestAsync(customer, arrival, isFlight, departure: departure);

        if (valid)
        {
            request.ShouldNotBeNull().CustomerCode.ShouldBe(code?.ToUpperInvariant());
            request.ArrivalFlightNumber.ShouldBe(arrival.Length == 0 ? null : arrival);
            request.DepartureFlightNumber.ShouldBe(departure);
        }
        else
            request.ShouldBeNull();
    }

    [Theory]
    [InlineData(true, false, false, false, false)]
    [InlineData(false, false, false, false, true)]
    [InlineData(false, false, false, true, true)]
    [InlineData(true, true, false, false, true)]
    [InlineData(true, true, false, true, true)]
    [InlineData(true, true, true, false, false)]
    [InlineData(true, true, true, true, true)]
    [InlineData(false, true, true, false, true)]
    public async Task Ad_hoc_scheduled_aircraft_is_required_only_for_new_flights_and_flights_already_typed(
        bool isFlight, bool editing, bool previouslyTyped, bool selectType, bool valid)
    {
        var customer = new CustomerOption(Guid.NewGuid(), "RJ", "Customer");
        var saved = editing ? Flight(false) with
        {
            CustomerId = customer.Id, IsFlight = isFlight, IsAdHocFlight = true, CanEditFlightDetails = true,
            AircraftTypeId = previouslyTyped ? Guid.NewGuid() : null
        } : null;
        await using var dialog = new AdHocFlightDetailsDialog();
        ConfigureAdHoc(dialog, customer, "0123", isFlight, saved, null);
        const BindingFlags flags = BindingFlags.Instance | BindingFlags.NonPublic;
        var selected = selectType ? Guid.NewGuid() : (Guid?)null;
        typeof(AdHocFlightDetailsDialog).GetField("aircraftTypeId", flags)!.SetValue(dialog, selected);
        var request = (AdHocFlightDetails?)typeof(AdHocFlightDetailsDialog).GetMethod("ReadRequest", flags)!.Invoke(dialog, null);

        if (!valid)
        {
            request.ShouldBeNull();
            var validation = (DialogValidation)typeof(AdHocFlightDetailsDialog).GetField("validation", flags)!.GetValue(dialog)!;
            validation.Messages.ShouldContain(UiStrings.Flights.SelectAircraftType);
            return;
        }

        request.ShouldNotBeNull().AircraftTypeId.ShouldBe(selected);
        request.AircraftTypeChanged.ShouldBe(editing && (previouslyTyped || selectType));
    }

    [Fact]
    public async Task Ad_hoc_edits_show_a_saved_aircraft_model_even_after_it_leaves_the_catalog()
    {
        var saved = Flight(false) with
        {
            IsAdHocFlight = true, CanEditFlightDetails = true,
            AircraftTypeId = Guid.NewGuid(), AircraftTypeModel = "A350"
        };
        var html = await RenderAsync<AdHocFlightDetailsDialog>(saved, new()
        {
            [nameof(AdHocFlightDetailsDialog.EditingFlight)] = saved
        });
        html.ShouldContain(UiStrings.Flights.ScheduledAircraftType);
        html.ShouldContain("A350");
    }

    [Theory]
    [InlineData(null, null, null)]
    [InlineData("5Y", "0012", "0004")]
    [InlineData(null, "0012", null)]
    public async Task Ad_hoc_time_only_edits_preserve_blank_or_custom_numbers_even_when_the_customer_has_an_Iata_code(
        string? code, string? arrival, string? departure)
    {
        var sta = new DateTimeOffset(2026, 12, 1, 9, 0, 0, TimeSpan.Zero);
        var saved = Flight(false) with
        {
            IsAdHocFlight = true, CanEditFlightDetails = true, CustomerIataCode = "RJ",
            AircraftTypeId = Guid.NewGuid(), AircraftTypeModel = "A350",
            FlightNumber = null, CustomerCode = code, ArrivalFlightNumber = arrival, DepartureFlightNumber = departure,
            ScheduledArrivalUtc = sta, ScheduledDepartureUtc = sta.AddHours(1)
        };
        await using var services = new ServiceCollection().AddLogging()
            .AddSingleton<IJSRuntime>(new FlightRuntime(saved)).AddPortalClientServices().BuildServiceProvider();
        await using var dialog = new AdHocFlightDetailsDialog();
        const BindingFlags flags = BindingFlags.Instance | BindingFlags.NonPublic;
        var type = typeof(AdHocFlightDetailsDialog);
        type.GetProperty(nameof(AdHocFlightDetailsDialog.EditingFlight))!.SetValue(dialog, saved);
        type.GetProperty("MasterData", flags)!.SetValue(dialog, services.GetRequiredService<MasterDataApiClient>());

        await (Task)type.GetMethod("LoadAsync", flags)!.Invoke(dialog, null)!;
        var time = (PortalOperationTime)type.GetField("arrivalTime", flags)!.GetValue(dialog)!;
        time.Local = time.Local!.Value.AddMinutes(5);
        var request = (AdHocFlightDetails?)type.GetMethod("ReadRequest", flags)!.Invoke(dialog, null);

        request.ShouldNotBeNull().ScheduledArrivalUtc.ShouldBe(sta.AddMinutes(5));
        request.AircraftTypeId.ShouldBe(saved.AircraftTypeId);
        request.AircraftTypeChanged.ShouldBeFalse();
        request.CustomerCode.ShouldBe(code);
        request.ArrivalFlightNumber.ShouldBe(arrival);
        request.DepartureFlightNumber.ShouldBe(departure);
    }

    [Fact]
    public async Task Ad_hoc_edits_leave_a_legacy_flight_untouched_only_when_the_customer_and_fields_are_unchanged()
    {
        var saved = Flight(unassigned: false) with { IsAdHocFlight = true, CanEditFlightDetails = true, FlightNumber = null };
        var customer = new CustomerOption(saved.CustomerId, null, "Customer");

        (await ReadAdHocRequestAsync(customer, "", true, saved)).ShouldNotBeNull();
        (await ReadAdHocRequestAsync(customer with { Id = Guid.NewGuid() }, "", true, saved)).ShouldBeNull();
        (await ReadAdHocRequestAsync(customer, "OLD-123", true, saved)).ShouldBeNull();
    }

    [Theory]
    [InlineData(false, false)]
    [InlineData(true, false)]
    [InlineData(false, true)]
    public async Task Ad_hoc_warning_without_a_visible_match_requires_explicit_confirmation_on_the_same_flight(
        bool admin, bool edit)
    {
        var details = Flight(false) with { IsAdHocFlight = true, CanEditFlightDetails = true };
        var runtime = new FlightRuntime(details);
        await using var services = new ServiceCollection().AddLogging()
            .AddSingleton<IJSRuntime>(runtime).AddPortalClientServices().BuildServiceProvider();
        await using var dialog = new AdHocFlightDetailsDialog();
        ConfigureAdHoc(dialog, new CustomerOption(details.CustomerId, "sv", "Customer"), "0120", true, edit ? details : null, "0021");
        const BindingFlags flags = BindingFlags.Instance | BindingFlags.NonPublic;
        var type = typeof(AdHocFlightDetailsDialog);
        type.GetProperty("Operations", flags)!.SetValue(dialog, services.GetRequiredService<OperationsApiClient>());
        type.GetProperty(nameof(AdHocFlightDetailsDialog.AdministratorEntry))!.SetValue(dialog, admin);
        type.GetField("stationId", flags)!.SetValue(dialog, details.StationId);
        var aircraftTypeId = Guid.NewGuid();
        type.GetField("aircraftTypeId", flags)!.SetValue(dialog, aircraftTypeId);

        await Invoke("SaveAsync");
        await Invoke("SaveAsync");
        runtime.AdHocRequests.Count.ShouldBe(1);
        var first = runtime.AdHocRequests[0];
        first.Request.GetProperty("aircraftTypeId").GetGuid().ShouldBe(aircraftTypeId);
        first.Request.GetProperty("customerCode").GetString().ShouldBe("SV");
        first.Request.GetProperty("arrivalFlightNumber").GetString().ShouldBe("0120");
        first.Request.GetProperty("departureFlightNumber").GetString().ShouldBe("0021");
        first.Request.TryGetProperty("flightNumber", out _).ShouldBeFalse();
        first.Request.GetProperty("arrivalWarningConfirmation").ValueKind.ShouldBe(JsonValueKind.Null);
        type.GetField("existingFlight", flags)!.GetValue(dialog).ShouldBeNull();
        await Invoke("ProceedAsync");
        var confirmed = runtime.AdHocRequests[1];
        confirmed.Path.ShouldBe(first.Path);
        confirmed.Request.GetProperty("aircraftTypeId").GetGuid().ShouldBe(aircraftTypeId);
        confirmed.Request.GetProperty("arrivalWarningConfirmation").GetString().ShouldBe("nearby");
        type.GetMethod("ChangeCustomer", flags)!.Invoke(dialog, null);
        await Invoke("ProceedAsync");
        runtime.AdHocRequests.Count.ShouldBe(2);

        Task Invoke(string method) => (Task)type.GetMethod(method, flags)!.Invoke(dialog, null)!;
    }

    private static async Task<AdHocFlightDetails?> ReadAdHocRequestAsync(CustomerOption customer, string number, bool isFlight,
        PortalFlightOperations? editing = null, string? departure = null)
    {
        await using var dialog = new AdHocFlightDetailsDialog();
        ConfigureAdHoc(dialog, customer, number, isFlight, editing, departure);
        return (AdHocFlightDetails?)typeof(AdHocFlightDetailsDialog)
            .GetMethod("ReadRequest", BindingFlags.Instance | BindingFlags.NonPublic)!.Invoke(dialog, null);
    }

    private static void ConfigureAdHoc(AdHocFlightDetailsDialog dialog, CustomerOption customer, string number, bool isFlight,
        PortalFlightOperations? editing, string? departure)
    {
        const BindingFlags flags = BindingFlags.Instance | BindingFlags.NonPublic;
        var type = typeof(AdHocFlightDetailsDialog);
        var zone = StationTimeZone.FromId("UTC");
        var arrival = new DateTimeOffset(2026, 12, 1, 9, 0, 0, TimeSpan.Zero);
        type.GetProperty(nameof(AdHocFlightDetailsDialog.EditingFlight))!.SetValue(dialog, editing);
        type.GetField("customers", flags)!.SetValue(dialog, new[] { customer });
        type.GetField("customerId", flags)!.SetValue(dialog, customer.Id);
        type.GetField("aircraftTypeId", flags)!.SetValue(dialog, editing is null && isFlight ? Guid.NewGuid() : editing?.AircraftTypeId);
        type.GetMethod("ChangeCustomer", flags)!.Invoke(dialog, null);
        var numbers = (FlightNumberInput)type.GetField("numbers", flags)!.GetValue(dialog)!;
        numbers.ArrivalFlightNumber = number;
        numbers.DepartureFlightNumber = departure;
        type.GetField("isFlight", flags)!.SetValue(dialog, isFlight);
        type.GetField("arrivalTime", flags)!.SetValue(dialog, new PortalOperationTime(zone, arrival));
        type.GetField("departureTime", flags)!.SetValue(dialog, new PortalOperationTime(zone, arrival.AddHours(1)));
    }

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
    [InlineData(false, true)]
    [InlineData(true, true)]
    [InlineData(true, false)]
    public async Task Arrival_defaults_to_the_scheduled_type_and_keeps_the_employee_selection_after_validation(
        bool adHoc, bool hasScheduledType)
    {
        var details = Flight(false) with
        {
            IsAdHocFlight = adHoc, AircraftTypeId = hasScheduledType ? Guid.NewGuid() : null,
            AircraftTypeModel = hasScheduledType ? "A320" : null
        };
        var replacement = new AircraftTypeOption(Guid.NewGuid(), AircraftManufacturer.Boeing, "B737");
        var probe = new GridProbe();
        var runtime = new FlightRuntime(details) { AircraftTypes = [replacement] };
        await using var services = GridServices(runtime, probe);
        await services.GetRequiredService<AuthSession>().InitializeAsync();
        await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());
        await renderer.Dispatcher.InvokeAsync(async () =>
        {
            var dialog = await renderer.RenderComponentAsync<PortalFlightWorkDialog>(ParameterView.FromDictionary(
                new Dictionary<string, object?> { [nameof(PortalFlightWorkDialog.FlightId)] = details.Id }));
            var picker = probe.SingleSelects.Single();
            picker.Value.ShouldBe(details.AircraftTypeId);
            picker.Disabled.ShouldBeFalse();
            var next = probe.Buttons.Single(button => button.Text == "Next");
            await next.Click.InvokeAsync(new());
            dialog.ToHtmlString().Contains("Aircraft type is required.").ShouldBe(!hasScheduledType);

            await picker.ValueChanged.InvokeAsync(replacement.Id);
            await next.Click.InvokeAsync(new());
            dialog.ToHtmlString().ShouldContain("REG. No is required.");
            dialog.ToHtmlString().ShouldContain("aria-describedby=\"portal-field-error-arrival-time\"");
            dialog.ToHtmlString().ShouldContain("aria-describedby=\"portal-field-error-arrival-tail\"");
            dialog.ToHtmlString().ShouldNotContain("Review the highlighted fields");
            dialog.ToHtmlString().ShouldNotContain("Aircraft type is required.");
            picker.Value.ShouldBe(replacement.Id);
        });
    }

    [Fact]
    public async Task Planned_cancellation_marks_both_missing_fields_and_clears_only_the_corrected_error()
    {
        var details = Flight(false) with { CanSaveCancellation = true };
        var probe = new GridProbe();
        await using var services = GridServices(new FlightRuntime(details), probe);
        await services.GetRequiredService<AuthSession>().InitializeAsync();
        await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());
        await renderer.Dispatcher.InvokeAsync(async () =>
        {
            var dialog = await renderer.RenderComponentAsync<PortalFlightCancellationDialog>(ParameterView.FromDictionary(
                new Dictionary<string, object?> { [nameof(PortalFlightCancellationDialog.FlightId)] = details.Id }));
            var date = probe.DateFields.Single();
            date.Time.Local = null;
            await probe.CancellationType!.ValueChanged.InvokeAsync(PortalCancellationType.Planned);
            await probe.Buttons.Single(button => button.Text == "Submit cancellation").Click.InvokeAsync(new());
            dialog.ToHtmlString().ShouldContain("portal-field-error-cancellation-date");
            dialog.ToHtmlString().ShouldContain("aria-describedby=\"portal-field-error-cancellation-remarks\"");
            probe.Messages.ShouldBeEmpty();

            date.Time.Local = new DateTime(2026, 12, 19, 10, 0, 0);
            await date.Changed.InvokeAsync();
            dialog.ToHtmlString().ShouldNotContain("portal-field-error-cancellation-date");
            dialog.ToHtmlString().ShouldContain("Enter remarks for a planned cancellation.");
        });
    }

    [Theory]
    [InlineData(-1381, false)]
    [InlineData(-1380, true)]
    [InlineData(1380, true)]
    [InlineData(1381, false)]
    public async Task Arrival_step_allows_23_elapsed_hours_either_side_of_sta_even_across_dst(int minutes, bool allowed)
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
        var validation = (DialogValidation)type.GetField("validation", flags)!.GetValue(dialog)!;
        validation.HasError("arrival-time").ShouldBe(!allowed);
    }

    [Theory]
    [InlineData(1, "serviceChanges")]
    [InlineData(2, "taskChanges")]
    public async Task Editing_only_TLB_keeps_the_work_order_reference_and_sends_an_explicit_clear(int step, string changes)
    {
        var staff = new PortalStaffSnapshot(Guid.NewGuid(), "Employee", "E1");
        var user = new AuthenticatedUser(Guid.NewGuid(), "staff@example.test", "Employee", Guid.NewGuid(), "Operations",
            UserTypes.StationStaff, staff.StaffMemberId, "Direct", false, false,
            [OperationsPermissions.FlightsView, OperationsPermissions.FlightsOperate]);
        var start = new DateTimeOffset(2026, 12, 1, 9, 0, 0, TimeSpan.Zero);
        var serviceId = Guid.NewGuid();
        PortalFlightPerformer Shift() => new(Guid.NewGuid(), staff.StaffMemberId, staff.FullName, staff.EmployeeId, start, null);
        var details = Flight(false) with
        {
            CurrentStaffMemberId = staff.StaffMemberId, ScheduledArrivalUtc = start,
            ArrivalSubmissions = [new(Guid.NewGuid(), staff, start, Guid.NewGuid(), "A320", "HZ-100", null, staff, null, true, start)],
            CanSaveServices = true, AllowedServiceIds = [serviceId], CanSaveTasks = true,
            Services = [new(Guid.NewGuid(), serviceId, "Transit", start, null, "WO-1", null, [Shift()], [],
                true, true, true, true, null, null, user.Id, false, Tlb: "TLB-1")],
            Tasks = [new(Guid.NewGuid(), 0, null, null, null, start, null, "WO-2", null, [Shift()], [], [], [], [],
                true, true, true, true, null, null, user.Id, false, Tlb: "TLB-2")]
        };
        var runtime = new FlightRuntime(details, user);
        var probe = new GridProbe();
        await using var services = GridServices(runtime, probe);
        await services.GetRequiredService<AuthSession>().InitializeAsync();
        await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());
        await renderer.Dispatcher.InvokeAsync(async () =>
        {
            var dialog = await renderer.RenderComponentAsync<PortalFlightWorkDialog>(ParameterView.FromDictionary(
                new Dictionary<string, object?>
                {
                    [nameof(PortalFlightWorkDialog.FlightId)] = details.Id,
                    [nameof(PortalFlightWorkDialog.InitialStep)] = step
                }));
            dialog.ToHtmlString().ShouldContain("Work Order Ref");
            var tlb = probe.TextBoxes.Single(box => box.Value == $"TLB-{step}");
            tlb.Disabled.ShouldBeFalse();
            var save = probe.Buttons.Single(button => button.Text == "Save");
            await tlb.ValueChanged.InvokeAsync(new string('1', 201));
            await save.Click.InvokeAsync(new());
            dialog.ToHtmlString().ShouldContain("TLB for");
            runtime.WorkRequest.ShouldBeNull();

            await tlb.ValueChanged.InvokeAsync(" ");
            await save.Click.InvokeAsync(new());
            var input = runtime.WorkPayload.GetProperty(changes)[0].GetProperty("input");
            input.GetProperty("customerReferenceNumber").GetString().ShouldBe($"WO-{step}");
            input.GetProperty("tlb").ValueKind.ShouldBe(JsonValueKind.Null);
        });
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task Correcting_an_actual_saves_adjusted_work_and_performers_from_the_original_periods(bool arrival)
    {
        var staff = new PortalStaffSnapshot(Guid.NewGuid(), "Employee", "E1");
        var user = new AuthenticatedUser(Guid.NewGuid(), "staff@example.test", "Employee", Guid.NewGuid(), "Operations",
            UserTypes.StationStaff, staff.StaffMemberId, "Direct", false, false,
            [OperationsPermissions.FlightsView, OperationsPermissions.FlightsOperate]);
        var ata = new DateTimeOffset(2026, 12, 1, 9, 0, 0, TimeSpan.Zero);
        var atd = ata.AddHours(1);
        var start = ata.AddMinutes(5);
        var end = atd.AddMinutes(-5);
        PortalFlightPerformer Shift() => new(Guid.NewGuid(), staff.StaffMemberId, staff.FullName, staff.EmployeeId,
            start.AddMinutes(5), end.AddMinutes(-5));
        var serviceId = Guid.NewGuid();
        var details = Flight(false) with
        {
            CurrentStaffMemberId = staff.StaffMemberId, ScheduledArrivalUtc = ata, ScheduledDepartureUtc = atd,
            AircraftTypeId = Guid.NewGuid(), AircraftTypeModel = "B737",
            ArrivalSubmissions = [new(Guid.NewGuid(), staff, ata, Guid.NewGuid(), "A320", "HZ-100", null, staff, null, true, ata)],
            DepartureSubmissions = [new(Guid.NewGuid(), staff, atd, staff, null, true, atd, null, false)],
            CanSaveServices = true, AllowedServiceIds = [serviceId], CanSaveTasks = true,
            Services = [new(Guid.NewGuid(), serviceId, "Transit", start, end, null, null, [Shift()], [],
                true, true, true, true, null, null, user.Id, false)],
            Tasks = [new(Guid.NewGuid(), 0, null, null, null, start, end, null, null, [Shift()], [], [], [], [],
                true, true, true, true, null, null, user.Id, false)]
        };
        var runtime = new FlightRuntime(details, user);
        var probe = new GridProbe();
        await using var services = GridServices(runtime, probe);
        await services.GetRequiredService<AuthSession>().InitializeAsync();
        await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());
        await renderer.Dispatcher.InvokeAsync(async () =>
        {
            var dialog = await renderer.RenderComponentAsync<PortalFlightWorkDialog>(ParameterView.FromDictionary(
                new Dictionary<string, object?>
                {
                    [nameof(PortalFlightWorkDialog.FlightId)] = details.Id,
                    [nameof(PortalFlightWorkDialog.InitialStep)] = arrival ? 0 : 4
                }));
            var field = probe.DateFields.Single(item => item.Label == (arrival ? "ATA" : "ATD"));
            // Replay the plain HTML "Unlock to update" button before editing the rendered picker.
            var component = probe.WorkDialog.ShouldNotBeNull();
            var unlock = typeof(PortalFlightWorkDialog).GetField(arrival ? "unlockedArrivalId" : "unlockedDepartureId",
                BindingFlags.Instance | BindingFlags.NonPublic)!;
            await EventCallback.Factory.Create(component, () => unlock.SetValue(component,
                arrival ? details.ArrivalSubmissions.Single().Id : details.DepartureSubmissions.Single().Id)).InvokeAsync();
            field.Disabled.ShouldBeFalse();

            async Task ConfirmAsync(DateTimeOffset actual)
            {
                field.Time.Confirm(field.Time.ToLocal(actual), null);
                await field.Changed.InvokeAsync();
            }

            // First move the entire period outside the window, then correct just one boundary.
            await ConfirmAsync(arrival ? end.AddMinutes(1) : start.AddMinutes(-1));
            const string warning = "Check adjusted work times";
            if (arrival)
            {
                dialog.ToHtmlString().ShouldContain(warning);
                dialog.ToHtmlString().ShouldContain("Some periods are now zero minutes");
            }
            else
            {
                dialog.ToHtmlString().ShouldContain("Transit starts at");
                dialog.ToHtmlString().ShouldNotContain("Some periods are now zero minutes");
            }
            var revised = arrival ? ata.AddMinutes(20) : atd.AddMinutes(-20);
            await ConfirmAsync(revised);
            await probe.Messages.Last(message => message.Title == warning).OnDismiss.InvokeAsync();
            dialog.ToHtmlString().ShouldNotContain(warning);
            await probe.Buttons.Single(button => button.Text == "Save").Click.InvokeAsync(new());

            var request = runtime.WorkRequest.ShouldNotBeNull();
            (arrival ? request.Arrival?.Ata : request.Departure?.Atd).ShouldBe(revised);
            if (arrival)
                request.Arrival!.AircraftTypeId.ShouldBe(details.ArrivalSubmissions.Single().AircraftTypeId);
            var service = request.ServiceChanges.ShouldHaveSingleItem().Input.ShouldNotBeNull();
            var task = request.TaskChanges.ShouldHaveSingleItem().Input.ShouldNotBeNull();
            service.StartUtc.ShouldBe(arrival ? revised : start);
            service.EndUtc.ShouldBe(arrival ? end : revised);
            task.StartUtc.ShouldBe(service.StartUtc);
            task.EndUtc.ShouldBe(service.EndUtc);
            foreach (var shift in new[] { service.Performers.ShouldHaveSingleItem(), task.Performers.ShouldHaveSingleItem() })
            {
                shift.StartUtc.ShouldBe(arrival ? revised : start.AddMinutes(5));
                shift.EndUtc.ShouldBe(arrival ? end.AddMinutes(-5) : revised);
            }
        });
    }

    [Fact]
    public async Task Entering_ATD_closes_open_work_and_resources_but_requires_correction_for_a_later_start()
    {
        var staff = new PortalStaffSnapshot(Guid.NewGuid(), "Employee", "E1");
        var user = new AuthenticatedUser(Guid.NewGuid(), "staff@example.test", "Employee", Guid.NewGuid(), "Operations",
            UserTypes.StationStaff, staff.StaffMemberId, "Direct", false, false,
            [OperationsPermissions.FlightsView, OperationsPermissions.FlightsOperate]);
        var ata = new DateTimeOffset(2026, 12, 1, 1, 0, 0, TimeSpan.Zero);
        var lateStart = ata.AddMinutes(50);
        var end = ata.AddHours(1);
        var serviceId = Guid.NewGuid();
        PortalFlightResource Resource(string name, DateTimeOffset? finish) =>
            new(Guid.NewGuid(), Guid.NewGuid(), name, ResourceCalculationType.Duration, null, ata, finish, null);
        var details = Flight(false) with
        {
            CurrentStaffMemberId = staff.StaffMemberId, ScheduledArrivalUtc = ata, ScheduledDepartureUtc = end,
            ArrivalSubmissions = [new(Guid.NewGuid(), staff, ata, Guid.NewGuid(), "A320", "HZ-100", null, staff, null, true, ata)],
            CanSaveServices = true, AllowedServiceIds = [serviceId], CanSaveTasks = true,
            Services = [new(Guid.NewGuid(), serviceId, "Transit", ata, end, null, null,
                [new(Guid.NewGuid(), staff.StaffMemberId, "Sam", "E1", lateStart, end)], [],
                true, true, true, true, null, null, user.Id, false)],
            Tasks = [new(Guid.NewGuid(), 0, null, null, null, ata, null, null, null,
                [new(Guid.NewGuid(), staff.StaffMemberId, "Sam", "E1", ata, null)],
                [Resource("Jack", null)], [], [Resource("Bus", end)], [], true, true, true, true, null, null, user.Id, false)],
            CanSaveFlightResources = true, Tools = [Resource("GPU", null)], GeneralSupports = [Resource("Transport", end)],
            Materials = [new(Guid.NewGuid(), Guid.NewGuid(), "Oil", ResourceCalculationType.Quantity, 3, null, null, null)]
        };
        var runtime = new FlightRuntime(details, user);
        var probe = new GridProbe();
        await using var services = GridServices(runtime, probe);
        await services.GetRequiredService<AuthSession>().InitializeAsync();
        await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());
        await renderer.Dispatcher.InvokeAsync(async () =>
        {
            var dialog = await renderer.RenderComponentAsync<PortalFlightWorkDialog>(ParameterView.FromDictionary(
                new Dictionary<string, object?>
                {
                    [nameof(PortalFlightWorkDialog.FlightId)] = details.Id,
                    [nameof(PortalFlightWorkDialog.InitialStep)] = 4
                }));
            var atd = probe.DateFields.Single(item => item.Label == "ATD");
            atd.Disabled.ShouldBeFalse();
            var save = probe.Buttons.Single(button => button.Text == "Save");
            atd.Time.SetUtc(ata.AddMinutes(40));
            await atd.Changed.InvokeAsync();
            dialog.ToHtmlString().ShouldContain("Sam starts at 2026-12-01 01:50");
            await save.Click.InvokeAsync(new());
            runtime.WorkRequest.ShouldBeNull();
            dialog.ToHtmlString().ShouldContain("Sam starts at 2026-12-01 01:50");

            var corrected = ata.AddMinutes(55);
            atd.Time.SetUtc(corrected);
            await atd.Changed.InvokeAsync();
            dialog.ToHtmlString().ShouldNotContain("Sam starts at");
            await probe.WorkLayout.ShouldNotBeNull().StepChanged.InvokeAsync(3);
            var gpuEnd = probe.DateFields.Single(item =>
                item.ValidationField == DialogValidation.Field(details.Tools!.Single().Id, "end"));
            gpuEnd.Time.UtcOrNull.ShouldBe(corrected);
            gpuEnd.Time.SetUtc(end);
            await gpuEnd.Changed.InvokeAsync();
            await save.Click.InvokeAsync(new());
            runtime.WorkRequest.ShouldBeNull();
            dialog.ToHtmlString().ShouldContain("GPU must end at or before ATD.");
            gpuEnd.Time.SetUtc(corrected);
            await gpuEnd.Changed.InvokeAsync();
            await save.Click.InvokeAsync(new());
            var request = runtime.WorkRequest.ShouldNotBeNull();
            request.Departure.ShouldNotBeNull().Atd.ShouldBe(corrected);
            var service = request.ServiceChanges.ShouldHaveSingleItem().Input.ShouldNotBeNull();
            service.EndUtc.ShouldBe(corrected);
            var performer = service.Performers.ShouldHaveSingleItem();
            performer.StartUtc.ShouldBe(lateStart);
            performer.EndUtc.ShouldBe(corrected);
            var task = request.TaskChanges.ShouldHaveSingleItem().Input.ShouldNotBeNull();
            task.EndUtc.ShouldBe(corrected);
            task.Performers.ShouldHaveSingleItem().EndUtc.ShouldBe(corrected);
            task.Tools.ShouldHaveSingleItem().EndUtc.ShouldBe(corrected);
            task.GeneralSupports.ShouldHaveSingleItem().EndUtc.ShouldBe(corrected);
            request.Tools.ShouldNotBeNull().ShouldHaveSingleItem().EndUtc.ShouldBe(corrected);
            request.GeneralSupports.ShouldNotBeNull().ShouldHaveSingleItem().EndUtc.ShouldBe(corrected);
            request.Materials.ShouldBeNull();
        });
    }

    [Fact]
    public async Task Clearing_draft_RTR_departure_restores_task_and_employee_ends_without_undoing_arrival()
    {
        var staff = new PortalStaffSnapshot(Guid.NewGuid(), "Employee", "E1");
        var atd = new DateTimeOffset(2026, 12, 1, 9, 0, 0, TimeSpan.Zero);
        var details = Flight(false) with
        {
            CurrentStaffMemberId = staff.StaffMemberId, CanSaveReturnsToRamp = true,
            DepartureSubmissions = [new(Guid.NewGuid(), staff, atd, staff, null, true, atd, null, false)]
        };
        var start = atd.AddHours(1);
        var end = start.AddHours(1);
        var shift = new PortalFlightPerformerRequest(Guid.NewGuid(), staff.StaffMemberId, start, end.AddMinutes(-5));
        var tool = new PortalFlightResourceRequest(Guid.NewGuid(), Guid.NewGuid(), null, start.AddMinutes(20), null, null);
        var task = new PortalTaskChange(Guid.NewGuid(), new(0, null, start, end, null, null, [shift], [tool], [], [], []));
        var draft = new PortalReturnToRampDraft(Guid.NewGuid(), 1, new(new(start, null), null, [], [task]), null);
        var probe = new GridProbe();
        await using var services = GridServices(new FlightRuntime(details), probe);
        await services.GetRequiredService<AuthSession>().InitializeAsync();
        await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());
        await renderer.Dispatcher.InvokeAsync(async () =>
        {
            await renderer.RenderComponentAsync<PortalReturnToRampDialog>(ParameterView.FromDictionary(
                new Dictionary<string, object?>
                {
                    [nameof(PortalReturnToRampDialog.FlightId)] = details.Id,
                    [nameof(PortalReturnToRampDialog.DraftFlight)] = details,
                    [nameof(PortalReturnToRampDialog.Draft)] = draft
                }));
            var layout = probe.WorkLayout.ShouldNotBeNull();
            var arrival = probe.DateFields.Single(item => item.Label == "ATA");
            arrival.Time.SetUtc(start.AddMinutes(10));
            await arrival.Changed.InvokeAsync();
            await layout.StepChanged.InvokeAsync(2);
            var work = probe.WorkEditor.ShouldNotBeNull().Records.ShouldHaveSingleItem();
            var person = work.Performers.ShouldHaveSingleItem();
            work.Start.UtcOrNull.ShouldBe(start.AddMinutes(10));
            person.Start.UtcOrNull.ShouldBe(start.AddMinutes(10));

            await layout.StepChanged.InvokeAsync(3);
            var departure = probe.DateFields.Single(item => item.Label == "ATD");
            departure.Required.ShouldBeFalse();
            departure.Time.SetUtc(end.AddMinutes(-10));
            await departure.Changed.InvokeAsync();
            work.End.UtcOrNull.ShouldBe(end.AddMinutes(-10));
            person.End.UtcOrNull.ShouldBe(end.AddMinutes(-10));
            work.Tools.Single().End.UtcOrNull.ShouldBe(end.AddMinutes(-10));

            departure.Time.Confirm(null, null);
            await departure.Changed.InvokeAsync();
            work.End.UtcOrNull.ShouldBe(end);
            person.End.UtcOrNull.ShouldBe(shift.EndUtc);
            work.Tools.Single().End.UtcOrNull.ShouldBeNull();
            work.Start.UtcOrNull.ShouldBe(start.AddMinutes(10));
            person.Start.UtcOrNull.ShouldBe(start.AddMinutes(10));
        });
    }

    [Theory]
    [InlineData(1, true)]
    [InlineData(2, true)]
    [InlineData(1, false)]
    [InlineData(2, false)]
    public async Task Manual_work_defaults_to_arrival_and_new_performers_use_the_current_work_start(int step, bool hasArrival)
    {
        var service = new PlannedServiceModel(Guid.NewGuid(), "Transit", false);
        var staff = new PortalStaffSnapshot(Guid.NewGuid(), "Employee", "E1");
        var colleague = Guid.NewGuid();
        var ata = new DateTimeOffset(2026, 12, 1, 22, 15, 25, TimeSpan.Zero);
        var details = Flight(false) with
        {
            CanSaveServices = true, CanAddServices = true, CanSaveTasks = true, CanAddTasks = true,
            StationTimeZoneId = "Asia/Riyadh", ScheduledArrivalUtc = ata.AddMinutes(-30),
            CurrentStaffMemberId = staff.StaffMemberId, PlannedServices = [service], AllowedServiceIds = [service.ServiceId],
            IsFlight = hasArrival, NonFlightWorkOrderSubmittedAtUtc = hasArrival ? null : ata,
            ArrivalSubmissions = hasArrival
                ? [new(Guid.NewGuid(), staff, ata, Guid.NewGuid(), "A320", "HZ-100", null, staff, null, true, ata)]
                : []
        };
        var runtime = new FlightRuntime(details)
        {
            Staff = [new(staff.StaffMemberId, staff.FullName, staff.EmployeeId, details.StationId, "JED", "Engineer"),
                new(colleague, "Colleague", "E2", details.StationId, "JED", "Engineer")]
        };
        var probe = new GridProbe();
        await using var services = GridServices(runtime, probe);
        await services.GetRequiredService<AuthSession>().InitializeAsync();
        await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());
        await renderer.Dispatcher.InvokeAsync(async () =>
        {
            await renderer.RenderComponentAsync<PortalFlightWorkDialog>(ParameterView.FromDictionary(
                new Dictionary<string, object?>
                {
                    [nameof(PortalFlightWorkDialog.FlightId)] = details.Id,
                    [nameof(PortalFlightWorkDialog.InitialStep)] = step
                }));
            var editor = probe.WorkEditor.ShouldNotBeNull();
            var add = probe.Buttons.Single(button => button.Text == (step == 1 ? "Add service" : "Add task"));
            await add.Click.InvokeAsync(new());
            var work = editor.Records.ShouldHaveSingleItem();
            DateTime? expected = hasArrival ? editor.Zone.ToLocalDateTime(ata) : null;
            work.Start.Local.ShouldBe(expected);
            work.End.Local.ShouldBeNull();

            var picker = probe.MultiSelects.Single(select => select.Placeholder == "Select staff");
            await picker.ValueChanged.InvokeAsync([staff.StaffMemberId]);
            var first = work.Performers.ShouldHaveSingleItem();
            first.Start.Local.ShouldBe(expected);
            first.End.Local.ShouldBeNull();

            if (hasArrival)
            {
                var employeeStart = probe.DateFields.Single(field => field.Time == first.Start);
                first.Start.SetUtc(ata.AddMinutes(-1));
                await employeeStart.Changed.InvokeAsync();
                work.Start.UtcOrNull.ShouldBe(ata);
            }

            var editedStart = editor.Zone.ToLocalDateTime(ata.AddMinutes(15));
            work.Start.Local = editedStart;
            first.Start.Local = editedStart.AddMinutes(5);
            await picker.ValueChanged.InvokeAsync([staff.StaffMemberId, colleague]);
            work.Performers.Single(row => row.StaffMemberId == staff.StaffMemberId).Start.Local.ShouldBe(editedStart.AddMinutes(5));
            var second = work.Performers.Single(row => row.StaffMemberId == colleague);
            second.Start.Local.ShouldBe(editedStart);
            second.End.Local.ShouldBeNull();
        });
    }

    [Fact]
    public async Task Copy_between_performers_uses_the_station_day_and_preserves_the_targets_clock_and_precision()
    {
        var zone = StationTimeZone.FromId("Asia/Riyadh");
        var start = new DateTimeOffset(2026, 12, 1, 22, 0, 0, TimeSpan.Zero);
        var work = new PortalWorkDraft(Guid.NewGuid(), false, zone, start);
        var source = new PortalPerformerDraft(Guid.NewGuid(), zone, start) { StaffMemberId = Guid.NewGuid() };
        var saved = start.AddDays(1).AddMinutes(45).AddSeconds(25);
        var target = new PortalPerformerDraft(Guid.NewGuid(), zone, saved) { StaffMemberId = Guid.NewGuid() };
        work.Performers.AddRange([source, target]);

        var probe = new GridProbe();
        await using var services = GridServices(new FlightRuntime(Flight(false)), probe);
        await services.GetRequiredService<AuthSession>().InitializeAsync();
        await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());
        await renderer.Dispatcher.InvokeAsync(async () =>
        {
            var editor = await renderer.RenderComponentAsync<PortalWorkRecordsEditor>(ParameterView.FromDictionary(
                new Dictionary<string, object?>
                {
                    [nameof(PortalWorkRecordsEditor.FlightId)] = Guid.NewGuid(),
                    [nameof(PortalWorkRecordsEditor.Zone)] = zone,
                    [nameof(PortalWorkRecordsEditor.Records)] = new List<PortalWorkDraft> { work },
                    [nameof(PortalWorkRecordsEditor.Lookups)] = new PortalWorkLookups([], [], [], [], [], [], [], false)
                }));
            var input = probe.DateInputs.Single(item => item.ValidationField == DialogValidation.Field(target.Id, "start"));
            editor.ToHtmlString().ShouldContain("data-calendar-date=\"2026-12-02\"");
            await input.PasteDateAsync("2026-02-30");
            await input.PasteDateAsync("10:00");
            await input.PasteDateAsync("");
            await input.PasteDateAsync("2026-12-03");
            target.Start.HasChanged.ShouldBeFalse();
            target.Start.UtcOrNull.ShouldBe(saved);

            await input.PasteDateAsync("2026-12-02");
            target.Start.UtcOrNull.ShouldBe(saved.AddDays(-1));
            source.Start.UtcOrNull.ShouldBe(start);
            work.Start.UtcOrNull.ShouldBe(start);
        });
    }

    [Fact]
    public async Task Pasting_into_blank_ATD_previews_the_scheduled_station_time_and_waits_for_confirmation()
    {
        var probe = new GridProbe();
        await using var services = GridServices(new FlightRuntime(Flight(false)), probe);
        var dialogs = services.GetRequiredService<Radzen.DialogService>();
        var zone = StationTimeZone.FromId("Asia/Riyadh");
        var time = new PortalOperationTime(zone);
        var scheduled = new DateTimeOffset(2026, 12, 3, 21, 45, 0, TimeSpan.Zero);
        var changes = 0;
        await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());
        await renderer.Dispatcher.InvokeAsync(async () =>
        {
            await renderer.RenderComponentAsync<PortalOperationDateField>(ParameterView.FromDictionary(
                new Dictionary<string, object?>
                {
                    [nameof(PortalOperationDateField.Label)] = "ATD",
                    [nameof(PortalOperationDateField.Time)] = time,
                    [nameof(PortalOperationDateField.ScheduledUtc)] = scheduled,
                    [nameof(PortalOperationDateField.ConfirmOnOk)] = true,
                    [nameof(PortalOperationDateField.Changed)] = EventCallback.Factory.Create(this, () => { changes++; })
                }));
            Dictionary<string, object?>? parameters = null;
            dialogs.OnOpen += (_, _, values, _) => parameters = values;
            var input = probe.DateInputs.Single();
            var paste = input.PasteDateAsync("2 Dec 2026");
            time.Local.ShouldBeNull();
            changes.ShouldBe(0);
            var picker = await renderer.RenderComponentAsync<PortalDateTimePicker>(
                ParameterView.FromDictionary(parameters.ShouldNotBeNull()));
            var html = picker.ToHtmlString();
            html.ShouldContain("2 Dec 2026");
            html.ShouldContain("value=\"00\"");
            html.ShouldContain("value=\"45\"");
            dialogs.Close();
            await paste;
            time.Local.ShouldBeNull();
            changes.ShouldBe(0);

            paste = input.PasteDateAsync("2026-12-02");
            var confirmed = new DateTime(2026, 12, 2, 0, 50, 0);
            dialogs.Close(new PortalDateTimePicker.Selection(confirmed, scheduled));
            await paste;
            time.UtcOrNull.ShouldBe(zone.ToUtc(confirmed));
            changes.ShouldBe(1);
        });
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Confirming_work_end_adjusts_only_its_performers_and_warns_for_a_replaced_shift(bool isTask)
    {
        var zone = StationTimeZone.FromId("Asia/Riyadh");
        var start = new DateTimeOffset(2026, 12, 1, 10, 0, 0, TimeSpan.Zero);
        var end = start.AddHours(1);
        var staff = Enumerable.Range(1, 5).Select(i => new PortalCatalogChoice(Guid.NewGuid(), $"Employee {i}")).ToArray();
        PortalPerformerDraft Shift(int index, int from, int? to = null) =>
            new(Guid.NewGuid(), zone, start.AddMinutes(from), to is { } minutes ? start.AddMinutes(minutes) : null)
                { StaffMemberId = staff[index].Id };
        var work = new PortalWorkDraft(Guid.NewGuid(), isTask, zone, start);
        work.Performers.AddRange([Shift(0, 5), Shift(1, 10, 30), Shift(2, 15, 90), Shift(3, 75, 90)]);
        var other = new PortalWorkDraft(Guid.NewGuid(), isTask, zone, start);
        other.Performers.Add(Shift(0, 5));

        var probe = new GridProbe();
        await using var services = GridServices(new FlightRuntime(Flight(false)), probe);
        await services.GetRequiredService<AuthSession>().InitializeAsync();
        await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());
        await renderer.Dispatcher.InvokeAsync(async () =>
        {
            var editor = await renderer.RenderComponentAsync<PortalWorkRecordsEditor>(ParameterView.FromDictionary(
                new Dictionary<string, object?>
                {
                    [nameof(PortalWorkRecordsEditor.FlightId)] = Guid.NewGuid(),
                    [nameof(PortalWorkRecordsEditor.Zone)] = zone,
                    [nameof(PortalWorkRecordsEditor.IsTask)] = isTask,
                    [nameof(PortalWorkRecordsEditor.Records)] = new List<PortalWorkDraft> { work, other },
                    [nameof(PortalWorkRecordsEditor.Lookups)] = new PortalWorkLookups([], [], staff, [], [], [], [], false)
                }));
            var field = probe.DateFields.Single(item => item.Time == work.End);
            field.Time.Confirm(zone.ToLocalDateTime(end), null);
            await field.Changed.InvokeAsync();

            work.Performers[0].Start.UtcOrNull.ShouldBe(start.AddMinutes(5));
            work.Performers[0].End.UtcOrNull.ShouldBe(end);
            work.Performers[1].Start.UtcOrNull.ShouldBe(start.AddMinutes(10));
            work.Performers[1].End.UtcOrNull.ShouldBe(start.AddMinutes(30));
            work.Performers[2].Start.UtcOrNull.ShouldBe(start.AddMinutes(15));
            work.Performers[2].End.UtcOrNull.ShouldBe(end);
            work.Performers[3].Start.UtcOrNull.ShouldBe(start);
            work.Performers[3].End.UtcOrNull.ShouldBe(end);
            other.Performers.Single().End.Local.ShouldBeNull();

            const string warning = "Check the adjusted shift";
            var html = editor.ToHtmlString();
            html.ShouldContain(warning);
            html.ShouldContain("14:15");
            html.ShouldContain("14:30");
            await probe.Messages.Single(message => message.Title == warning).OnDismiss.InvokeAsync();
            editor.ToHtmlString().ShouldNotContain(warning);
            work.Performers[3].Start.UtcOrNull.ShouldBe(start);
            work.Performers[3].End.UtcOrNull.ShouldBe(end);

            var picker = probe.MultiSelects.First(select => select.Placeholder == "Select staff");
            await picker.ValueChanged.InvokeAsync(staff.Select(person => person.Id));
            var added = work.Performers.Single(row => row.StaffMemberId == staff[4].Id);
            added.Start.UtcOrNull.ShouldBe(start);
            added.End.UtcOrNull.ShouldBe(end);
            work.Performers[1].End.UtcOrNull.ShouldBe(start.AddMinutes(30));
        });
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Performer_edits_extend_only_the_matching_work_boundary_within_the_actuals(bool isTask)
    {
        var zone = StationTimeZone.FromId("Asia/Riyadh");
        var start = new DateTimeOffset(2026, 12, 1, 10, 0, 0, TimeSpan.Zero);
        var end = start.AddHours(1);
        var ata = start.AddMinutes(-15);
        var atd = end.AddMinutes(30);
        var work = new PortalWorkDraft(Guid.NewGuid(), isTask, zone, start, end);
        var edited = new PortalPerformerDraft(Guid.NewGuid(), zone, start) { StaffMemberId = Guid.NewGuid() };
        var other = new PortalPerformerDraft(Guid.NewGuid(), zone, start, end) { StaffMemberId = Guid.NewGuid() };
        work.Performers.AddRange([edited, other]);
        var open = new PortalWorkDraft(Guid.NewGuid(), isTask, zone, start);
        var active = new PortalPerformerDraft(Guid.NewGuid(), zone, start) { StaffMemberId = Guid.NewGuid() };
        open.Performers.Add(active);

        var probe = new GridProbe();
        await using var services = GridServices(new FlightRuntime(Flight(false)), probe);
        await services.GetRequiredService<AuthSession>().InitializeAsync();
        await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());
        await renderer.Dispatcher.InvokeAsync(async () =>
        {
            await renderer.RenderComponentAsync<PortalWorkRecordsEditor>(ParameterView.FromDictionary(
                new Dictionary<string, object?>
                {
                    [nameof(PortalWorkRecordsEditor.FlightId)] = Guid.NewGuid(),
                    [nameof(PortalWorkRecordsEditor.Zone)] = zone,
                    [nameof(PortalWorkRecordsEditor.IsTask)] = isTask,
                    [nameof(PortalWorkRecordsEditor.ActualArrival)] = ata,
                    [nameof(PortalWorkRecordsEditor.WorkBounds)] = ((DateTimeOffset?)ata, (DateTimeOffset?)atd),
                    [nameof(PortalWorkRecordsEditor.Records)] = new List<PortalWorkDraft> { work, open },
                    [nameof(PortalWorkRecordsEditor.Lookups)] = new PortalWorkLookups([], [], [], [], [], [], [], false)
                }));
            async Task EditAsync(PortalOperationTime time, string value)
            {
                var field = probe.DateFields.Single(item => item.Time == time);
                field.Disabled.ShouldBeFalse();
                field.Time.Confirm(DateTime.ParseExact($"2026-12-01 {value}", "yyyy-MM-dd HH:mm", System.Globalization.CultureInfo.InvariantCulture), null);
                await field.Changed.InvokeAsync();
            }

            await EditAsync(edited.Start, "12:45");
            work.Start.UtcOrNull.ShouldBe(ata);
            work.End.UtcOrNull.ShouldBe(end);
            edited.End.Local.ShouldBeNull();
            await EditAsync(edited.End, "14:30");
            work.End.UtcOrNull.ShouldBe(atd);
            other.Start.UtcOrNull.ShouldBe(start);
            other.End.UtcOrNull.ShouldBe(end);

            await EditAsync(edited.Start, "13:10");
            await EditAsync(edited.End, "13:50");
            work.Start.UtcOrNull.ShouldBe(ata);
            work.End.UtcOrNull.ShouldBe(atd);
            await EditAsync(edited.Start, "12:44");
            await EditAsync(edited.End, "14:31");
            work.Start.UtcOrNull.ShouldBe(ata);
            work.End.UtcOrNull.ShouldBe(atd);

            await EditAsync(active.End, "14:20");
            open.End.Local.ShouldBeNull();
        });
    }

    [Fact]
    public async Task Scheduled_service_notice_adds_only_missing_eligible_drafts_and_returns_after_removal()
    {
        var inspection = new PlannedServiceModel(Guid.NewGuid(), "Inspection", false);
        var transit = new PlannedServiceModel(Guid.NewGuid(), "Transit", false);
        var staff = new PortalStaffSnapshot(Guid.NewGuid(), "Employee", "E1");
        var ata = new DateTimeOffset(2026, 12, 1, 22, 15, 25, TimeSpan.Zero);
        var details = Flight(false) with
        {
            CanSaveServices = true, CanAddServices = true,
            StationTimeZoneId = "Asia/Riyadh", ScheduledArrivalUtc = ata.AddMinutes(-30),
            CurrentStaffMemberId = staff.StaffMemberId,
            PlannedServices = [inspection, transit, new(Guid.NewGuid(), "Restricted", false),
                new(Guid.NewGuid(), "Aircraft Per Landing", true)],
            AllowedServiceIds = [inspection.ServiceId, transit.ServiceId],
            ArrivalSubmissions = [new(Guid.NewGuid(), staff, ata, Guid.NewGuid(), "A320", "HZ-100", null, staff, null, true, ata)]
        };
        var probe = new GridProbe();
        await using var services = GridServices(new FlightRuntime(details), probe);
        await services.GetRequiredService<AuthSession>().InitializeAsync();
        await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());
        await renderer.Dispatcher.InvokeAsync(async () =>
        {
            var dialog = await renderer.RenderComponentAsync<PortalFlightWorkDialog>(ParameterView.FromDictionary(
                new Dictionary<string, object?>
                {
                    [nameof(PortalFlightWorkDialog.FlightId)] = details.Id,
                    [nameof(PortalFlightWorkDialog.InitialStep)] = 1
                }));
            var editor = probe.WorkEditor.ShouldNotBeNull();
            editor.Records.ShouldBeEmpty();
            var initial = dialog.ToHtmlString();
            initial.ShouldContain("Inspection, Transit");
            initial.ShouldNotContain("Restricted");
            initial.ShouldNotContain("Aircraft Per Landing");

            var add = probe.Buttons.Single(button => button.Text == "Add scheduled services");
            await add.Click.InvokeAsync(new());
            await add.Click.InvokeAsync(new());
            dialog.ToHtmlString().ShouldNotContain("Add scheduled service");
            editor.Records.Select(row => row.ServiceId).ShouldBe(new Guid?[] { inspection.ServiceId, transit.ServiceId });
            foreach (var row in editor.Records)
            {
                row.Start.Local.ShouldBe(editor.Zone.ToLocalDateTime(ata));
                row.HasChanges().ShouldBeTrue();
                var errors = new DialogValidation();
                var input = row.ToServiceChange(1, errors).Input.ShouldNotBeNull();
                errors.Count.ShouldBe(0);
                input.StartUtc.ShouldBe(ata);
                input.EndUtc.ShouldBeNull();
                var performer = input.Performers.ShouldHaveSingleItem();
                performer.StaffMemberId.ShouldBe(staff.StaffMemberId);
                performer.StartUtc.ShouldBe(ata);
                performer.EndUtc.ShouldBeNull();
            }

            await probe.Buttons.First(button => button.Text == "Remove service").Click.InvokeAsync(new());
            editor.MissingScheduledServices.ShouldHaveSingleItem().ShouldBe(inspection);
            dialog.ToHtmlString().ShouldContain("Add scheduled service");
            await editor.ScheduledServicesDismissed.InvokeAsync();
            dialog.ToHtmlString().ShouldNotContain("Add scheduled service");
            editor.Records.ShouldHaveSingleItem().ServiceId.ShouldBe(transit.ServiceId);
            await editor.Changed.InvokeAsync();
            dialog.ToHtmlString().ShouldNotContain("Add scheduled service");
            dialog.ToHtmlString().ShouldContain("os-pill--warning");
            editor.Records.Single().ServiceId = Guid.NewGuid();
            await editor.Changed.InvokeAsync();
            dialog.ToHtmlString().ShouldNotContain("os-pill--warning");
            dialog.ToHtmlString().ShouldContain("Add scheduled services");
            await probe.Buttons.Last(button => button.Text == "Remove service").Click.InvokeAsync(new());
            dialog.ToHtmlString().ShouldContain("Add scheduled services");
            var saved = new PortalFlightService(Guid.NewGuid(), inspection.ServiceId, inspection.Name, ata, null,
                null, null, [], [], true, true, true, true, null, null, Guid.NewGuid(), false);
            var recorded = PortalWorkDraft.From(saved, editor.Zone);
            editor.Records.Add(recorded);
            await editor.Changed.InvokeAsync();
            editor.MissingScheduledServices.ShouldHaveSingleItem().ShouldBe(transit);
            await probe.Buttons.Last(button => button.Text == "Add scheduled service").Click.InvokeAsync(new());
            editor.Records.Count.ShouldBe(2);
            editor.Records.First().ShouldBeSameAs(recorded);
            editor.Records.Last().ServiceId.ShouldBe(transit.ServiceId);
            recorded.Deleted = true;
            await editor.Changed.InvokeAsync();
            editor.MissingScheduledServices.ShouldHaveSingleItem().ShouldBe(inspection);
        });
    }

    [Fact]
    public async Task Departure_can_be_saved_with_unstarted_and_omitted_planned_services()
    {
        var staff = new PortalStaffSnapshot(Guid.NewGuid(), "Employee", "E1");
        var ata = new DateTimeOffset(2026, 12, 1, 9, 0, 0, TimeSpan.Zero);
        var atd = ata.AddHours(1);
        var details = Flight(unassigned: false) with
        {
            CurrentStaffMemberId = staff.StaffMemberId,
            PlannedServices = [new(Guid.NewGuid(), "Transit", false), new(Guid.NewGuid(), "Inspection", false)],
            ArrivalSubmissions = [new(Guid.NewGuid(), staff, ata, Guid.NewGuid(), "A320", "HZ-100", null, staff, null, true, ata)]
        };
        var zone = StationTimeZone.FromId(details.StationTimeZoneId);
        await using var dialog = new PortalFlightWorkDialog();
        const BindingFlags flags = BindingFlags.Instance | BindingFlags.NonPublic;
        var type = typeof(PortalFlightWorkDialog);
        type.GetField("flight", flags)!.SetValue(dialog, details);
        type.GetField("zone", flags)!.SetValue(dialog, zone);
        type.GetMethod("SetArrival", flags)!.Invoke(dialog, [details.ArrivalSubmissions.Single()]);
        type.GetField("departureTime", flags)!.SetValue(dialog, new PortalOperationTime(zone) { Local = zone.ToLocalDateTime(atd) });
        var services = (List<PortalWorkDraft>)type.GetField("services", flags)!.GetValue(dialog)!;
        services.Add(PortalWorkDraft.FromPlan(details.PlannedServices[0], staff.StaffMemberId, null, zone, actualArrival: null));

        var request = (PortalWorkBatchRequest)type.GetMethod("ReadNormalWork", flags)!.Invoke(dialog, null)!;

        var validation = (DialogValidation)type.GetField("validation", flags)!.GetValue(dialog)!;
        validation.Count.ShouldBe(0);
        request.Departure.ShouldNotBeNull().Atd.ShouldBe(atd);
        request.ServiceChanges.ShouldBeEmpty();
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

    [Fact]
    public async Task Flight_menu_lists_both_orders_directly_with_one_print_action_and_no_approval_on_conflict()
    {
        var now = DateTimeOffset.UtcNow;
        var details = Flight(false) with
        {
            Tools = [new(Guid.NewGuid(), Guid.NewGuid(), "Ladder", ResourceCalculationType.Quantity, 1, null, null, null)],
            CancellationSubmissions = [new(Guid.NewGuid(), null, now, null, false, now, null)],
            CanApprove = true
        };
        var row = new FlightListItem(details.Id, details.FlightNumber, null, details.CustomerName, details.StationIata,
            null, null, null, false, details.StationTimeZoneId, Status: "Conflict", HasOperationalRecords: true,
            HasCancellationSubmission: true, HasWorkOrderRecords: true);
        var admin = new AuthenticatedUser(Guid.NewGuid(), "admin@example.test", "Admin", Guid.NewGuid(), "Operations",
            UserTypes.SystemAdministrator, null, "Direct", false, false,
            [OperationsPermissions.FlightsView, OperationsPermissions.FlightsOperate, OperationsPermissions.FlightsApprove]);

        var html = await RenderAsync<PortalFlightOperationsMenu>(new FlightRuntime(details, admin), new()
        {
            [nameof(PortalFlightOperationsMenu.Flight)] = row,
            [nameof(PortalFlightOperationsMenu.ShowWorkActions)] = true,
            [nameof(PortalFlightOperationsMenu.WorkOrdersOnly)] = true
        });

        html.ShouldNotContain("<details");
        html.ShouldContain(UiStrings.Flights.DeleteWorkOrder);
        html.ShouldContain(UiStrings.Flights.DeleteCancellationOrder);
        html.AsSpan().Count(UiStrings.Flights.PrintWorkOrder.AsSpan()).ShouldBe(1);
        html.ShouldNotContain("Approve");
    }

    [Theory]
    [InlineData(UserTypes.SystemAdministrator, true, true)]
    [InlineData(UserTypes.SystemAdministrator, false, false)]
    [InlineData(UserTypes.StationStaff, true, false)]
    [InlineData(UserTypes.ViewerOnly, true, false)]
    [InlineData(UserTypes.CustomerContact, true, false)]
    public async Task Duplicate_review_loads_only_for_a_system_administrator_with_flight_view(
        string userType, bool view, bool allowed)
    {
        var permissions = new List<string>();
        if (view) permissions.Add(OperationsPermissions.FlightsView);
        if (userType == UserTypes.StationStaff) permissions.Add(OperationsPermissions.FlightsDelete);

        var details = Flight(false);
        var user = new AuthenticatedUser(Guid.NewGuid(), "user@example.test", "User", Guid.NewGuid(), "Operations",
            userType, userType == UserTypes.StationStaff ? details.CurrentStaffMemberId : null, "Direct", false, false, permissions);
        var runtime = new FlightRuntime(details, user);
        var html = await RenderAsync<DuplicateFlightsPage>(runtime, []);

        runtime.DuplicateStationsRequested.ShouldBe(allowed);
        (runtime.FirstDuplicateReviewPath is not null).ShouldBe(allowed);
        html.Contains(UiStrings.Flights.DuplicateReview).ShouldBe(allowed);
        html.Contains(UiStrings.Errors.Forbidden).ShouldBe(!allowed);
    }

    [Theory]
    [InlineData(true, false)]
    [InlineData(true, true)]
    [InlineData(false, false)]
    [InlineData(false, true)]
    public async Task Duplicate_review_applies_only_the_current_administrators_saved_filter_to_the_first_request(
        bool sameAccount, bool nearby)
    {
        var user = new AuthenticatedUser(Guid.NewGuid(), "admin@example.test", "Admin", Guid.NewGuid(), "Operations",
            UserTypes.SystemAdministrator, null, "Direct", false, false, [OperationsPermissions.FlightsView]);
        var runtime = new FlightRuntime(Flight(false), user);
        var filter = nearby ? DuplicateStaFilter.Nearby : DuplicateStaFilter.Exact;
        await new GridPreferences(runtime).SetDuplicateStaFilterAsync(sameAccount ? user.Id : Guid.NewGuid(), filter);

        var html = await RenderAsync<DuplicateFlightsPage>(runtime, []);

        var path = runtime.FirstDuplicateReviewPath.ShouldNotBeNull();
        path.Contains("exactSta=true").ShouldBe(sameAccount && !nearby);
        path.Contains("nearbySta=true").ShouldBe(sameAccount && nearby);
        html.ShouldContain(UiStrings.Flights.SearchFlights);
        html.ShouldContain(UiStrings.OperationsDashboard.AllStations);
        html.ShouldContain(UiStrings.Flights.Findings);
        html.ShouldContain(UiStrings.Flights.ExactSta);
        System.Net.WebUtility.HtmlDecode(html).ShouldContain(UiStrings.Flights.NearbySta);
    }

    [Fact]
    public async Task Duplicate_review_can_retry_a_failed_stream_and_load_a_large_saved_page()
    {
        var admin = new AuthenticatedUser(Guid.NewGuid(), "admin@example.test", "Admin", Guid.NewGuid(), "Operations",
            UserTypes.SystemAdministrator, null, "Direct", false, false, [OperationsPermissions.FlightsView]);
        var runtime = new FlightRuntime(Flight(false), admin) { DuplicateCount = 100, FailDuplicateStream = true };
        await new GridPreferences(runtime).SetPageSizeAsync("operations-duplicate-flights", 100);
        var probe = new GridProbe();
        await using var services = GridServices(runtime, probe);
        await services.GetRequiredService<AuthSession>().InitializeAsync();
        await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());
        await renderer.Dispatcher.InvokeAsync(async () =>
        {
            var page = await renderer.RenderComponentAsync<DuplicateFlightsPage>();
            var error = probe.Error.ShouldNotBeNull();
            error.Message.ShouldBe(UiStrings.Errors.LoadFailed);

            runtime.FailDuplicateStream = false;
            await error.OnRetry.InvokeAsync();

            runtime.Length.ShouldBeGreaterThan(256 * 1024);
            page.ToHtmlString().ShouldContain(UiStrings.Flights.FindingNumber(100));
        });
    }

    [Fact]
    public async Task Duplicate_review_refresh_keeps_the_current_page_or_moves_to_the_last_available_page()
    {
        var admin = new AuthenticatedUser(Guid.NewGuid(), "admin@example.test", "Admin", Guid.NewGuid(), "Operations",
            UserTypes.SystemAdministrator, null, "Direct", false, false, [OperationsPermissions.FlightsView]);
        var runtime = new FlightRuntime(Flight(false), admin) { DuplicateCount = 41 };
        var probe = new GridProbe();
        await using var services = GridServices(runtime, probe);
        await services.GetRequiredService<AuthSession>().InitializeAsync();
        await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());
        await renderer.Dispatcher.InvokeAsync(async () =>
        {
            var page = await renderer.RenderComponentAsync<DuplicateFlightsPage>();
            var refresh = probe.Buttons.Single(button => button.Text == UiStrings.Common.Refresh);
            await probe.Grid.ShouldNotBeNull().GoToPage(3);
            page.ToHtmlString().ShouldContain(UiStrings.Flights.PageOf(4, 5));

            runtime.DuplicateCount = 31;
            await refresh.Click.InvokeAsync(new MouseEventArgs());
            var retained = page.ToHtmlString();
            retained.ShouldContain(UiStrings.Flights.PageOf(4, 4));
            retained.ShouldContain("SV4");

            runtime.DuplicateCount = 30;
            await refresh.Click.InvokeAsync(new MouseEventArgs());
            var fallback = page.ToHtmlString();
            fallback.ShouldContain(UiStrings.Flights.PageOf(3, 3));
            fallback.ShouldContain("SV3");
        });
    }

    [Theory]
    [InlineData(UserTypes.SystemAdministrator, true, false, false, true)]
    [InlineData(UserTypes.SystemAdministrator, true, true, true, false)]
    [InlineData(UserTypes.StationStaff, true, true, false, true)]
    [InlineData(UserTypes.StationStaff, true, true, true, false)]
    [InlineData(UserTypes.StationStaff, true, false, false, false)]
    [InlineData(UserTypes.StationStaff, false, true, false, false)]
    [InlineData(UserTypes.ViewerOnly, true, true, false, false)]
    public async Task Select_requires_bulk_delete_access_and_the_flights_grid(
        string userType, bool view, bool delete, bool workOrders, bool expected)
    {
        var permissions = new List<string>();
        if (view) permissions.Add(OperationsPermissions.FlightsView);
        if (delete) permissions.Add(OperationsPermissions.FlightsDelete);

        var actions = await FlightActionsAsync(userType, permissions, workOrders);

        actions.Contains(UiStrings.Flights.Select).ShouldBe(expected);
        if (userType == UserTypes.StationStaff && view && !delete)
            actions.ShouldContain(UiStrings.Flights.DeleteFlight);
    }

    [Theory]
    [InlineData(false, false, "version")]
    [InlineData(true, true, "version")]
    [InlineData(true, false, null)]
    [InlineData(true, false, " ")]
    public async Task Select_is_unavailable_for_ineligible_or_unversioned_rows(bool canDelete, bool discoveryOnly, string? version)
    {
        var actions = await FlightActionsAsync(UserTypes.StationStaff,
            [OperationsPermissions.FlightsView, OperationsPermissions.FlightsDelete], false, canDelete, discoveryOnly, version);

        actions.ShouldNotContain(UiStrings.Flights.Select);
    }

    private static async Task<string?[]> FlightActionsAsync(string userType, IReadOnlyList<string> permissions,
        bool workOrders, bool canDelete = true, bool discoveryOnly = false, string? version = "version")
    {
        var details = Flight(discoveryOnly);
        var row = new FlightListItem(details.Id, details.FlightNumber, null, details.CustomerName, details.StationIata,
            null, null, null, false, details.StationTimeZoneId, CanDelete: canDelete, IsDiscoveryOnly: discoveryOnly, RowVersion: version);
        var user = new AuthenticatedUser(Guid.NewGuid(), "user@example.test", "User", Guid.NewGuid(), "Operations",
            userType, userType == UserTypes.StationStaff ? details.CurrentStaffMemberId : null, "Direct", false, false, permissions);
        var probe = new GridProbe();
        await using var services = GridServices(new FlightRuntime(details, user), probe);
        var auth = services.GetRequiredService<AuthSession>();
        await auth.InitializeAsync();

        await using var page = new FlightsList();
        const BindingFlags flags = BindingFlags.Instance | BindingFlags.NonPublic;
        typeof(FlightsList).GetProperty("Auth", flags)!.SetValue(page, auth);
        typeof(FlightsList).GetProperty(nameof(FlightsList.WorkOrdersOnly))!.SetValue(page, workOrders);
        var actions = (RenderFragment)typeof(FlightsList).GetMethod("FlightActions", flags)!
            .Invoke(page, [row, false])!;
        await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());
        var parameters = ParameterView.FromDictionary(new Dictionary<string, object?> { [nameof(RowActionPanel.ChildContent)] = actions });
        await renderer.Dispatcher.InvokeAsync(() => renderer.RenderComponentAsync<RowActionPanel>(parameters));
        return probe.Actions.Where(action => action.IsVisible(auth)).Select(action => action.Text).ToArray();
    }

    private static ServiceProvider GridServices(FlightRuntime runtime, GridProbe probe) =>
        new ServiceCollection().AddLogging()
            .AddSingleton<IJSRuntime>(runtime)
            .AddSingleton<NavigationManager>(new TestNavigationManager())
            .AddPortalClientServices().AddSingleton<IComponentActivator>(probe).BuildServiceProvider();

    private sealed class GridProbe : IComponentActivator
    {
        public RadzenDataGrid<FlightListItem>? Grid { get; private set; }
        public PortalFlightWorkDialog? WorkDialog { get; private set; }
        public PortalWorkDialogLayout? WorkLayout { get; private set; }
        public PortalWorkRecordsEditor? WorkEditor { get; private set; }
        public ErrorState? Error { get; private set; }
        public List<RadzenButton> Buttons { get; } = [];
        public List<RadzenTextBox> TextBoxes { get; } = [];
        public List<RadzenDropDown<Guid?>> SingleSelects { get; } = [];
        public List<RadzenDropDown<IEnumerable<Guid>>> MultiSelects { get; } = [];
        public RadzenSelectBar<PortalCancellationType>? CancellationType { get; private set; }
        public List<PortalOperationDateField> DateFields { get; } = [];
        public List<PortalDateTimeInput> DateInputs { get; } = [];
        public List<DismissibleDialogMessage> Messages { get; } = [];
        // RowAction registers with its menu and renders no markup until the popup opens.
        public List<RowAction> Actions { get; } = [];

        public IComponent CreateInstance(Type componentType)
        {
            var component = (IComponent)Activator.CreateInstance(componentType)!;
            if (component is RowAction action)
                Actions.Add(action);
            if (component is RadzenDataGrid<FlightListItem> grid)
                Grid = grid;
            if (component is PortalFlightWorkDialog dialog)
                WorkDialog = dialog;
            if (component is PortalWorkDialogLayout layout)
                WorkLayout = layout;
            if (component is PortalWorkRecordsEditor editor)
                WorkEditor = editor;
            if (component is ErrorState error)
                Error = error;
            if (component is RadzenButton button)
                Buttons.Add(button);
            if (component is RadzenTextBox textBox)
                TextBoxes.Add(textBox);
            if (component is RadzenDropDown<Guid?> singleSelect)
                SingleSelects.Add(singleSelect);
            if (component is RadzenDropDown<IEnumerable<Guid>> select)
                MultiSelects.Add(select);
            if (component is RadzenSelectBar<PortalCancellationType> cancellationType)
                CancellationType = cancellationType;
            if (component is PortalDateTimeInput input)
                DateInputs.Add(input);
            if (component is PortalOperationDateField field)
                DateFields.Add(field);
            if (component is DismissibleDialogMessage message)
                Messages.Add(message);
            return component;
        }
    }

    private static PortalFlightOperations Flight(bool unassigned) =>
        new(Guid.NewGuid(), "SV100", Guid.NewGuid(), null, "Customer", Guid.NewGuid(), "JED", null, null, null,
            null, null, "version", "UTC", Guid.NewGuid(), IsAdHocFlight: false, IsUnassignedSearchFlight: unassigned,
            PlannedServices: [], ArrivalSubmissions: [], CanSaveArrival: true, DepartureSubmissions: [], CanSaveDeparture: true,
            CancellationSubmissions: [], CanSaveCancellation: false, Services: [], CanSaveServices: false, AllowedServiceIds: [],
            Tasks: [], CanSaveTasks: false, CanAddServices: false, CanAddTasks: false,
            ReturnToRamps: [], CanSaveReturnsToRamp: false, LastReturnToRampSequence: 0);

    private static Task<string> RenderAsync<T>(PortalFlightOperations details, Dictionary<string, object?> parameters)
        where T : IComponent => RenderAsync<T>(new FlightRuntime(details), parameters);

    private static async Task<string> RenderAsync<T>(FlightRuntime runtime, Dictionary<string, object?> parameters)
        where T : IComponent
    {
        await using var services = new ServiceCollection().AddLogging()
            .AddSingleton<IJSRuntime>(runtime)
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
        protected override void NavigateToCore(string uri, NavigationOptions options) => Uri = ToAbsoluteUri(uri).ToString();
    }

    private sealed class FlightRuntime(PortalFlightOperations details, AuthenticatedUser? user = null) : IJSRuntime, IJSStreamReference
    {
        public List<(string Path, JsonElement Request)> AdHocRequests { get; } = [];
        public PortalWorkBatchRequest? WorkRequest { get; private set; }
        public JsonElement WorkPayload { get; private set; }
        public IReadOnlyList<AircraftTypeOption> AircraftTypes { get; init; } = [];
        public IReadOnlyList<StaffMemberOption> Staff { get; init; } = [];
        private readonly Dictionary<string, string> storage = [];
        public bool DuplicateStationsRequested { get; private set; }
        public string? FirstDuplicateReviewPath { get; private set; }
        public int DuplicateCount { get; set; }
        public bool FailDuplicateStream { get; set; }
        private byte[] duplicateResponse = [];
        public long Length => duplicateResponse.Length;

        public ValueTask<Stream> OpenReadStreamAsync(long maxAllowedSize, CancellationToken cancellationToken)
        {
            if (FailDuplicateStream)
                throw new IOException("Interrupted duplicate review response.");

            Length.ShouldBeLessThanOrEqualTo(maxAllowedSize);
            return ValueTask.FromResult<Stream>(new MemoryStream(duplicateResponse));
        }

        public ValueTask DisposeAsync() => ValueTask.CompletedTask;

        public ValueTask<TValue> InvokeAsync<TValue>(string identifier, object?[]? args) =>
            InvokeAsync<TValue>(identifier, CancellationToken.None, args);

        public ValueTask<TValue> InvokeAsync<TValue>(string identifier, CancellationToken cancellationToken, object?[]? args)
        {
            if (identifier == "operationsSystem.storage.get" && args is [string key])
                return ValueTask.FromResult((TValue)(object)storage.GetValueOrDefault(key)!);
            if (identifier == "operationsSystem.storage.set" && args is [string savedKey, string value])
            {
                storage[savedKey] = value;
                return ValueTask.FromResult(default(TValue)!);
            }

            identifier.ShouldBe("operationsSystem.api.request");
            if (args is ["PUT", string batch, JsonElement payload, ..] && batch == $"/operations/flights/{details.Id}/operations/batch")
            {
                WorkPayload = payload;
                WorkRequest = payload.Deserialize<PortalWorkBatchRequest>(JsonSerializerOptions.Web);
                return ValueTask.FromResult((TValue)(object)JsonSerializer.Serialize(details));
            }
            if (args is ["GET", "/operations/flights/duplicates/stations", ..])
            {
                DuplicateStationsRequested = true;
                return ValueTask.FromResult((TValue)(object)"[]");
            }

            if (args is ["GET", string url, null, _, _, null, true] && url.StartsWith("/operations/flights/duplicates?", StringComparison.Ordinal))
            {
                FirstDuplicateReviewPath ??= url;
                var query = QueryHelpers.ParseQuery(new Uri("http://localhost" + url).Query);
                var page = int.Parse(query["page"].ToString());
                var size = int.Parse(query["pageSize"].ToString());
                FlightListItem Row(int group) => new(Guid.NewGuid(), $"SV{page}", null, details.CustomerName,
                    details.StationIata, null, DateTimeOffset.UnixEpoch.AddDays(group), null, false, details.StationTimeZoneId);
                var groups = Enumerable.Range(0, DuplicateCount).Skip((page - 1) * size).Take(size)
                    .Select(i => new DuplicateFlightGroup([Row(i), Row(i), Row(i)])).ToArray();
                var result = new PagedResult<DuplicateFlightGroup>(groups, page, size, DuplicateCount);
                duplicateResponse = JsonSerializer.SerializeToUtf8Bytes(result, JsonSerializerOptions.Web);
                return ValueTask.FromResult((TValue)(object)this);
            }

            if (args is ["PUT", string route, var body, ..] && route.Contains("/adhoc/", StringComparison.Ordinal))
            {
                AdHocRequests.Add((route, JsonSerializer.SerializeToElement(body, JsonSerializerOptions.Web)));
                throw new ApiException(409, """{"code":"Operations.Flight.NearbyArrival","arrivalWarningConfirmation":"nearby","detail":"Check the arrival."}""");
            }

            var response = (string)args![1]! switch
            {
                "/identity/auth/refresh" => JsonSerializer.Serialize(new AccessTokenResponse("test", DateTimeOffset.UtcNow.AddMinutes(5))),
                "/identity/me" => JsonSerializer.Serialize(user ?? new AuthenticatedUser(Guid.NewGuid(), "staff@example.test", "Operator",
                    Guid.NewGuid(), "Operations", UserTypes.StationStaff, details.CurrentStaffMemberId, "Direct", false, false,
                    [OperationsPermissions.FlightsView, OperationsPermissions.FlightsOperate])),
                "/masterdata/customers/options" => JsonSerializer.Serialize(new[]
                {
                    new CustomerOption(details.CustomerId, details.CustomerIataCode, details.CustomerName)
                }),
                "/masterdata/aircraft-types/options" => JsonSerializer.Serialize(AircraftTypes),
                "/masterdata/tools/options" or
                "/masterdata/materials/options" or "/masterdata/general-supports/options" or "/masterdata/ata-chapters/options" => "[]",
                "/masterdata/services/performed-options" => JsonSerializer.Serialize(details.PlannedServices
                    .Select(item => new ServiceOption(item.ServiceId, item.Name, item.IsAircraftPerLanding))),
                var path when path == $"/masterdata/staff-members/options?stationId={details.StationId}" => JsonSerializer.Serialize(Staff),
                var path when path == $"/operations/flights/{details.Id}/operations" => JsonSerializer.Serialize(details),
                _ => throw new InvalidOperationException("Unexpected API request.")
            };
            return ValueTask.FromResult((TValue)(object)response);
        }
    }
}
