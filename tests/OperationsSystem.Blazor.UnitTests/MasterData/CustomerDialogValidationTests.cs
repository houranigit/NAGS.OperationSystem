using System.Text.Json;
using Microsoft.AspNetCore.Components;
using Microsoft.AspNetCore.Components.Web;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.JSInterop;
using OperationsSystem.Blazor.Client;
using OperationsSystem.Blazor.Client.Api;
using OperationsSystem.Blazor.Client.Auth;
using OperationsSystem.Blazor.Client.Features.Customers.Components;
using OperationsSystem.Blazor.Client.Localization;
using Radzen.Blazor;
using Shouldly;

namespace OperationsSystem.Blazor.UnitTests.MasterData;

public sealed class CustomerDialogValidationTests
{
    [Fact]
    public async Task Wizard_shows_missing_fields_together_and_removes_both_duplicate_errors_when_a_contact_is_deleted()
    {
        var country = new CountryOption(Guid.NewGuid(), "Jordan", "JO");
        var controls = new DialogControls();
        await using var services = new ServiceCollection().AddLogging()
            .AddSingleton<IJSRuntime>(new CountryRuntime(country))
            .AddSingleton<NavigationManager>(new TestNavigationManager())
            .AddPortalClientServices().AddSingleton<IComponentActivator>(controls).BuildServiceProvider();
        typeof(AuthSession).GetProperty(nameof(AuthSession.User))!.SetValue(services.GetRequiredService<AuthSession>(),
            new AuthenticatedUser(Guid.NewGuid(), "user@example.org", "User", Guid.NewGuid(), "Admin",
                UserTypes.SystemAdministrator, null, "Portal", false, false,
                [MasterDataPermissions.CustomersCreate, MasterDataPermissions.CustomerContactsCreate]));
        await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());
        await renderer.Dispatcher.InvokeAsync(async () =>
        {
            var dialog = await renderer.RenderComponentAsync<CustomerFormDialog>();
            await controls.Click(UiStrings.Customers.Next);
            dialog.ToHtmlString().ShouldContain("aria-describedby=\"portal-field-error-Name\"");
            dialog.ToHtmlString().ShouldContain("aria-describedby=\"portal-field-error-CountryId\"");
            dialog.ToHtmlString().ShouldNotContain("Please fix the following errors");

            await controls.OfType<RadzenTextBox>().Single(box => box.Name == "Name")
                .ValueChanged.InvokeAsync("Test airline");
            dialog.ToHtmlString().ShouldNotContain("portal-field-error-Name");
            dialog.ToHtmlString().ShouldContain("portal-field-error-CountryId");
            await controls.OfType<RadzenDropDown<Guid>>().Single().ValueChanged.InvokeAsync(country.Id);
            await controls.Click(UiStrings.Customers.Next);
            await controls.Click(UiStrings.Customers.Next);
            foreach (var name in new[] { "First", "Second" })
            {
                await controls.Click(UiStrings.Customers.AddContact);
                var inputs = controls.OfType<RadzenTextBox>();
                await inputs.Last(box => box.Placeholder == UiStrings.Customers.ContactName).ValueChanged.InvokeAsync(name);
                await inputs.Last(box => box.Placeholder == UiStrings.Customers.ContactEmail)
                    .ValueChanged.InvokeAsync(name == "First" ? "Contact@example.org" : " contact@example.org ");
            }
            await controls.Click(UiStrings.Customers.Next);
            dialog.ToHtmlString().Split(UiStrings.Customers.ContactEmailDuplicate).Length.ShouldBe(3);
            await controls.OfType<RadzenButton>().First(button => button.Icon == "delete").Click.InvokeAsync(new());
            dialog.ToHtmlString().ShouldNotContain(UiStrings.Customers.ContactEmailDuplicate);
            dialog.ToHtmlString().ShouldNotContain("aria-invalid=\"true\"");
            dialog.ToHtmlString().ShouldContain("Second");
        });
    }

    private sealed class DialogControls : List<IComponent>, IComponentActivator
    {
        public IComponent CreateInstance(Type componentType)
        {
            var component = (IComponent)Activator.CreateInstance(componentType)!;
            Add(component);
            return component;
        }

        public Task Click(string text) => this.OfType<RadzenButton>().Last(button => button.Text == text).Click.InvokeAsync(new());
    }

    private sealed class CountryRuntime(CountryOption country) : IJSRuntime
    {
        public ValueTask<T> InvokeAsync<T>(string identifier, object?[]? args) =>
            InvokeAsync<T>(identifier, CancellationToken.None, args);

        public ValueTask<T> InvokeAsync<T>(string identifier, CancellationToken cancellationToken, object?[]? args)
        {
            identifier.ShouldBe("operationsSystem.api.request");
            args![1].ShouldBe("/masterdata/countries/options");
            return ValueTask.FromResult((T)(object)JsonSerializer.Serialize(new[] { country }, JsonSerializerOptions.Web));
        }
    }

    private sealed class TestNavigationManager : NavigationManager
    {
        public TestNavigationManager() => Initialize("http://localhost/", "http://localhost/");
    }
}
