using System.Text.Json;
using Microsoft.AspNetCore.Components;
using Microsoft.AspNetCore.Components.Web;
using Microsoft.JSInterop;
using OperationsSystem.Blazor.Client.Api;
using Radzen;
using ImportText = OperationsSystem.Blazor.Client.Localization.UiStrings.FlightScheduleImport;
using PreviewText = OperationsSystem.Blazor.Client.Localization.UiStrings.FlightSchedulePreview;

namespace OperationsSystem.Blazor.Client.Features.Operations.Components;

public sealed partial class FlightSchedulePreviewDialog : IAsyncDisposable
{
    [Parameter, EditorRequired] public byte[] WorkbookContent { get; set; } = [];
    [Parameter, EditorRequired] public string FileName { get; set; } = string.Empty;
    [Parameter] public EventCallback<int> FlightsImported { get; set; }

    [Inject] private DialogService DialogService { get; set; } = default!;
    [Inject] private OperationsApiClient Operations { get; set; } = default!;

    private readonly CancellationTokenSource dialogLifetime = new();
    private IReadOnlyList<FlightSchedulePreviewRow> rows = [];
    private HashSet<int> importedRows = [];
    private string? readyToken;
    private string? failedToken;
    private string? arrivalWarningConfirmation;
    private string? loadError;
    private string? downloadError;
    private string? importError;
    private int failedRows;
    private int warningRows;
    private bool isLoading = true;
    private bool isDownloading;
    private bool isImporting;
    private bool hasImportResult;

    private int ReadyRows => rows.Count - failedRows - warningRows - importedRows.Count;
    private bool CanImport => readyToken is not null && !isLoading && !isImporting && !isDownloading &&
        (warningRows == 0 || arrivalWarningConfirmation is not null);
    private string ImportLabel => arrivalWarningConfirmation is not null
        ? Localization.UiStrings.Flights.ProceedAnyway
        : failedRows > 0 ? PreviewText.ImportReadyFlights : ImportText.ImportFlights;
    private bool CanDownloadFailedRows => failedRows > 0 && (!hasImportResult || failedToken is not null) && !isDownloading && !isImporting;

    internal static DialogOptions CreateOptions() => new()
    {
        Width = "min(90rem, calc(100vw - 2rem))",
        CloseDialogOnOverlayClick = false,
        CloseDialogOnEsc = false,
        ShowClose = false
    };

    protected override async Task OnAfterRenderAsync(bool firstRender)
    {
        if (!firstRender)
            return;

        var cancellationToken = dialogLifetime.Token;
        try
        {
            var result = await Operations.PreviewFlightScheduleAsync(WorkbookContent, FileName, cancellationToken);
            rows = result.Rows ?? [];
            ReviewRows(result.ArrivalWarningConfirmation);
            readyToken = result.ReadyToken;
            if (rows.Count == 0)
                loadError = PreviewText.NoRows;
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested) { }
        catch (ApiException ex)
        {
            loadError = ex.ToDisplayMessage(PreviewText.LoadFailed);
        }
        catch (Exception ex) when (ex is IOException or JSException or JsonException or ArgumentOutOfRangeException)
        {
            loadError = PreviewText.LoadFailed;
        }
        finally
        {
            isLoading = false;
            if (!cancellationToken.IsCancellationRequested)
                StateHasChanged();
        }
    }

    private void ReviewRows(string? confirmation)
    {
        failedRows = rows.Count(row => row.NeedsCorrection);
        warningRows = rows.Count(row => row.Issues.Count > 0) - failedRows;
        arrivalWarningConfirmation = warningRows > 0 && !string.IsNullOrWhiteSpace(confirmation) ? confirmation : null;
    }

    private async Task DownloadFailedRowsAsync()
    {
        if (!CanDownloadFailedRows)
            return;

        isDownloading = true;
        downloadError = null;
        var cancellationToken = dialogLifetime.Token;
        try
        {
            await Operations.DownloadFailedFlightScheduleRowsAsync(WorkbookContent, FileName, failedToken, cancellationToken);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested) { }
        catch (ApiException ex)
        {
            downloadError = ex.ToDisplayMessage(PreviewText.DownloadFailed);
        }
        catch (JSException)
        {
            downloadError = PreviewText.DownloadFailed;
        }
        finally
        {
            isDownloading = false;
        }
    }

    private async Task ImportReadyAsync()
    {
        if (!CanImport || readyToken is not { } token)
            return;

        isImporting = true;
        importError = null;
        var cancellationToken = dialogLifetime.Token;
        try
        {
            var result = await Operations.ImportReadyFlightScheduleRowsAsync(WorkbookContent, FileName, token,
                arrivalWarningConfirmation, cancellationToken);
            if (result.ImportedRows is null || result.Issues is null)
                throw new JsonException("The import response did not include its row results.");

            importedRows = result.ImportedRows.ToHashSet();
            var issuesByRow = result.Issues.ToLookup(issue => issue.Row);
            rows = rows.Select(row => row with { Issues = issuesByRow[row.Row].ToArray() }).ToArray();
            failedToken = result.FailedToken;
            ReviewRows(result.ArrivalWarningConfirmation);
            // A new match pauses the same import attempt until the updated warning is reviewed.
            if (arrivalWarningConfirmation is not null)
                return;

            readyToken = null;
            hasImportResult = true;

            if (importedRows.Count > 0)
            {
                await FlightsImported.InvokeAsync(importedRows.Count);
                if (failedRows == 0)
                    DialogService.Close(true);
            }
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested) { }
        catch (ApiException ex)
        {
            importError = ex.ToDisplayMessage(ImportText.ImportFailed);
        }
        catch (Exception ex) when (ex is IOException or JSException or JsonException or ArgumentOutOfRangeException or OperationCanceledException)
        {
            importError = ImportText.ImportFailed;
        }
        finally
        {
            isImporting = false;
        }
    }

    private void OnKeyDown(KeyboardEventArgs args)
    {
        if (args.Key == "Escape")
            Back();
    }

    private void Back()
    {
        if (!isImporting)
            DialogService.Close();
    }

    public async ValueTask DisposeAsync()
    {
        await dialogLifetime.CancelAsync();
        dialogLifetime.Dispose();
    }
}
