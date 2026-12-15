using Microsoft.AspNetCore.Components;
using Microsoft.JSInterop;
using OperationsSystem.Blazor.Client.Api;
using OperationsSystem.Blazor.Client.Shared;
using OperationsSystem.Blazor.Client.State;
using Shouldly;

namespace OperationsSystem.Blazor.UnitTests.Shared;

public sealed class GridPageTests
{
    [Fact]
    public void Resetting_one_tab_does_not_discard_the_other_tabs_page()
    {
        var nav = new GridNavigation("/master-data/ata-chapters?page=2&tab=categories");
        GridPage.Write(nav, 3, "categoryPage");

        var restored = new GridNavigation(nav.Uri);
        GridPage.Read(restored).ShouldBe(2);
        GridPage.Read(restored, "categoryPage").ShouldBe(3);
        GridPage.Write(restored, 1, "categoryPage");
        restored.Uri.ShouldBe("http://localhost/master-data/ata-chapters?page=2&tab=categories");
    }

    [Fact]
    public async Task Removing_the_last_session_on_a_page_restores_the_previous_rows_and_keeps_the_parent_page()
    {
        var user = Guid.NewGuid();
        var nav = new GridNavigation(GridPage.DetailUrl($"/users/{user}", 7));
        GridPage.Write(nav, 3, SessionGridState.PageKey);
        var records = Enumerable.Range(1, 21).Select(i => new UserSession(
            Guid.NewGuid(), user, DateTimeOffset.UnixEpoch.AddDays(i), DateTimeOffset.UnixEpoch.AddDays(i + 1),
            null, true, false, null, null)).ToList();
        var sessions = new SessionGridState(nav, new GridPreferences(new SavedSize()), "user-sessions",
            (page, size) => Task.FromResult(new PagedResult<UserSession>(
                records.Skip((page - 1) * size).Take(size).ToArray(), page, size, records.Count)));

        await sessions.RefreshAsync();
        sessions.Rows.Single().ShouldBe(records[20]);

        records.RemoveAt(20);
        await sessions.RefreshAsync();
        await sessions.RestorePagerAsync(keepFirstPage: true);

        sessions.Rows.ShouldBe(records.Skip(10));
        GridPage.Read(nav, SessionGridState.PageKey).ShouldBe(2);
        GridPage.ListUrl(nav, "/users").ShouldBe("/users?page=7");
    }

    private sealed class GridNavigation : NavigationManager
    {
        public GridNavigation(string path) =>
            Initialize("http://localhost/", new Uri(new Uri("http://localhost/"), path).AbsoluteUri);

        protected override void NavigateToCore(string uri, NavigationOptions options) => Uri = ToAbsoluteUri(uri).AbsoluteUri;
    }

    private sealed class SavedSize : IJSRuntime
    {
        public ValueTask<T> InvokeAsync<T>(string identifier, object?[]? args) =>
            ValueTask.FromResult((T)(object)"10");

        public ValueTask<T> InvokeAsync<T>(string identifier, CancellationToken cancellationToken, object?[]? args) =>
            InvokeAsync<T>(identifier, args);
    }
}
