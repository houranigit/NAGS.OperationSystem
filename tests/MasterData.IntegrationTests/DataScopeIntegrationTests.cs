using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using BuildingBlocks.Contracts.Authorization;
using Identity.Domain.Roles;
using Identity.Infrastructure.Persistence;
using MasterData.Domain.Authorization;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Shouldly;

namespace MasterData.IntegrationTests;

/// <summary>
/// Server-side data scope for provisioned portal accounts, including delegated cross-station
/// staff allocation and fail-closed access when a linked record or parent becomes inactive.
/// </summary>
public class DataScopeIntegrationTests(MasterDataApiFactory factory) : IClassFixture<MasterDataApiFactory>
{
    private const string Base = MasterDataApiFactory.Base;
    private const string IdentityBase = MasterDataApiFactory.IdentityBase;

    private sealed record TokenResponse(string AccessToken, DateTimeOffset ExpiresAtUtc);
    private sealed record PagedList<T>(List<T> Items, int Page, int PageSize, long TotalCount);
    private sealed record StaffItem(Guid Id, string FullName, Guid StationId);
    private sealed record StaffDetail(Guid Id, string RowVersion);
    private sealed record AllocationOverview(List<StationItem> Stations, List<AllocationStaffItem> StaffMembers);
    private sealed record AllocationStaffItem(Guid Id, Guid StationId, string RowVersion);
    private sealed record StationItem(Guid Id, string IataCode);
    private sealed record CustomerItem(Guid Id, string Name);
    private sealed record CustomerDetail(Guid Id, string RowVersion, List<ContactDetail> Contacts);
    private sealed record ContactDetail(Guid Id, string Name, string Email);
    private sealed record CountryOption(Guid Id, string Name, string IsoCode);

    [Fact]
    public async Task ViewerOnly_reads_stations_customers_staff_and_allocation_globally()
    {
        var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var stationA = await Helpers.CreateStationAsync(admin);
        var stationB = await Helpers.CreateStationAsync(admin);
        var customerA = await Helpers.CreateCustomerAsync(admin);
        var customerB = await Helpers.CreateCustomerAsync(admin);
        var manpower = await Helpers.CreateManpowerTypeAsync(admin);
        var staffA = await Helpers.CreateStaffAsync(admin, stationA, manpower);
        var staffB = await Helpers.CreateStaffAsync(admin, stationB, manpower);
        var viewer = await ProvisionViewerClientAsync(admin);

        var stations = await viewer.GetFromJsonAsync<PagedList<StationItem>>(
            $"{Base}/stations?pageSize=100");
        var customers = await viewer.GetFromJsonAsync<PagedList<CustomerItem>>(
            $"{Base}/customers?pageSize=100");
        var staff = await viewer.GetFromJsonAsync<PagedList<StaffItem>>(
            $"{Base}/staff-members?pageSize=100");
        var allocation = await viewer.GetAsync($"{Base}/staff-members/allocation");
        var performedServiceOptions = await viewer.GetAsync($"{Base}/services/performed-options");

        stations!.Items.ShouldContain(item => item.Id == stationA);
        stations.Items.ShouldContain(item => item.Id == stationB);
        customers!.Items.ShouldContain(item => item.Id == customerA);
        customers.Items.ShouldContain(item => item.Id == customerB);
        staff!.Items.ShouldContain(item => item.Id == staffA.Id);
        staff.Items.ShouldContain(item => item.Id == staffB.Id);
        allocation.StatusCode.ShouldBe(HttpStatusCode.OK, await allocation.Content.ReadAsStringAsync());
        var overview = await allocation.Content.ReadFromJsonAsync<AllocationOverview>();
        var member = overview!.StaffMembers.Single(item => item.Id == staffA.Id);
        using var move = ReassignmentRequest(member, stationB);
        (await viewer.SendAsync(move)).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        performedServiceOptions.StatusCode.ShouldBe(
            HttpStatusCode.OK,
            await performedServiceOptions.Content.ReadAsStringAsync());
    }

    [Fact]
    public async Task Station_staff_can_reassign_other_stations_staff_with_allocation_permissions()
    {
        var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var (stationA, manpower) = (await Helpers.CreateStationAsync(admin), await Helpers.CreateManpowerTypeAsync(admin));
        var stationB = await Helpers.CreateStationAsync(admin);
        var stationC = await Helpers.CreateStationAsync(admin);
        var staffInA = await Helpers.CreateStaffAsync(admin, stationA, manpower);
        var staffInB = await Helpers.CreateStaffAsync(admin, stationB, manpower);

        var roleId = await Helpers.CreateRoleAsync(admin, "StationStaff",
            MasterDataPermissions.Stations.View,
            MasterDataPermissions.StaffMembers.View,
            MasterDataPermissions.StaffMembers.Update,
            MasterDataPermissions.StaffAllocation.View,
            MasterDataPermissions.StaffAllocation.Reassign);
        var scoped = await ProvisionScopedStaffClientAsync(admin, staffInA.Id, staffInA.Email, roleId);

        // List endpoints are filtered to the linked station only.
        var stations = await scoped.GetFromJsonAsync<PagedList<StationItem>>($"{Base}/stations?pageSize=100");
        stations!.Items.Select(s => s.Id).ShouldBe([stationA]);

        var staff = await scoped.GetFromJsonAsync<PagedList<StaffItem>>($"{Base}/staff-members?pageSize=100");
        staff!.Items.Select(s => s.Id).ShouldContain(staffInA.Id);
        staff.Items.ShouldNotContain(s => s.Id == staffInB.Id);

        // Cross-scope reads are forbidden, not merely empty.
        (await scoped.GetAsync($"{Base}/stations/{stationB}")).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        (await scoped.GetAsync($"{Base}/staff-members/{staffInB.Id}")).StatusCode.ShouldBe(HttpStatusCode.Forbidden);

        var otherStaff = await admin.GetFromJsonAsync<StaffDetail>($"{Base}/staff-members/{staffInB.Id}");
        var crossScopeUpdate = new HttpRequestMessage(HttpMethod.Put, $"{Base}/staff-members/{staffInB.Id}")
        {
            Content = JsonContent.Create(new
            {
                fullName = "Cross Scope Staff",
                employeeId = $"EMP-{Guid.NewGuid():N}",
                email = $"cross-staff-{Guid.NewGuid():N}@example.com",
                stationId = stationB,
                manpowerTypeId = manpower,
                employmentContract = (object?)null,
                workingDays = (string[]?)null,
                licenses = Array.Empty<object>()
            })
        };
        crossScopeUpdate.Headers.TryAddWithoutValidation("If-Match", otherStaff!.RowVersion);
        (await scoped.SendAsync(crossScopeUpdate)).StatusCode.ShouldBe(HttpStatusCode.Forbidden);

        // In-scope reads succeed.
        (await scoped.GetAsync($"{Base}/stations/{stationA}")).StatusCode.ShouldBe(HttpStatusCode.OK);
        (await scoped.GetAsync($"{Base}/staff-members/{staffInA.Id}")).StatusCode.ShouldBe(HttpStatusCode.OK);

        var overview = await scoped.GetFromJsonAsync<AllocationOverview>($"{Base}/staff-members/allocation");
        overview!.Stations.ShouldContain(station => station.Id == stationB);
        overview.Stations.ShouldContain(station => station.Id == stationC);
        var member = overview.StaffMembers.Single(item => item.Id == staffInB.Id);
        member.StationId.ShouldBe(stationB);

        var linkedMember = overview.StaffMembers.Single(item => item.Id == staffInA.Id);
        using var selfMove = ReassignmentRequest(linkedMember, stationC);
        (await scoped.SendAsync(selfMove)).StatusCode.ShouldBe(HttpStatusCode.Forbidden);

        using var move = ReassignmentRequest(member, stationC);
        (await scoped.SendAsync(move)).StatusCode.ShouldBe(HttpStatusCode.NoContent);
        var moved = await admin.GetFromJsonAsync<StaffItem>($"{Base}/staff-members/{staffInB.Id}");
        moved!.StationId.ShouldBe(stationC);
    }

    [Fact]
    public async Task Station_staff_cannot_use_cross_station_allocation_even_with_staff_view_and_update_permissions()
    {
        var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var sourceStation = await Helpers.CreateStationAsync(admin);
        var targetStation = await Helpers.CreateStationAsync(admin);
        var manpower = await Helpers.CreateManpowerTypeAsync(admin);
        var staff = await Helpers.CreateStaffAsync(admin, sourceStation, manpower);
        var scoped = await ProvisionScopedStaffClientAsync(admin, staff.Id, staff.Email);

        (await scoped.GetAsync($"{Base}/staff-members/allocation"))
            .StatusCode.ShouldBe(HttpStatusCode.Forbidden);

        var ownStaff = await scoped.GetFromJsonAsync<StaffDetail>($"{Base}/staff-members/{staff.Id}");
        var move = new HttpRequestMessage(
            HttpMethod.Post,
            $"{Base}/staff-members/{staff.Id}/reassign-station")
        {
            Content = JsonContent.Create(new { stationId = targetStation })
        };
        move.Headers.TryAddWithoutValidation("If-Match", ownStaff!.RowVersion);

        (await scoped.SendAsync(move)).StatusCode.ShouldBe(HttpStatusCode.Forbidden);

        var unchanged = await admin.GetFromJsonAsync<StaffItem>($"{Base}/staff-members/{staff.Id}");
        unchanged!.StationId.ShouldBe(sourceStation);
    }

    [Fact]
    public async Task Access_fails_closed_when_the_parent_station_is_deactivated()
    {
        var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var (station, manpower) = (await Helpers.CreateStationAsync(admin), await Helpers.CreateManpowerTypeAsync(admin));
        var staff = await Helpers.CreateStaffAsync(admin, station, manpower);

        var scoped = await ProvisionScopedStaffClientAsync(admin, staff.Id, staff.Email);
        (await scoped.GetAsync($"{Base}/stations/{station}")).StatusCode.ShouldBe(HttpStatusCode.OK);

        // Admin deactivates the station; the scoped account can no longer resolve its data scope.
        var detail = await admin.GetFromJsonAsync<StationDetail>($"{Base}/stations/{station}");
        var deactivate = new HttpRequestMessage(HttpMethod.Post, $"{Base}/stations/{station}/deactivate");
        deactivate.Headers.TryAddWithoutValidation("If-Match", detail!.RowVersion);
        (await admin.SendAsync(deactivate)).StatusCode.ShouldBe(HttpStatusCode.NoContent);

        (await scoped.GetAsync($"{Base}/stations/{station}")).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        (await scoped.GetAsync($"{Base}/staff-members?pageSize=100")).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
    }

    [Fact]
    public async Task Station_staff_cannot_sign_in_with_incompatible_station_deactivate_permission()
    {
        var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var (stationA, manpower) = (await Helpers.CreateStationAsync(admin), await Helpers.CreateManpowerTypeAsync(admin));
        var staffInA = await Helpers.CreateStaffAsync(admin, stationA, manpower);

        var (_, login) = await ProvisionScopedStaffLoginWithSeededRoleAsync(
            admin,
            staffInA.Id,
            staffInA.Email,
            "masterdata.stations.deactivate");

        // Lifecycle permissions are Administrator-only. Even a directly seeded legacy role is
        // revalidated at sign-in and fails closed instead of issuing an impossible StationStaff token.
        login.StatusCode.ShouldBe(HttpStatusCode.Unauthorized);
    }

    [Fact]
    public async Task Station_staff_cannot_sign_in_with_incompatible_station_activate_permission()
    {
        var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var (stationA, manpower) = (await Helpers.CreateStationAsync(admin), await Helpers.CreateManpowerTypeAsync(admin));
        var staffInA = await Helpers.CreateStaffAsync(admin, stationA, manpower);

        var (_, login) = await ProvisionScopedStaffLoginWithSeededRoleAsync(
            admin,
            staffInA.Id,
            staffInA.Email,
            "masterdata.stations.activate");

        login.StatusCode.ShouldBe(HttpStatusCode.Unauthorized);
    }

    [Fact]
    public async Task Customer_contact_only_sees_and_touches_its_own_customer()
    {
        var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var customerA = await Helpers.CreateCustomerWithContactAsync(admin);
        var customerB = await Helpers.CreateCustomerWithContactAsync(admin);

        var scoped = await ProvisionScopedContactClientAsync(admin, customerA.CustomerId, customerA.ContactId, customerA.Email);

        var customers = await scoped.GetFromJsonAsync<PagedList<CustomerItem>>($"{Base}/customers?pageSize=100");
        customers!.Items.Select(c => c.Id).ShouldBe([customerA.CustomerId]);

        var customerOptions = await scoped.GetFromJsonAsync<List<CustomerItem>>($"{Base}/customers/options");
        customerOptions!.Select(c => c.Id).ShouldBe([customerA.CustomerId]);

        (await scoped.GetAsync($"{Base}/customers/{customerB.CustomerId}")).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        (await scoped.GetAsync($"{Base}/customers/{customerA.CustomerId}")).StatusCode.ShouldBe(HttpStatusCode.OK);

        var ownCustomer = await scoped.GetFromJsonAsync<CustomerDetail>($"{Base}/customers/{customerA.CustomerId}");
        var addOwnContact = new HttpRequestMessage(HttpMethod.Post, $"{Base}/customers/{customerA.CustomerId}/contacts")
        {
            Content = JsonContent.Create(new
            {
                name = "Scoped Contact",
                jobTitle = (string?)null,
                email = $"scoped-contact-{Guid.NewGuid():N}@example.com",
                phone = (string?)null,
                portalAccessRoleId = (Guid?)null
            })
        };
        addOwnContact.Headers.TryAddWithoutValidation("If-Match", ownCustomer!.RowVersion);
        (await scoped.SendAsync(addOwnContact)).StatusCode.ShouldBe(HttpStatusCode.Created);

        var otherCustomer = await admin.GetFromJsonAsync<CustomerDetail>($"{Base}/customers/{customerB.CustomerId}");
        var addCrossScopeContact = new HttpRequestMessage(HttpMethod.Post, $"{Base}/customers/{customerB.CustomerId}/contacts")
        {
            Content = JsonContent.Create(new
            {
                name = "Cross Scope Contact",
                jobTitle = (string?)null,
                email = $"cross-contact-{Guid.NewGuid():N}@example.com",
                phone = (string?)null,
                portalAccessRoleId = (Guid?)null
            })
        };
        addCrossScopeContact.Headers.TryAddWithoutValidation("If-Match", otherCustomer!.RowVersion);
        (await scoped.SendAsync(addCrossScopeContact)).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
    }

    [Fact]
    public async Task Access_fails_closed_when_the_parent_customer_is_deactivated()
    {
        var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var customer = await Helpers.CreateCustomerWithContactAsync(admin);

        var scoped = await ProvisionScopedContactClientAsync(admin, customer.CustomerId, customer.ContactId, customer.Email);
        (await scoped.GetAsync($"{Base}/customers/{customer.CustomerId}")).StatusCode.ShouldBe(HttpStatusCode.OK);

        var detail = await admin.GetFromJsonAsync<CustomerDetail>($"{Base}/customers/{customer.CustomerId}");
        var deactivate = new HttpRequestMessage(HttpMethod.Post, $"{Base}/customers/{customer.CustomerId}/deactivate");
        deactivate.Headers.TryAddWithoutValidation("If-Match", detail!.RowVersion);
        (await admin.SendAsync(deactivate)).StatusCode.ShouldBe(HttpStatusCode.NoContent);

        (await scoped.GetAsync($"{Base}/customers/{customer.CustomerId}")).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        (await scoped.GetAsync($"{Base}/customers?pageSize=100")).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
    }

    [Fact]
    public async Task Customer_contact_can_load_country_options_for_customer_edit_form()
    {
        var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var customer = await Helpers.CreateCustomerWithContactAsync(admin);
        var scoped = await ProvisionScopedContactClientAsync(admin, customer.CustomerId, customer.ContactId, customer.Email);

        var options = await scoped.GetFromJsonAsync<List<CountryOption>>($"{Base}/countries/options");

        options.ShouldNotBeNull();
        options!.ShouldNotBeEmpty();
    }

    [Fact]
    public async Task Station_staff_with_reference_permission_can_load_flight_form_options_without_customer_or_station_view()
    {
        var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var stationA = await Helpers.CreateStationAsync(admin);
        var stationB = await Helpers.CreateStationAsync(admin);
        var manpower = await Helpers.CreateManpowerTypeAsync(admin);
        var staff = await Helpers.CreateStaffAsync(admin, stationA, manpower);
        var customer = await Helpers.CreateCustomerAsync(admin);

        var scoped = await ProvisionScopedStaffClientWithSeededRoleAsync(
            admin,
            staff.Id,
            staff.Email,
            MasterDataPermissions.Reference.ViewOptions);

        var stationOptions = await scoped.GetFromJsonAsync<List<StationItem>>($"{Base}/stations/options");
        stationOptions!.Select(s => s.Id).ShouldBe([stationA]);
        stationOptions!.ShouldNotContain(s => s.Id == stationB);

        var customerOptions = await scoped.GetFromJsonAsync<List<CustomerItem>>($"{Base}/customers/options");
        customerOptions!.ShouldContain(c => c.Id == customer);

        (await scoped.GetAsync($"{Base}/customers?pageSize=100")).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        (await scoped.GetAsync($"{Base}/stations?pageSize=100")).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
    }

    [Fact]
    public async Task Station_staff_with_reference_permission_can_load_staff_options_scoped_to_their_station()
    {
        var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var (stationA, manpower) = (await Helpers.CreateStationAsync(admin), await Helpers.CreateManpowerTypeAsync(admin));
        var stationB = await Helpers.CreateStationAsync(admin);
        var staffInA = await Helpers.CreateStaffAsync(admin, stationA, manpower);
        var staffInB = await Helpers.CreateStaffAsync(admin, stationB, manpower);

        var scoped = await ProvisionScopedStaffClientWithSeededRoleAsync(
            admin,
            staffInA.Id,
            staffInA.Email,
            MasterDataPermissions.Reference.ViewOptions);

        // Options are available under the reference permission and scoped to the linked station.
        var options = await scoped.GetFromJsonAsync<List<StaffItem>>($"{Base}/staff-members/options");
        options.ShouldNotBeNull();
        options.Select(s => s.Id).ShouldContain(staffInA.Id);
        options.ShouldNotContain(s => s.Id == staffInB.Id);
        options.ShouldAllBe(s => s.StationId == stationA);

        // The stationId parameter cannot widen the scope to another station's staff.
        var crossScope = await scoped.GetFromJsonAsync<List<StaffItem>>($"{Base}/staff-members/options?stationId={stationB}");
        crossScope!.ShouldBeEmpty();

        // The full staff grid stays off limits without staff-members.view.
        (await scoped.GetAsync($"{Base}/staff-members?pageSize=100")).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
    }

    [Fact]
    public async Task Staff_options_expose_only_lightweight_picker_fields()
    {
        var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var (station, manpower) = (await Helpers.CreateStationAsync(admin), await Helpers.CreateManpowerTypeAsync(admin));
        await Helpers.CreateStaffAsync(admin, station, manpower);

        var response = await admin.GetAsync($"{Base}/staff-members/options?stationId={station}");
        response.StatusCode.ShouldBe(HttpStatusCode.OK);

        using var document = System.Text.Json.JsonDocument.Parse(await response.Content.ReadAsStringAsync());
        document.RootElement.GetArrayLength().ShouldBeGreaterThan(0);
        foreach (var option in document.RootElement.EnumerateArray())
        {
            var properties = option.EnumerateObject().Select(p => p.Name).ToList();
            properties.ShouldBe(
                ["id", "fullName", "employeeId", "stationId", "stationCode", "manpowerTypeName"],
                ignoreOrder: true);
        }
    }

    [Fact]
    public async Task Station_staff_with_reference_permission_can_load_country_options_without_country_view()
    {
        var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var (station, manpower) = (await Helpers.CreateStationAsync(admin), await Helpers.CreateManpowerTypeAsync(admin));
        var staff = await Helpers.CreateStaffAsync(admin, station, manpower);

        var scoped = await ProvisionScopedStaffClientWithSeededRoleAsync(
            admin,
            staff.Id,
            staff.Email,
            MasterDataPermissions.Reference.ViewOptions);

        var options = await scoped.GetFromJsonAsync<List<CountryOption>>($"{Base}/countries/options");
        options.ShouldNotBeNull();
        options!.ShouldNotBeEmpty();

        (await scoped.GetAsync($"{Base}/countries?pageSize=100")).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
    }

    [Fact]
    public async Task Catalog_view_permission_alone_grants_that_catalogs_options()
    {
        var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var (station, manpower) = (await Helpers.CreateStationAsync(admin), await Helpers.CreateManpowerTypeAsync(admin));
        var staff = await Helpers.CreateStaffAsync(admin, station, manpower);

        // Only the operation-types catalog view; no reference view-options.
        var scoped = await ProvisionScopedStaffClientWithSeededRoleAsync(
            admin,
            staff.Id,
            staff.Email,
            MasterDataPermissions.OperationTypes.View);

        (await scoped.GetAsync($"{Base}/operation-types/options")).StatusCode.ShouldBe(HttpStatusCode.OK);

        // Other catalogs' options stay forbidden without their view or the reference permission.
        (await scoped.GetAsync($"{Base}/services/options")).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
        (await scoped.GetAsync($"{Base}/staff-members/options")).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
    }

    [Fact]
    public async Task Customer_contact_cannot_release_portal_email_when_removing_contact()
    {
        var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var customer = await Helpers.CreateCustomerWithContactAsync(admin);
        var scoped = await ProvisionScopedContactClientAsync(admin, customer.CustomerId, customer.ContactId, customer.Email);

        var ownCustomer = await scoped.GetFromJsonAsync<CustomerDetail>($"{Base}/customers/{customer.CustomerId}");
        var remove = new HttpRequestMessage(
            HttpMethod.Post,
            $"{Base}/customers/{customer.CustomerId}/contacts/{customer.ContactId}/remove?releaseEmail=true");
        remove.Headers.TryAddWithoutValidation("If-Match", ownCustomer!.RowVersion);

        (await scoped.SendAsync(remove)).StatusCode.ShouldBe(HttpStatusCode.Forbidden);
    }

    private sealed record StationDetail(Guid Id, bool IsActive, string RowVersion);

    private static HttpRequestMessage ReassignmentRequest(AllocationStaffItem member, Guid stationId)
    {
        var request = new HttpRequestMessage(HttpMethod.Post, $"{Base}/staff-members/{member.Id}/reassign-station")
        {
            Content = JsonContent.Create(new { stationId })
        };
        request.Headers.TryAddWithoutValidation("If-Match", member.RowVersion);
        return request;
    }

    private async Task<HttpClient> ProvisionScopedStaffClientAsync(HttpClient admin, Guid staffId, string email)
    {
        var roleId = await Helpers.CreateRoleAsync(admin, "StationStaff",
            "masterdata.stations.view", "masterdata.stations.update",
            "masterdata.staff-members.view", "masterdata.staff-members.update");

        return await ProvisionScopedStaffClientAsync(admin, staffId, email, roleId);
    }

    private async Task<HttpClient> ProvisionViewerClientAsync(HttpClient admin)
    {
        var roleId = await Helpers.CreateRoleAsync(
            admin,
            "ViewerOnly",
            "masterdata.stations.view",
            "masterdata.customers.view",
            "masterdata.staff-members.view",
            "masterdata.staff-allocation.view",
            "masterdata.reference.view-options");
        var suffix = Guid.NewGuid().ToString("N");
        var email = $"viewer-scope-{suffix}@example.com";
        var invitation = await admin.PostAsJsonAsync(
            $"{IdentityBase}/users/invite",
            new
            {
                email,
                displayName = $"Viewer Scope {suffix[..8]}",
                roleId
            });
        invitation.StatusCode.ShouldBe(
            HttpStatusCode.Created,
            await invitation.Content.ReadAsStringAsync());

        var invitationToken = await factory.GetInvitationTokenAsync(email);
        invitationToken.ShouldNotBeNull();

        const string password = "Viewer#12345";
        var activation = await admin.PostAsJsonAsync(
            $"{IdentityBase}/auth/activate",
            new { email, invitationToken, newPassword = password });
        activation.StatusCode.ShouldBe(
            HttpStatusCode.NoContent,
            await activation.Content.ReadAsStringAsync());

        var client = factory.CreateClient();
        var login = await client.PostAsJsonAsync(
            $"{IdentityBase}/auth/login",
            new { email, password });
        login.StatusCode.ShouldBe(HttpStatusCode.OK);
        var token = await login.Content.ReadFromJsonAsync<TokenResponse>();
        token.ShouldNotBeNull();
        token!.AccessToken.ShouldNotBeNullOrWhiteSpace();
        client.DefaultRequestHeaders.Authorization =
            new AuthenticationHeaderValue("Bearer", token.AccessToken);
        return client;
    }

    private async Task<HttpClient> ProvisionScopedStaffClientWithSeededRoleAsync(HttpClient admin, Guid staffId, string email, params string[] permissions)
    {
        var (client, login) = await ProvisionScopedStaffLoginWithSeededRoleAsync(
            admin,
            staffId,
            email,
            permissions);
        login.StatusCode.ShouldBe(HttpStatusCode.OK);
        var token = await login.Content.ReadFromJsonAsync<TokenResponse>();
        client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", token!.AccessToken);
        return client;
    }

    private async Task<(HttpClient Client, HttpResponseMessage Login)> ProvisionScopedStaffLoginWithSeededRoleAsync(
        HttpClient admin,
        Guid staffId,
        string email,
        params string[] permissions)
    {
        var roleResult = Role.Create(
            $"Legacy Scoped Role {Guid.NewGuid():N}",
            description: null,
            permissions,
            UserType.StationStaff,
            DateTimeOffset.UtcNow);
        roleResult.IsSuccess.ShouldBeTrue();

        await using (var scope = factory.Services.CreateAsyncScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<IdentityDbContext>();
            db.Roles.Add(roleResult.Value);
            await db.SaveChangesAsync();
        }

        return await ProvisionScopedStaffLoginAsync(admin, staffId, email, roleResult.Value.Id);
    }

    private async Task<HttpClient> ProvisionScopedStaffClientAsync(HttpClient admin, Guid staffId, string email, Guid roleId)
    {
        var (client, login) = await ProvisionScopedStaffLoginAsync(admin, staffId, email, roleId);
        login.StatusCode.ShouldBe(HttpStatusCode.OK);
        var token = await login.Content.ReadFromJsonAsync<TokenResponse>();
        client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", token!.AccessToken);
        return client;
    }

    private async Task<(HttpClient Client, HttpResponseMessage Login)> ProvisionScopedStaffLoginAsync(
        HttpClient admin,
        Guid staffId,
        string email,
        Guid roleId)
    {
        var staff = await admin.GetFromJsonAsync<StaffDetail>($"{Base}/staff-members/{staffId}");
        var grant = new HttpRequestMessage(HttpMethod.Post, $"{Base}/staff-members/{staffId}/grant-access")
        {
            Content = JsonContent.Create(new { roleId })
        };
        grant.Headers.TryAddWithoutValidation("If-Match", staff!.RowVersion);
        (await admin.SendAsync(grant)).StatusCode.ShouldBe(HttpStatusCode.NoContent);
        await factory.DrainOutboxesAsync();

        var invitationToken = await factory.GetInvitationTokenAsync(email);
        invitationToken.ShouldNotBeNull();

        const string password = "Staff#12345";
        (await admin.PostAsJsonAsync($"{IdentityBase}/auth/activate",
            new { email, invitationToken, newPassword = password }))
            .StatusCode.ShouldBe(HttpStatusCode.NoContent);

        var client = factory.CreateClient();
        var login = await client.PostAsJsonAsync($"{IdentityBase}/auth/login", new { email, password });
        return (client, login);
    }

    private async Task<HttpClient> ProvisionScopedContactClientAsync(HttpClient admin, Guid customerId, Guid contactId, string email)
    {
        var roleId = await Helpers.CreateRoleAsync(admin, "CustomerContact",
            "masterdata.countries.view",
            "masterdata.customers.view", "masterdata.customers.update",
            "masterdata.customer-contacts.create",
            "masterdata.customer-contacts.update", "masterdata.customer-contacts.remove");

        var customer = await admin.GetFromJsonAsync<CustomerDetail>($"{Base}/customers/{customerId}");
        var grant = new HttpRequestMessage(HttpMethod.Post, $"{Base}/customers/{customerId}/contacts/{contactId}/grant-access")
        {
            Content = JsonContent.Create(new { roleId })
        };
        grant.Headers.TryAddWithoutValidation("If-Match", customer!.RowVersion);
        (await admin.SendAsync(grant)).StatusCode.ShouldBe(HttpStatusCode.NoContent);
        await factory.DrainOutboxesAsync();

        var invitationToken = await factory.GetInvitationTokenAsync(email);
        invitationToken.ShouldNotBeNull();

        const string password = "Contact#12345";
        (await admin.PostAsJsonAsync($"{IdentityBase}/auth/activate",
            new { email, invitationToken, newPassword = password }))
            .StatusCode.ShouldBe(HttpStatusCode.NoContent);

        var client = factory.CreateClient();
        var login = await client.PostAsJsonAsync($"{IdentityBase}/auth/login", new { email, password });
        login.StatusCode.ShouldBe(HttpStatusCode.OK);
        var token = await login.Content.ReadFromJsonAsync<TokenResponse>();
        client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", token!.AccessToken);
        return client;
    }

    private static class Helpers
    {
        public static async Task<Guid> CreateRoleAsync(HttpClient client, string compatibleUserType, params string[] permissions)
        {
            var create = await client.PostAsJsonAsync($"{IdentityBase}/roles", new
            {
                name = $"Role {Guid.NewGuid():N}",
                description = (string?)null,
                compatibleUserType,
                permissions
            });
            create.StatusCode.ShouldBe(HttpStatusCode.Created);
            return await create.Content.ReadFromJsonAsync<Guid>();
        }

        public static async Task<(Guid CustomerId, Guid ContactId, string Email)> CreateCustomerWithContactAsync(HttpClient client)
        {
            var email = $"contact-{Guid.NewGuid():N}@example.com";
            var customerId = await CreateCustomerAsync(client, email);
            var detail = await client.GetFromJsonAsync<CustomerDetail>($"{Base}/customers/{customerId}");
            var contactId = detail!.Contacts.Single(c => c.Email == email).Id;
            return (customerId, contactId, email);
        }

        public static async Task<Guid> CreateCustomerAsync(HttpClient client, string? contactEmail = null)
        {
            var countryId = await CreateCountryAsync(client);
            var create = await client.PostAsJsonAsync($"{Base}/customers", new
            {
                iataCode = (string?)null,
                icaoCode = (string?)null,
                name = $"Customer {Guid.NewGuid():N}",
                countryId,
                officialEmail = (string?)null,
                officialPhone = (string?)null,
                address = new
                {
                    line1 = "1 Airport Rd",
                    line2 = (string?)null,
                    city = "Amman",
                    region = (string?)null,
                    postalCode = (string?)null
                },
                contacts = contactEmail is null
                    ? Array.Empty<object>()
                    : new object[]
                    {
                        new
                        {
                            id = (Guid?)null,
                            name = "Scoped Contact",
                            jobTitle = (string?)null,
                            email = contactEmail,
                            phone = (string?)null,
                            portalAccessRoleId = (Guid?)null
                        }
                    }
            });
            create.StatusCode.ShouldBe(HttpStatusCode.Created);
            return await create.Content.ReadFromJsonAsync<Guid>();
        }

        public static async Task<(Guid Id, string Email)> CreateStaffAsync(HttpClient client, Guid stationId, Guid manpowerTypeId)
        {
            var email = $"staff-{Guid.NewGuid():N}@example.com";
            var create = await client.PostAsJsonAsync($"{Base}/staff-members", new
            {
                fullName = "Scoped Staff",
                employeeId = $"EMP-{Guid.NewGuid():N}",
                email,
                stationId,
                manpowerTypeId,
                employmentContract = (object?)null,
                workingDays = (string[]?)null,
                licenses = Array.Empty<object>()
            });
            create.StatusCode.ShouldBe(HttpStatusCode.Created);
            return (await create.Content.ReadFromJsonAsync<Guid>(), email);
        }

        public static async Task<Guid> CreateStationAsync(HttpClient client)
        {
            var countryId = await CreateCountryAsync(client);
            var iata = await UnusedTripletAsync(client);
            var create = await client.PostAsJsonAsync($"{Base}/stations",
                new { iataCode = iata, icaoCode = (string?)null, name = $"Station {iata}", city = "City", countryId, timeZoneId = "Asia/Riyadh" });
            create.StatusCode.ShouldBe(HttpStatusCode.Created);
            return await create.Content.ReadFromJsonAsync<Guid>();
        }

        public static async Task<Guid> CreateManpowerTypeAsync(HttpClient client)
        {
            var create = await client.PostAsJsonAsync($"{Base}/manpower-types",
                new { name = $"Manpower {Guid.NewGuid():N}", description = (string?)null });
            create.StatusCode.ShouldBe(HttpStatusCode.Created);
            return await create.Content.ReadFromJsonAsync<Guid>();
        }

        private static async Task<Guid> CreateCountryAsync(HttpClient client)
        {
            var code = await UnusedCountryCodeAsync(client);
            var create = await client.PostAsJsonAsync($"{Base}/countries", new { name = $"Country {code}", isoCode = code });
            create.StatusCode.ShouldBe(HttpStatusCode.Created);
            return await create.Content.ReadFromJsonAsync<Guid>();
        }

        private sealed record CodeItem(Guid Id, string IataCode);
        private sealed record CountryItem(Guid Id, string IsoCode);

        private static async Task<string> UnusedTripletAsync(HttpClient client)
        {
            var used = await CollectAsync<CodeItem>(client, $"{Base}/stations", c => c.IataCode);
            const string letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ";
            foreach (var a in letters)
                foreach (var b in letters)
                    foreach (var c in letters)
                    {
                        var code = $"{a}{b}{c}";
                        if (used.Add(code))
                            return code;
                    }
            throw new InvalidOperationException("No unused IATA code remains.");
        }

        private static async Task<string> UnusedCountryCodeAsync(HttpClient client)
        {
            var used = await CollectAsync<CountryItem>(client, $"{Base}/countries", c => c.IsoCode);
            const string letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ";
            foreach (var a in letters)
                foreach (var b in letters)
                {
                    var code = $"{a}{b}";
                    if (used.Add(code))
                        return code;
                }
            throw new InvalidOperationException("No unused ISO code remains.");
        }

        private static async Task<HashSet<string>> CollectAsync<T>(HttpClient client, string path, Func<T, string> selector)
        {
            var used = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            const int pageSize = 100;
            var page = 1;
            long total;
            do
            {
                var list = await client.GetFromJsonAsync<PagedList<T>>($"{path}?page={page}&pageSize={pageSize}");
                foreach (var item in list!.Items)
                    used.Add(selector(item));
                total = list.TotalCount;
                page++;
            }
            while ((page - 1) * pageSize < total);
            return used;
        }
    }
}
