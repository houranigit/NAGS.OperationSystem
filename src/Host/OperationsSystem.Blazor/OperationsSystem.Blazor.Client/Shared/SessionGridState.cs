using Microsoft.AspNetCore.Components;
using Microsoft.JSInterop;
using OperationsSystem.Blazor.Client.Api;
using OperationsSystem.Blazor.Client.State;
using Radzen;
using Radzen.Blazor;

namespace OperationsSystem.Blazor.Client.Shared;

internal sealed class SessionGridState(
    NavigationManager navigation,
    GridPreferences preferences,
    string gridKey,
    Func<int, int, Task<PagedResult<UserSession>>> readPage)
{
    public const string PageKey = "sessionPage";
    public static readonly int[] PageSizes = [10, 25, 50, 100];

    private int page = GridPage.Read(navigation, PageKey);
    private bool sizeReady;
    private int loadRequest;

    public RadzenDataGrid<UserSession>? Grid { get; set; }
    public IReadOnlyList<UserSession> Rows { get; private set; } = [];
    public int TotalCount { get; private set; }
    public int PageSize { get; private set; } = GridPreferences.DefaultPageSize;
    public bool IsLoading { get; private set; } = true;
    public bool HasError { get; private set; }

    public Task LoadPageAsync(LoadDataArgs args)
    {
        var size = args.Top ?? PageSize;
        var nextPage = (args.Skip ?? 0) / Math.Max(size, 1) + 1;
        // Restoring the pager after a tab switch or retry reuses the rows already fetched.
        if (nextPage == page && size == PageSize)
            return Task.CompletedTask;

        page = nextPage;
        if (size == PageSize)
            return RefreshAsync();

        PageSize = size;
        return Task.WhenAll(RefreshAsync(), preferences.SetPageSizeAsync(gridKey, size));
    }

    public async Task RefreshAsync()
    {
        var request = ++loadRequest;
        IsLoading = true;
        HasError = false;
        try
        {
            if (!sizeReady)
            {
                PageSize = await preferences.GetPageSizeAsync(gridKey, PageSize, PageSizes);
                sizeReady = true;
            }

            while (true)
            {
                var result = await readPage(page, PageSize);
                if (request != loadRequest)
                    return;

                var last = GridPage.Last((int)result.TotalCount, PageSize);
                if (page > last)
                {
                    page = last;
                    if (result.TotalCount > 0)
                        continue;
                }

                Rows = result.Items;
                TotalCount = (int)result.TotalCount;
                break;
            }
        }
        catch (Exception ex) when (ex is ApiException or JSException)
        {
            if (request == loadRequest)
            {
                HasError = true;
                Rows = [];
                TotalCount = 0;
            }
        }
        finally
        {
            if (request == loadRequest)
                IsLoading = false;
        }
    }

    public Task RestorePagerAsync(bool keepFirstPage = false)
    {
        if (IsLoading || HasError)
            return Task.CompletedTask;

        // The user details screen uses an explicit first page to reopen the Sessions tab on reload.
        if (keepFirstPage && page == 1)
        {
            var url = navigation.GetUriWithQueryParameter(PageKey, page);
            if (url != navigation.Uri)
                navigation.NavigateTo(url, replace: true);
        }
        else
            GridPage.Write(navigation, page, PageKey);

        return Rows.Count > 0 && Grid is { } grid && grid.CurrentPage != page - 1
            ? grid.GoToPage(page - 1, forceReload: true)
            : Task.CompletedTask;
    }
}
