using Microsoft.AspNetCore.Components;
using Microsoft.JSInterop;
using OperationsSystem.Blazor.Client.Api;
using OperationsSystem.Blazor.Client.Localization;
using OperationsSystem.Blazor.Client.State;
using Radzen;

namespace OperationsSystem.Blazor.Client.Features.Operations.Components;

public partial class AdHocFlightDetailsDialog
{
    [Parameter] public bool AdministratorEntry { get; set; }
    [Parameter] public PortalFlightOperations? EditingFlight { get; set; }

    private const string StationField = "ad-hoc-station";
    private const string CustomerField = "ad-hoc-customer";
    private const string ArrivalField = "ad-hoc-scheduled-arrival";
    private const string DepartureField = "ad-hoc-scheduled-departure";
    private const string LoadFailed = "Could not load the flight details form. Try again.";
    private const string CreationUnconfirmed = "Could not confirm that the flight was created. Retry to check the same flight.";
    private const string UpdateUnconfirmed = "Could not confirm the changes were saved. Retry to check the same update.";

    private readonly CancellationTokenSource lifetime = new();
    private readonly Guid creationId = Guid.NewGuid();
    private string? stationDisplay;
    private IReadOnlyList<StationOption> stations = [];
    private IReadOnlyList<CustomerOption> customers = [];
    private PortalOperationTime? arrivalTime;
    private PortalOperationTime? departureTime;
    private PortalFlightValidation validation = new();
    private AdHocFlightDetails? pendingRequest;
    private Guid? stationId;
    private Guid? customerId;
    private FlightNumberInput numbers = new();
    private string? error;
    private DuplicateFlight? existingFlight;
    private string? arrivalWarningConfirmation;
    private bool loading;
    private bool canRetryLoad;
    private bool saving;
    private bool isFlight = true;

    private bool IsEditing => EditingFlight is not null;
    private bool CanChooseStation => !IsEditing && AdministratorEntry;
    private bool HasForm => customers.Count > 0;
    private bool FieldsDisabled => saving || pendingRequest is not null;
    private string SubmitLabel => (IsEditing, pendingRequest is not null) switch
    {
        (true, true) => "Retry save",
        (true, false) => "Save changes",
        (false, true) => "Retry creation",
        _ => isFlight ? "Create flight" : "Create non-flight"
    };

    internal static DialogOptions CreateOptions() => new()
    {
        Width = "min(760px, calc(100vw - 2rem))",
        CloseDialogOnOverlayClick = false,
        CloseDialogOnEsc = false,
        ShowClose = false
    };

    protected override Task OnInitializedAsync() => LoadAsync();

    private async Task LoadAsync()
    {
        loading = true;
        canRetryLoad = false;
        error = null;
        var loadingLookups = CanChooseStation;

        try
        {
            var token = lifetime.Token;
            if (EditingFlight is { } flight)
            {
                if (!flight.CanEditFlightDetails)
                {
                    error = "This flight's details are no longer editable.";
                    return;
                }

                var zone = StationTimeZone.FromId(flight.StationTimeZoneId);
                arrivalTime = new PortalOperationTime(zone, flight.ScheduledArrivalUtc);
                departureTime = new PortalOperationTime(zone, flight.ScheduledDepartureUtc);
                stationDisplay = string.IsNullOrWhiteSpace(flight.StationName)
                    ? flight.StationIata
                    : $"{flight.StationIata} · {flight.StationName}";
                customerId = flight.CustomerId;
                numbers = new(flight.CustomerCode, flight.ArrivalFlightNumber, flight.DepartureFlightNumber);
                isFlight = flight.IsFlight;
            }
            else if (CanChooseStation)
            {
                stations = await MasterData.GetStationOptionsAsync(token);
                if (stations.Count == 0)
                {
                    error = "No active stations are available.";
                    canRetryLoad = true;
                    return;
                }
            }
            else
            {
                var context = await Operations.GetAdHocFlightCreationContextAsync(token);
                if (!context.CanCreate)
                {
                    error = "Your account cannot create ad hoc flights.";
                    return;
                }

                stationDisplay = $"{context.StationIata} · {context.StationName}";
                SetScheduledTimeZone(context.StationTimeZoneId);
            }

            loadingLookups = true;
            customers = await MasterData.GetCustomerOptionsAsync(token);
            if (customers.Count == 0)
            {
                error = "No active customers are available.";
                canRetryLoad = true;
            }
            else if (IsEditing && !customers.Any(option => option.Id == customerId))
            {
                customerId = null;
            }
        }
        catch (ApiException ex)
        {
            error = ex.ToDisplayMessage(ex.IsForbidden && loadingLookups
                ? UiStrings.Errors.ReferenceLookupsForbidden
                : LoadFailed);
            canRetryLoad = ex.StatusCode >= 500;
        }
        catch (JSException)
        {
            error = LoadFailed;
            canRetryLoad = true;
        }
        finally
        {
            loading = false;
        }
    }

    private void ChangeStation()
    {
        if (stations.FirstOrDefault(station => station.Id == stationId) is { } selected)
        {
            SetScheduledTimeZone(selected.TimeZoneId);
            validation.ClearField(StationField);
            ClearScheduledTimeErrors();
        }
    }

    private void ChangeCustomer()
    {
        ClearMessage();
        numbers.CustomerCode = customers.FirstOrDefault(option => option.Id == customerId)?.IataCode?.Trim();
        validation.ClearField(CustomerField);
        validation.ClearField(nameof(numbers.CustomerCode));
    }

    private void ChangeFlightType()
    {
        validation.ClearField(nameof(numbers.ArrivalFlightNumber));
        ClearScheduledTimeErrors();
    }

    private void ClearScheduledTimeErrors()
    {
        ClearMessage();
        validation.ClearField(ArrivalField);
        validation.ClearField(DepartureField);
    }

    private void SetScheduledTimeZone(string timeZoneId)
    {
        var zone = StationTimeZone.FromId(timeZoneId);
        arrivalTime = new PortalOperationTime(zone) { Local = arrivalTime?.Local };
        departureTime = new PortalOperationTime(zone) { Local = departureTime?.Local };
    }

    private void ClearMessage()
    {
        error = null;
        existingFlight = null;
        arrivalWarningConfirmation = null;
    }

    private Task SaveAsync() => arrivalWarningConfirmation is null ? SubmitAsync(null) : Task.CompletedTask;

    private Task ProceedAsync() => arrivalWarningConfirmation is { } confirmation ? SubmitAsync(confirmation) : Task.CompletedTask;

    private async Task SubmitAsync(string? confirmation)
    {
        if (saving || !HasForm)
            return;

        ClearMessage();
        pendingRequest ??= ReadRequest();
        if (pendingRequest is null)
            return;
        if (confirmation is not null)
            pendingRequest = pendingRequest with { ArrivalWarningConfirmation = confirmation };

        saving = true;
        try
        {
            if (EditingFlight is { } flight)
            {
                await Operations.UpdateAdHocFlightDetailsAsync(flight.Id, pendingRequest, flight.RowVersion, lifetime.Token);
                DialogService.Close(true);
                return;
            }

            var created = CanChooseStation
                ? await Operations.CreateAdministratorAdHocFlightAsync(creationId, stationId!.Value, pendingRequest, lifetime.Token)
                : await Operations.CreateAdHocFlightAsync(creationId, pendingRequest, lifetime.Token);
            DialogService.Close(created with { IsFlight = pendingRequest.IsFlight });
        }
        catch (ApiException ex) when (ex.StatusCode < 500)
        {
            pendingRequest = null;
            error = ex.ToDisplayMessage(IsEditing ? "Could not save the flight details." : "Could not create the ad hoc flight.");
            existingFlight = DuplicateFlight.From(ex, out arrivalWarningConfirmation);
        }
        catch (ApiException)
        {
            error = IsEditing ? UpdateUnconfirmed : CreationUnconfirmed;
        }
        catch (JSException)
        {
            error = IsEditing ? UpdateUnconfirmed : CreationUnconfirmed;
        }
        finally
        {
            saving = false;
        }
    }

    private AdHocFlightDetails? ReadRequest()
    {
        validation = new PortalFlightValidation();
        if (CanChooseStation && stationId is null)
            validation.Add(StationField, "Select a station.");
        if (customerId is null)
            validation.Add(CustomerField, "Select a customer.");
        if (EditingFlight is not { } original || original.CustomerId != customerId ||
            !numbers.Matches(original.CustomerCode, original.ArrivalFlightNumber, original.DepartureFlightNumber))
        {
            foreach (var (field, message) in numbers.Errors(isFlight))
                validation.Add(field, message);
        }

        var arrival = arrivalTime?.Read("Scheduled arrival", validation, ArrivalField, required: isFlight);
        var departure = departureTime?.Read("Scheduled departure", validation, DepartureField, required: isFlight);
        if (departure < arrival)
            validation.Add(DepartureField, "Scheduled departure must be at or after scheduled arrival.");

        return validation.Count == 0
            ? new AdHocFlightDetails(customerId!.Value, numbers.CustomerCode, numbers.ArrivalFlightNumber, numbers.DepartureFlightNumber,
                arrival, departure, isFlight)
            : null;
    }

    public async ValueTask DisposeAsync()
    {
        await lifetime.CancelAsync();
        lifetime.Dispose();
    }
}
