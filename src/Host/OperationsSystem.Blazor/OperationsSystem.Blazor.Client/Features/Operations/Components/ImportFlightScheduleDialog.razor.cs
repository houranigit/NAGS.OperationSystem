using System.Text.Json;
using Microsoft.AspNetCore.Components;
using Microsoft.AspNetCore.Components.Forms;
using Microsoft.AspNetCore.Components.Web;
using Microsoft.JSInterop;
using OperationsSystem.Blazor.Client.Api;
using Radzen;
using ImportText = OperationsSystem.Blazor.Client.Localization.UiStrings.FlightScheduleImport;

namespace OperationsSystem.Blazor.Client.Features.Operations.Components;

public sealed partial class ImportFlightScheduleDialog : IAsyncDisposable
{
    private const int MaximumWorkbookBytes = 5 * 1024 * 1024;
    private const int IssuesPerPage = 10;

    [Inject] private OperationsApiClient Operations { get; set; } = default!;
    [Inject] private DialogService DialogService { get; set; } = default!;
    [Inject] private IJSRuntime JS { get; set; } = default!;

    private readonly CancellationTokenSource dialogLifetime = new();
    private ElementReference workbookDropZone;
    private WorkbookDropInterop? dropInterop;
    private IBrowserFile? workbook;
    private IReadOnlyList<FlightScheduleImportIssue> issues = [];
    private int firstIssueIndex;
    private int filePickerRevision;
    private string? fileError;
    private string? requestError;
    private bool isDownloading;
    private bool isImporting;
    private bool canDropWorkbook;

    private bool IsBusy => isDownloading || isImporting;
    private string FileDescriptionIds => fileError is null ? "schedule-import-file-hint" : "schedule-import-file-hint schedule-import-file-error";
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

        issues = [];
        firstIssueIndex = 0;
        fileError = null;
        requestError = null;
        workbook = null;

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

    private async Task ImportAsync()
    {
        if (workbook is not { } selectedWorkbook || IsBusy || issues.Count > 0)
            return;

        isImporting = true;
        requestError = null;
        var cancellationToken = dialogLifetime.Token;
        try
        {
            await using var stream = selectedWorkbook.OpenReadStream(MaximumWorkbookBytes, cancellationToken);
            using var content = new MemoryStream((int)selectedWorkbook.Size);
            await stream.CopyToAsync(content, cancellationToken);

            var result = await Operations.ImportFlightScheduleAsync(content.ToArray(), selectedWorkbook.Name, cancellationToken);
            if (result is { CreatedCount: > 0, Issues.Count: 0 })
            {
                DialogService.Close(result.CreatedCount);
                return;
            }

            issues = result.Issues ?? [];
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
        if (!isImporting)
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
