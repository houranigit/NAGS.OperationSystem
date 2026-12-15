using System.Web;
using Microsoft.AspNetCore.Components;

namespace OperationsSystem.Blazor.Client.Shared;

internal static class GridPage
{
    public static int Last(int count, int pageSize) =>
        Math.Max(0, count - 1) / Math.Max(1, pageSize) + 1;

    public static int Read(NavigationManager navigation, string key = "page")
    {
        var query = HttpUtility.ParseQueryString(navigation.ToAbsoluteUri(navigation.Uri).Query);
        return int.TryParse(query[key], out var page) && page > 1 ? page : 1;
    }

    public static void Write(NavigationManager navigation, int page, string key = "page")
    {
        var url = navigation.GetUriWithQueryParameter(key, page > 1 ? page : (int?)null);
        if (url != navigation.Uri)
            navigation.NavigateTo(url, replace: true);
    }

    public static string DetailUrl(string path, int page) =>
        page > 1 ? $"{path}?returnPage={page}" : path;

    public static string ListUrl(NavigationManager navigation, string path)
    {
        var page = Read(navigation, "returnPage");
        return page > 1 ? $"{path}?page={page}" : path;
    }
}
