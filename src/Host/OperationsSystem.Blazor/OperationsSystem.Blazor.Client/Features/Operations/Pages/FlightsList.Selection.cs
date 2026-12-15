using Microsoft.JSInterop;
using OperationsSystem.Blazor.Client.Api;
using OperationsSystem.Blazor.Client.Features.Operations.Components;
using OperationsSystem.Blazor.Client.Localization;
using Radzen;

namespace OperationsSystem.Blazor.Client.Features.Operations.Pages;

public partial class FlightsList
{
    // Keep the version the user selected even when paging back loads a newer copy.
    private readonly Dictionary<Guid, FlightListItem> selectedFlights = [];
    private bool selectionActive;
    private bool deletingSelection;
    private bool IsSelecting => selectionActive && CanSelectFlights;

    private static bool IsSelectable(FlightListItem flight) =>
        CanDeleteFlight(flight) && !string.IsNullOrWhiteSpace(flight.RowVersion);

    private bool? PageSelection
    {
        get
        {
            var eligible = items.Count(IsSelectable);
            var selected = items.Count(flight => IsSelectable(flight) && selectedFlights.ContainsKey(flight.Id));
            return selected == 0 ? false : selected == eligible ? true : null;
        }
    }

    private void StartSelection()
    {
        ContextMenu.Close();
        if (CanSelectFlights && deletingFlightId is null && !deletingSelection)
            selectionActive = true;
    }

    private void CancelSelection()
    {
        selectionActive = false;
        selectedFlights.Clear();
    }

    private void SetSelected(FlightListItem flight, bool value)
    {
        if (!IsSelecting || deletingSelection || !IsSelectable(flight))
            return;

        if (value)
            selectedFlights.TryAdd(flight.Id, flight);
        else
            selectedFlights.Remove(flight.Id);
    }

    private void TogglePage()
    {
        var select = PageSelection != true;
        foreach (var flight in items)
            SetSelected(flight, select);
    }

    private async Task DeleteSelectionAsync()
    {
        if (!IsSelecting || selectedFlights.Count == 0 || deletingSelection || isLoading || loadError)
            return;

        deletingSelection = true;
        try
        {
            var flights = selectedFlights.Values.ToArray();
            var confirmed = await DialogService.OpenAsync<DeleteSelectedFlightsDialog>(UiStrings.Flights.DeleteSelection,
                new Dictionary<string, object?> { [nameof(DeleteSelectedFlightsDialog.Flights)] = flights },
                new DialogOptions { Width = "min(32rem, 94vw)" });
            if (confirmed is not true || !IsSelecting)
                return;

            await Operations.DeleteFlightsAsync(flights);
            Notifications.Notify(NotificationSeverity.Success, UiStrings.Flights.SelectionDeleted);
        }
        catch (ApiException ex)
        {
            Notifications.Notify(NotificationSeverity.Error, ex.ToDisplayMessage(UiStrings.Flights.DeleteFlightFailed));
        }
        catch (JSException)
        {
            Notifications.Notify(NotificationSeverity.Error, UiStrings.Flights.DeleteFlightFailed);
        }
        finally
        {
            deletingSelection = false;
        }

        await ReloadAsync();
    }
}
