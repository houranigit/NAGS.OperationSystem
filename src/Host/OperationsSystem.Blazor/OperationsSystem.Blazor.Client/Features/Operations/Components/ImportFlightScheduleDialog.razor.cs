using System.Text.Json;
using Microsoft.AspNetCore.Components;
using Microsoft.AspNetCore.Components.Forms;
using Microsoft.AspNetCore.Components.Web;
using Microsoft.JSInterop;
using OperationsSystem.Blazor.Client.Api;
using OperationsSystem.Blazor.Client.Shared;
using Radzen;
using ImportText = OperationsSystem.Blazor.Client.Localization.UiStrings.FlightScheduleImport;
using PreviewText = OperationsSystem.Blazor.Client.Localization.UiStrings.FlightSchedulePreview;

namespace OperationsSystem.Blazor.Client.Features.Operations.Components;

public sealed partial class ImportFlightScheduleDialog : IAsyncDisposable
{
    private const int MaximumWorkbookBytes = 5 * 1024 * 1024;
    private const int IssuesPerPage = 10;

    [Parameter] public EventCallback<int> FlightsImported { get; set; }

    [Inject] private OperationsApiClient Operations { get; set; } = default!;
    [Inject] private DialogService DialogService { get; set; } = default!;
    [Inject] private IJSRuntime JS { get; set; } = default!;

    private readonly CancellationTokenSource dialogLifetime = new();
    private ElementReference workbookDropZone;
    private WorkbookDropInterop? dropInterop;
    private IBrowserFile? workbook;
    private byte[]? workbookContent;
    private IReadOnlyList<FlightScheduleImportIssue> issues = [];
    private string? arrivalWarningConfirmation;
    private int firstIssueIndex;
    private int filePickerRevision;
    private string? fileError;
    private string? requestError;
    private bool isDownloading;
    private bool isImporting;
    private bool isOpeningPreview;
    private bool canDropWorkbook;

    private bool IsBusy => isDownloading || isImporting || isOpeningPreview;
    private string FileDescriptionIds => fileError is null
        ? "schedule-import-file-hint"
        : $"schedule-import-file-hint {DialogValidation.ErrorId("schedule-import-file")}";
    private IEnumerable<FlightScheduleImportIssue> VisibleIssues => issues.Skip(firstIssueIndex).Take(IssuesPerPage);

    internal static DialogOptions CreateOptions() => new()
    {
        Width = "min(42rem, calc(100vw - 2rem))",
        CloseDialogOnOverlayClick = false,
        CloseDialogOnEsc = false,
        ShowClose = false
    };

    protected override async Task OnAfterRenderAsync(bool firstRender)
    {
        if (!firstRender)
            return;

        var binding = new WorkbookDropInterop(JS, workbookDropZone);
        dropInterop = binding;
        if (await binding.ConnectAsync() && dropInterop == binding)
        {
            canDropWorkbook = true;
            StateHasChanged();
        }
    }

    private void SelectWorkbook(InputFileChangeEventArgs args)
    {
        if (IsBusy)
            return;

        ResetWorkbookSelection();

        if (args.FileCount != 1 || args.File.Size is <= 0 or > MaximumWorkbookBytes ||
            !string.Equals(Path.GetExtension(args.File.Name), ".xlsx", StringComparison.OrdinalIgnoreCase))
        {
            fileError = ImportText.InvalidWorkbook;
            filePickerRevision++;
            return;
        }

        workbook = args.File;
    }

    private async Task DownloadAsync()
    {
        if (IsBusy)
            return;

        isDownloading = true;
        requestError = null;
        var cancellationToken = dialogLifetime.Token;
        try
        {
            await Operations.DownloadFlightScheduleTemplateAsync(cancellationToken);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested) { }
        catch (ApiException ex)
        {
            requestError = ex.ToDisplayMessage(ImportText.DownloadFailed);
        }
        catch (JSException)
        {
            requestError = ImportText.DownloadFailed;
        }
        finally
        {
            isDownloading = false;
        }
    }

    private async Task OpenPreviewAsync()
    {
        if (workbook is not { } selectedWorkbook || IsBusy)
            return;

        isOpeningPreview = true;
        requestError = null;
        var cancellationToken = dialogLifetime.Token;
        var completed = false;
        try
        {
            var content = await ReadWorkbookAsync(selectedWorkbook, cancellationToken);
            var result = await DialogService.OpenAsync<FlightSchedulePreviewDialog>(
                PreviewText.Title, new()
                {
                    [nameof(FlightSchedulePreviewDialog.WorkbookContent)] = content,
                    [nameof(FlightSchedulePreviewDialog.FileName)] = selectedWorkbook.Name,
                    [nameof(FlightSchedulePreviewDialog.FlightsImported)] = EventCallback.Factory.Create<int>(this, OnPreviewImportedAsync)
                }, FlightSchedulePreviewDialog.CreateOptions());
            completed = result is true;
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested) { }
        catch (Exception ex) when (ex is IOException or JSException or ArgumentOutOfRangeException)
        {
            requestError = PreviewText.LoadFailed;
        }
        finally
        {
            isOpeningPreview = false;
        }

        if (completed && !cancellationToken.IsCancellationRequested)
            DialogService.Close();
    }

    private Task OnPreviewImportedAsync(int count)
    {
        ResetWorkbookSelection();
        filePickerRevision++;
        return FlightsImported.InvokeAsync(count);
    }

    private void ResetWorkbookSelection()
    {
        issues = [];
        arrivalWarningConfirmation = null;
        firstIssueIndex = 0;
        fileError = null;
        requestError = null;
        workbook = null;
        workbookContent = null;
    }

    private async Task ImportAsync()
    {
        if (workbook is not { } selectedWorkbook || IsBusy || issues.Count > 0 && arrivalWarningConfirmation is null)
            return;

        isImporting = true;
        requestError = null;
        var cancellationToken = dialogLifetime.Token;
        try
        {
            var content = await ReadWorkbookAsync(selectedWorkbook, cancellationToken);
            var result = await Operations.ImportFlightScheduleAsync(content, selectedWorkbook.Name, arrivalWarningConfirmation, cancellationToken);
            if (result is { CreatedCount: > 0, Issues.Count: 0 })
            {
                DialogService.Close(result.CreatedCount);
                return;
            }

            issues = result.Issues ?? [];
            firstIssueIndex = 0;
            arrivalWarningConfirmation = issues.Count > 0 && issues.All(issue => issue.IsArrivalWarning) &&
                !string.IsNullOrWhiteSpace(result.ArrivalWarningConfirmation) ? result.ArrivalWarningConfirmation : null;
            if (issues.Count == 0)
                requestError = ImportText.ImportFailed;
            else
                filePickerRevision++;
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested) { }
        catch (ApiException ex)
        {
            requestError = ex.ToDisplayMessage(ImportText.ImportFailed);
        }
        catch (Exception ex) when (ex is IOException or JSException or JsonException or ArgumentOutOfRangeException)
        {
            requestError = ImportText.ImportFailed;
        }
        finally
        {
            isImporting = false;
        }
    }

    private async Task<byte[]> ReadWorkbookAsync(IBrowserFile selectedWorkbook, CancellationToken cancellationToken)
    {
        if (workbookContent is not null)
            return workbookContent;

        var content = new byte[checked((int)selectedWorkbook.Size)];
        await using var stream = selectedWorkbook.OpenReadStream(MaximumWorkbookBytes, cancellationToken);
        await stream.ReadExactlyAsync(content, cancellationToken);
        return workbookContent = content;
    }

    private static string GetIssueLocation(FlightScheduleImportIssue issue) => issue.Row is > 0 and { } row
        ? string.IsNullOrWhiteSpace(issue.Column) ? ImportText.Row(row) : ImportText.RowColumn(row, issue.Column)
        : string.IsNullOrWhiteSpace(issue.Column) ? ImportText.Workbook : issue.Column;

    private void PreviousIssues() => firstIssueIndex -= IssuesPerPage;
    private void NextIssues() => firstIssueIndex += IssuesPerPage;

    private void OnKeyDown(KeyboardEventArgs args)
    {
        if (args.Key == "Escape")
            Cancel();
    }

    private void Cancel()
    {
        if (!isImporting && !isOpeningPreview)
            DialogService.Close();
    }

    public async ValueTask DisposeAsync()
    {
        var binding = dropInterop;
        dropInterop = null;
        await dialogLifetime.CancelAsync();
        dialogLifetime.Dispose();
        if (binding is not null)
            await binding.DisposeAsync();
    }

    private sealed class WorkbookDropInterop(IJSRuntime runtime, ElementReference zone) : IAsyncDisposable
    {
        private const string ModulePath = "./Features/Operations/Components/ImportFlightScheduleDialog.razor.js";
        private Task<IJSObjectReference>? module;
        private Task? connect;

        public async Task<bool> ConnectAsync()
        {
            try
            {
                module = runtime.InvokeAsync<IJSObjectReference>("import", ModulePath).AsTask();
                connect = AttachAsync(module);
                await connect;
                return true;
            }
            catch (JSDisconnectedException) { return false; }
            catch (JSException) { return false; }
        }

        private async Task AttachAsync(Task<IJSObjectReference> moduleTask) =>
            await (await moduleTask).InvokeVoidAsync("attach", zone);

        public async ValueTask DisposeAsync()
        {
            if (module is not { } moduleTask)
                return;

            try
            {
                await using var reference = await moduleTask;
                if (connect is not null)
                    await connect;
                await reference.InvokeVoidAsync("detach", zone);
            }
            catch (JSDisconnectedException) { }
            catch (JSException) { }
        }
    }
}
