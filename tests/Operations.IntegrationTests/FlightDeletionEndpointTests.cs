using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Contracts.Auditing;
using MasterData.Contracts.Seeding;
using Microsoft.AspNetCore.TestHost;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Diagnostics;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Microsoft.Extensions.Logging.Abstractions;
using Operations.Application.Contracts;
using Operations.Domain.Flights;
using Operations.Domain.ValueObjects;
using Operations.Infrastructure.BackgroundJobs;
using Operations.Infrastructure.Persistence;
using Shouldly;

namespace Operations.IntegrationTests;

public sealed partial class FlightVisibilityScopeTests
{
    private static readonly string[] FlightCreatorPermissions =
    [
        "operations.flights.view",
        "operations.flights.operate",
        "operations.flights.view-station",
        "operations.flights.schedule",
        "operations.flights.update",
        "operations.flights.assign"
    ];

    [Fact]
    public async Task Flight_bulk_deletion_requires_view_and_delete_even_when_the_creator_can_delete_each_flight()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var creatorLogin = await CreateStaffLoginAsync(admin, refs, FlightCreatorPermissions);
        var delegatedLogin = await CreateStaffLoginAsync(admin, refs, ["operations.flights.view", "operations.flights.delete"]);
        var deleteOnlyLogin = await CreateStaffLoginAsync(admin, refs, ["operations.flights.delete"]);
        using var creator = creatorLogin.Client;
        using var delegated = delegatedLogin.Client;
        using var deleteOnly = deleteOnlyLogin.Client;
        using var anonymous = factory.CreateClient();

        var assigned = new[] { delegatedLogin.StaffId, deleteOnlyLogin.StaffId };
        var first = await ScheduleFlightAsync(creator, refs.StationId, refs, "8960", assigned);
        var second = await ScheduleFlightAsync(creator, refs.StationId, refs, "8961", assigned, arrivalHours: 3);
        var retained = await ScheduleFlightAsync(creator, refs.StationId, refs, "8962", assigned, arrivalHours: 4);
        (await FlightDeletionItemAsync(creator, refs, first)).CanDelete.ShouldBeTrue();
        (await FlightDeletionItemAsync(creator, refs, second)).CanDelete.ShouldBeTrue();

        var grid = (await delegated.GetFromJsonAsync<PagedList<FlightListItemDto>>(
            $"{Base}/flights?stationId={refs.StationId}"))!;
        var selection = grid.Items.Where(row => row.Id == first || row.Id == second).ToArray();
        selection.Length.ShouldBe(2);
        foreach (var row in selection)
            row.RowVersion.ShouldBe((await FlightDeletionDetailAsync(delegated, row.Id)).RowVersion);

        await AssertBulkFlightDeleteStatusAsync(anonymous, HttpStatusCode.Unauthorized, selection);
        await AssertBulkFlightDeleteStatusAsync(creator, HttpStatusCode.Forbidden, selection);
        await AssertBulkFlightDeleteStatusAsync(deleteOnly, HttpStatusCode.Forbidden, selection);
        await AssertBulkFlightDeleteStatusAsync(delegated, HttpStatusCode.NoContent, selection);

        var remaining = (await admin.GetFromJsonAsync<PagedList<FlightListItemDto>>(
            $"{Base}/flights?stationId={refs.StationId}"))!;
        remaining.Items.ShouldHaveSingleItem().Id.ShouldBe(retained);
    }

    [Fact]
    public async Task Flight_bulk_deletion_rejects_invalid_and_out_of_scope_rows_without_partial_deletion()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var login = await CreateStaffLoginAsync(admin, refs, ["operations.flights.view", "operations.flights.delete"]);
        using var delegated = login.Client;
        var id = await ScheduleFlightAsync(admin, refs.StationId, refs, "8963", [login.StaffId]);
        var discovery = await ScheduleFlightAsync(admin, refs.StationId, refs, "8964", arrivalHours: 3);
        var other = refs with { StationId = await CreateStationAsync(admin, refs.CountryId) };
        var hidden = await ScheduleFlightAsync(admin, other.StationId, other, "8965");
        var selected = await FlightDeletionItemAsync(delegated, refs, id);
        (await FlightDeletionItemAsync(delegated, refs, discovery)).IsDiscoveryOnly.ShouldBeTrue();

        await AssertBulkFlightDeleteStatusAsync(delegated, HttpStatusCode.BadRequest);
        await AssertBulkFlightDeleteStatusAsync(delegated, HttpStatusCode.BadRequest, selected, selected);
        foreach (var version in new string?[] { null, "bad-rowversion", "AQ==" })
            await AssertBulkFlightDeleteStatusAsync(delegated, HttpStatusCode.BadRequest, selected with { RowVersion = version });

        await AssertBulkFlightDeleteStatusAsync(delegated, HttpStatusCode.NotFound, selected,
            await FlightDeletionItemAsync(admin, refs, discovery));
        await AssertBulkFlightDeleteStatusAsync(delegated, HttpStatusCode.NotFound, selected,
            await FlightDeletionItemAsync(admin, other, hidden));
        (await FlightDeletionDetailAsync(admin, id)).RowVersion.ShouldBe(selected.RowVersion);
    }

    [Fact]
    public async Task Flight_bulk_deletion_preserves_all_rows_on_concurrent_edit_and_allows_admin_after_refresh()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        using var reviewer = await CreatePortalAccountAsync(admin, "SystemAdministrator", ["operations.flights.view"]);
        var refs = await SetupMasterDataAsync(admin);
        var firstId = await ScheduleFlightAsync(admin, refs.StationId, refs, "8966");
        var secondId = await ScheduleFlightAsync(admin, refs.StationId, refs, "8967", arrivalHours: 3);
        var first = await FlightDeletionItemAsync(reviewer, refs, firstId);
        var second = await FlightDeletionItemAsync(reviewer, refs, secondId);
        var before = await FlightDeletionDetailAsync(admin, secondId);

        var barrier = new FlightDeletionSaveBarrier(secondId);
        using var deleteHost = factory.WithWebHostBuilder(builder => builder.ConfigureTestServices(services =>
            services.AddDbContext<OperationsDbContext>(options => options.AddInterceptors(barrier))));
        using var deleteClient = deleteHost.CreateClient();
        deleteClient.DefaultRequestHeaders.Authorization = reviewer.DefaultRequestHeaders.Authorization;
        var deleting = AssertBulkFlightDeleteStatusAsync(deleteClient, HttpStatusCode.Conflict, first, second);
        try
        {
            await barrier.DeleteReady.WaitAsync(TimeSpan.FromSeconds(30));
            await WriteFlightPlanningForDeletionAsync(admin, before, HttpMethod.Post, "change-number",
                new { arrivalFlightNumber = "8968" });
        }
        finally
        {
            barrier.Release();
            await deleting;
        }

        (await FlightDeletionDetailAsync(admin, firstId)).RowVersion.ShouldBe(first.RowVersion);
        var refreshed = await FlightDeletionItemAsync(reviewer, refs, secondId);
        refreshed.FlightNumber.ShouldBe("8968");
        refreshed.RowVersion.ShouldNotBe(second.RowVersion);
        await AssertBulkFlightDeleteStatusAsync(reviewer, HttpStatusCode.Conflict, first, second);
        await AssertBulkFlightDeleteStatusAsync(reviewer, HttpStatusCode.NoContent, first, refreshed);
        foreach (var id in new[] { firstId, secondId })
        {
            using var missing = await admin.GetAsync($"{Base}/flights/{id}");
            missing.StatusCode.ShouldBe(HttpStatusCode.NotFound);
        }
    }

    [Fact]
    public async Task Flight_deletion_allows_creator_after_own_edits_and_colleague_no_op_with_current_version()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var creatorLogin = await CreateStaffLoginAsync(admin, refs, FlightCreatorPermissions);
        var colleagueLogin = await CreateStaffLoginAsync(admin, refs,
            [.. DispatcherPermissions, "operations.flights.update", "operations.flights.assign"]);
        using var creator = creatorLogin.Client;
        using var colleague = colleagueLogin.Client;
        using var anonymous = factory.CreateClient();

        var id = await ScheduleFlightAsync(creator, refs.StationId, refs, "8940");
        var initial = await FlightDeletionDetailAsync(creator, id);
        (await FlightDeletionItemAsync(creator, refs, id)).CanDelete.ShouldBeTrue();
        (await FlightDeletionItemAsync(colleague, refs, id)).CanDelete.ShouldBeFalse();
        await AssertFlightDeleteStatusAsync(anonymous, id, initial.RowVersion, HttpStatusCode.Unauthorized);
        await AssertFlightDeleteStatusAsync(colleague, id, initial.RowVersion, HttpStatusCode.Forbidden);
        await AssertFlightDeleteStatusAsync(creator, id, null, HttpStatusCode.BadRequest);
        await AssertFlightDeleteStatusAsync(creator, id, "bad-rowversion", HttpStatusCode.BadRequest);

        await WriteFlightPlanningForDeletionAsync(colleague, initial, HttpMethod.Put, null, new
        {
            initial.CustomerId, initial.StationId, initial.OperationTypeId,
            initial.ScheduledArrivalUtc, initial.ScheduledDepartureUtc, initial.AircraftTypeId,
            plannedServiceIds = initial.PlannedServices.Select(service => service.ServiceId).ToArray()
        });
        var afterIdenticalPlanning = await FlightDeletionDetailAsync(creator, id);
        await WriteFlightPlanningForDeletionAsync(colleague, afterIdenticalPlanning, HttpMethod.Post, "assign",
            new { assignedStaffMemberIds = Array.Empty<Guid>() });
        var afterIdenticalAssignment = await FlightDeletionDetailAsync(creator, id);
        await WriteFlightPlanningForDeletionAsync(creator, afterIdenticalAssignment, HttpMethod.Post, "change-number",
            new { arrivalFlightNumber = "8941" });
        var updated = await FlightDeletionDetailAsync(creator, id);
        (await FlightDeletionItemAsync(creator, refs, id)).CanDelete.ShouldBeTrue();

        await AssertFlightDeleteStatusAsync(creator, id, initial.RowVersion, HttpStatusCode.Conflict);
        await AssertFlightDeleteStatusAsync(creator, id, updated.RowVersion, HttpStatusCode.NoContent);
        await AssertFlightDeleteStatusAsync(creator, id, updated.RowVersion, HttpStatusCode.NotFound);
        using var missing = await admin.GetAsync($"{Base}/flights/{id}");
        missing.StatusCode.ShouldBe(HttpStatusCode.NotFound);
        var list = await creator.GetFromJsonAsync<PagedList<FlightListItemDto>>($"{Base}/flights?stationId={refs.StationId}");
        list!.Items.ShouldNotContain(item => item.Id == id);
    }

    [Fact]
    public async Task Flight_deletion_remembers_other_edit_and_scopes_delegated_permission()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var creatorLogin = await CreateStaffLoginAsync(admin, refs, FlightCreatorPermissions);
        var editorLogin = await CreateStaffLoginAsync(admin, refs, [.. DispatcherPermissions, "operations.flights.update"]);
        var delegatedLogin = await CreateStaffLoginAsync(admin, refs,
            ["operations.flights.view", "operations.flights.delete"]);
        var deleteOnlyLogin = await CreateStaffLoginAsync(admin, refs, ["operations.flights.delete"]);
        using var creator = creatorLogin.Client;
        using var editor = editorLogin.Client;
        using var delegated = delegatedLogin.Client;
        using var deleteOnly = deleteOnlyLogin.Client;

        var id = await ScheduleFlightAsync(creator, refs.StationId, refs, "8942", [delegatedLogin.StaffId, deleteOnlyLogin.StaffId]);
        var initial = await FlightDeletionDetailAsync(creator, id);
        await WriteFlightPlanningForDeletionAsync(editor, initial, HttpMethod.Post, "change-number",
            new { arrivalFlightNumber = "8943" });
        var afterEditor = await FlightDeletionDetailAsync(creator, id);
        await WriteFlightPlanningForDeletionAsync(creator, afterEditor, HttpMethod.Post, "change-number",
            new { arrivalFlightNumber = "8942" });
        var current = await FlightDeletionDetailAsync(creator, id);
        current.FlightNumber.ShouldBe(initial.FlightNumber);
        (await FlightDeletionItemAsync(creator, refs, id)).CanDelete.ShouldBeFalse();
        (await FlightDeletionItemAsync(delegated, refs, id)).CanDelete.ShouldBeTrue();

        var inaccessibleAtSameStation = await ScheduleFlightAsync(admin, refs.StationId, refs, "8944", arrivalHours: 3);
        var inaccessibleAtOtherStation = await ScheduleFlightAsync(admin,
            await CreateStationAsync(admin, refs.CountryId), refs, "8945");
        foreach (var hidden in new[] { inaccessibleAtSameStation, inaccessibleAtOtherStation })
        {
            var hiddenDetail = await FlightDeletionDetailAsync(admin, hidden);
            await AssertFlightDeleteStatusAsync(delegated, hidden, hiddenDetail.RowVersion, HttpStatusCode.NotFound);
        }
        await AssertFlightDeleteStatusAsync(creator, id, current.RowVersion, HttpStatusCode.Forbidden);
        await AssertFlightDeleteStatusAsync(deleteOnly, id, current.RowVersion, HttpStatusCode.Forbidden);
        await AssertFlightDeleteStatusAsync(delegated, id, current.RowVersion, HttpStatusCode.NoContent);
    }

    [Fact]
    public async Task Flight_deletion_blocks_creator_with_saved_work_or_cancellation_and_remembers_cleared_colleague_reports()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var creatorLogin = await CreateStaffLoginAsync(admin, refs, FlightCreatorPermissions);
        var colleagueLogin = await CreateStaffLoginAsync(admin, refs, PortalOperatorPermissions);
        using var creator = creatorLogin.Client;
        using var colleague = colleagueLogin.Client;
        var ata = DateTimeOffset.UtcNow.AddHours(-1);
        var id = await SchedulePortalFlightAtAsync(creator, refs, "8946", ata.AddHours(-1), [creatorLogin.StaffId, colleagueLogin.StaffId]);
        var initial = await FlightDeletionDetailAsync(creator, id);

        var ownCancellation = await ReportCancellationAsync(creator, initial, "Own report");
        (await FlightDeletionItemAsync(creator, refs, id)).CanDelete.ShouldBeFalse();
        (await OperationsBatchDetailAsync(creator, id)).CanDelete.ShouldBeFalse();
        await AssertFlightDeleteStatusAsync(creator, id, ownCancellation.RowVersion, HttpStatusCode.Forbidden);
        var afterOwnRevert = await RevertCancellationAsync(creator, ownCancellation);
        (await FlightDeletionItemAsync(creator, refs, id)).CanDelete.ShouldBeTrue();

        var colleagueCancellation = await ReportCancellationAsync(colleague, afterOwnRevert, "Colleague report");
        var afterColleagueRevert = await RevertCancellationAsync(colleague, colleagueCancellation);
        (await FlightDeletionItemAsync(creator, refs, id)).CanDelete.ShouldBeFalse();
        (await OperationsBatchDetailAsync(creator, id)).CanDelete.ShouldBeFalse();
        await AssertFlightDeleteStatusAsync(creator, id, afterColleagueRevert.RowVersion, HttpStatusCode.Forbidden);

        var workId = await SchedulePortalFlightAtAsync(creator, refs, "8947", ata, [creatorLogin.StaffId]);
        var workFlight = await FlightDeletionDetailAsync(creator, workId);
        var aircraft = await OperationsBatchAircraftAsync(admin);
        using var savedWork = await WritePortalOperationsAsync(creator, workId, HttpMethod.Put, "batch",
            OperationsBatchInput(new SaveFlightArrivalRequest(ata, aircraft, "HZ-DELE", null, null)), workFlight.RowVersion);
        savedWork.StatusCode.ShouldBe(HttpStatusCode.OK);
        var afterWork = (await savedWork.Content.ReadFromJsonAsync<FlightDetailDto>())!;
        (await FlightDeletionItemAsync(creator, refs, workId)).CanDelete.ShouldBeFalse();
        (await OperationsBatchDetailAsync(creator, workId)).CanDelete.ShouldBeFalse();
        var delegatedLogin = await CreateStaffLoginAsync(admin, refs,
            ["operations.flights.view", "operations.flights.delete", "operations.flights.view-station"]);
        using var delegated = delegatedLogin.Client;
        (await OperationsBatchDetailAsync(delegated, workId)).CanDelete.ShouldBeTrue();
        await AssertFlightDeleteStatusAsync(creator, workId, afterWork.RowVersion, HttpStatusCode.Forbidden);

        async Task<FlightCancellationSavedDto> ReportCancellationAsync(HttpClient client, FlightDetailDto detail, string remarks)
        {
            using var response = await WritePortalOperationsAsync(client, id, HttpMethod.Put, "cancellation",
                new SaveFlightCancellationRequest(ata.AddMinutes(15), remarks), detail.RowVersion);
            response.StatusCode.ShouldBe(HttpStatusCode.OK);
            return (await response.Content.ReadFromJsonAsync<FlightCancellationSavedDto>())!;
        }

        async Task<FlightDetailDto> RevertCancellationAsync(HttpClient client, FlightCancellationSavedDto saved)
        {
            using var response = await WritePortalOperationsAsync(client, id, HttpMethod.Delete,
                $"cancellation/{saved.Submission.Id}", null, saved.RowVersion);
            response.StatusCode.ShouldBe(HttpStatusCode.OK);
            var detail = await FlightDeletionDetailAsync(client, id);
            detail.CancellationSubmissions!.ShouldBeEmpty();
            return detail;
        }
    }

    [Fact]
    public async Task Flight_deletion_requires_privileged_access_when_legacy_editor_is_unknown()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var creatorLogin = await CreateStaffLoginAsync(admin, refs, FlightCreatorPermissions);
        using var creator = creatorLogin.Client;
        var id = await ScheduleFlightAsync(creator, refs.StationId, refs, "8953");

        await using (var scope = factory.Services.CreateAsyncScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<OperationsDbContext>();
            await db.Database.ExecuteSqlInterpolatedAsync($"""
                UPDATE [operations].[flights]
                SET [HasBeenEditedByAnotherUser] = NULL, [UpdatedAtUtc] = [CreatedAtUtc]
                WHERE [Id] = {id};
                """);
        }

        var legacy = await FlightDeletionDetailAsync(creator, id);
        (await FlightDeletionItemAsync(creator, refs, id)).CanDelete.ShouldBeFalse();
        await AssertFlightDeleteStatusAsync(creator, id, legacy.RowVersion, HttpStatusCode.Forbidden);
        await WriteFlightPlanningForDeletionAsync(creator, legacy, HttpMethod.Post, "change-number",
            new { arrivalFlightNumber = "8954" });
        var latest = await FlightDeletionDetailAsync(creator, id);
        (await FlightDeletionItemAsync(creator, refs, id)).CanDelete.ShouldBeFalse();
        await AssertFlightDeleteStatusAsync(creator, id, latest.RowVersion, HttpStatusCode.Forbidden);
        await AssertFlightDeleteStatusAsync(admin, id, latest.RowVersion, HttpStatusCode.NoContent);
    }

    [Fact]
    public async Task Flight_deletion_keeps_creator_eligibility_after_automated_closure()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var creatorLogin = await CreateStaffLoginAsync(admin, refs, FlightCreatorPermissions);
        using var creator = creatorLogin.Client;
        var now = DateTimeOffset.UtcNow;
        var id = await PostForIdAsync(creator, $"{Base}/flights", new
        {
            customerId = refs.CustomerId, refs.StationId, refs.OperationTypeId, refs.AircraftTypeId, arrivalFlightNumber = "8948",
            scheduledArrivalUtc = now.AddHours(-4), scheduledDepartureUtc = now.AddHours(-3),
            plannedServiceIds = new[] { WellKnownMasterDataIds.AircraftPerLandingService },
            assignedStaffMemberIds = Array.Empty<Guid>()
        });

        var worker = new FlightAutoCloseBackgroundService(factory.Services.GetRequiredService<IServiceScopeFactory>(),
            new AutoCloseTestClock(now), NullLogger<FlightAutoCloseBackgroundService>.Instance);
        await worker.RunOnceAsync(CancellationToken.None);
        var item = await FlightDeletionItemAsync(creator, refs, id);
        item.Status.ShouldBe("AutoClosed");
        item.CanDelete.ShouldBeTrue();
        var detail = await FlightDeletionDetailAsync(creator, id);
        await AssertFlightDeleteStatusAsync(creator, id, detail.RowVersion, HttpStatusCode.NoContent);
    }

    [Fact]
    public async Task Flight_deletion_rejects_creator_when_another_edit_commits_during_deletion()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var creatorLogin = await CreateStaffLoginAsync(admin, refs, FlightCreatorPermissions);
        var editorLogin = await CreateStaffLoginAsync(admin, refs, [.. DispatcherPermissions, "operations.flights.update"]);
        using var creator = creatorLogin.Client;
        using var editor = editorLogin.Client;
        var id = await ScheduleFlightAsync(creator, refs.StationId, refs, "8949");
        var initial = await FlightDeletionDetailAsync(creator, id);

        var barrier = new FlightDeletionSaveBarrier(id);
        using var deleteHost = factory.WithWebHostBuilder(builder => builder.ConfigureTestServices(services =>
            services.AddDbContext<OperationsDbContext>(options => options.AddInterceptors(barrier))));
        using var deleteClient = deleteHost.CreateClient();
        deleteClient.DefaultRequestHeaders.Authorization = creator.DefaultRequestHeaders.Authorization;
        var pendingDelete = AssertFlightDeleteStatusAsync(deleteClient, id, initial.RowVersion, HttpStatusCode.Conflict);
        try
        {
            await barrier.DeleteReady.WaitAsync(TimeSpan.FromSeconds(30));
            await WriteFlightPlanningForDeletionAsync(editor, initial, HttpMethod.Post, "change-number",
                new { arrivalFlightNumber = "8950" });
        }
        finally
        {
            barrier.Release();
            await pendingDelete;
        }

        var afterEdit = await FlightDeletionDetailAsync(creator, id);
        afterEdit.FlightNumber.ShouldBe("8950");
        (await FlightDeletionItemAsync(creator, refs, id)).CanDelete.ShouldBeFalse();
        await AssertFlightDeleteStatusAsync(creator, id, afterEdit.RowVersion, HttpStatusCode.Forbidden);
    }

    [Fact]
    public async Task Flight_deletion_removes_approved_return_to_ramp_graph_and_retries_files_and_reuses_order_number()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var workerLogin = await CreateStaffLoginAsync(admin, refs, PortalOperatorPermissions);
        using var worker = workerLogin.Client;
        var ata = DateTimeOffset.UtcNow.AddHours(-2);
        var atd = ata.AddHours(1);
        var id = await SchedulePortalFlightAtAsync(admin, refs, "8951", ata, [workerLogin.StaffId]);
        var aircraft = await OperationsBatchAircraftAsync(admin);
        var initial = await OperationsBatchSnapshotAsync(worker, id);
        var png = ServicePng();
        var attachment = new SaveFlightServiceAttachmentRequest(Guid.NewGuid(), (int)AttachmentKind.Image,
            "work.png", "image/png", png);
        var normalService = OperationsBatchClosedService(refs.ServiceId, workerLogin.StaffId, ata.AddMinutes(10), ata.AddMinutes(30))
            with { Attachments = [attachment] };
        var normalTask = OperationsBatchClosedTask(workerLogin.StaffId, ata.AddMinutes(30), ata.AddMinutes(50));
        using var batchResponse = await WritePortalOperationsAsync(worker, id, HttpMethod.Put, "batch",
            OperationsBatchInput(new(ata, aircraft, "HZ-DELE", null, null), new(atd, png, atd, null),
                [new(Guid.NewGuid(), normalService)], [new(Guid.NewGuid(), normalTask)]), initial.Detail.RowVersion);
        batchResponse.StatusCode.ShouldBe(HttpStatusCode.OK);
        var normalWork = (await batchResponse.Content.ReadFromJsonAsync<FlightDetailDto>())!;

        var returnedAt = atd.AddMinutes(15);
        var leftAgain = returnedAt.AddMinutes(30);
        var rtrId = Guid.NewGuid();
        var rtrService = OperationsBatchClosedService(refs.ServiceId, workerLogin.StaffId, returnedAt.AddMinutes(1), returnedAt.AddMinutes(20));
        var rtrTask = OperationsBatchClosedTask(workerLogin.StaffId, returnedAt.AddMinutes(5), returnedAt.AddMinutes(25))
            with { Attachments = [attachment with { Id = Guid.NewGuid(), FileName = "rtr.png" }] };
        var rtrInput = new SaveFlightReturnToRampRequest(new(returnedAt),
            new(leftAgain, null, png, "signature.png", "image/png", leftAgain),
            [new(Guid.NewGuid(), rtrService)], [new(Guid.NewGuid(), rtrTask)]);
        using var returnResponse = await WritePortalOperationsAsync(worker, id, HttpMethod.Put, $"returns-to-ramp/{rtrId}",
            rtrInput, normalWork.RowVersion);
        returnResponse.StatusCode.ShouldBe(HttpStatusCode.OK);
        var before = await OperationsBatchSnapshotAsync(worker, id);
        var flightFiles = before.StoredFiles.Except(initial.StoredFiles).ToArray();
        flightFiles.Length.ShouldBe(4);
        var approved = await ApprovePortalFlightAsync(admin, id, before.Detail.RowVersion);
        approved.WorkOrderNumber.ShouldNotBeNullOrWhiteSpace();
        var expectedAuditActor = (await admin.GetFromJsonAsync<JsonElement>($"{IdentityBase}/me")).GetProperty("id").GetGuid();

        var innerStorage = factory.Services.GetRequiredService<IFileStorage>();
        using var faultHost = factory.WithWebHostBuilder(builder => builder.ConfigureTestServices(services =>
            services.Replace(ServiceDescriptor.Singleton<IFileStorage>(new FailFlightDeleteFileStorage(innerStorage)))));
        using var faultClient = faultHost.CreateClient();
        faultClient.DefaultRequestHeaders.Authorization = admin.DefaultRequestHeaders.Authorization;
        await AssertFlightDeleteStatusAsync(faultClient, id, approved.RowVersion, HttpStatusCode.NoContent);

        await using (var scope = factory.Services.CreateAsyncScope())
        {
            var db = scope.ServiceProvider.GetRequiredService<OperationsDbContext>();
            (await db.Flights.AnyAsync(flight => flight.Id == id)).ShouldBeFalse();
            (await db.Set<FlightReturnToRamp>().AnyAsync(rtr => rtr.Id == rtrId)).ShouldBeFalse();
            (await db.Set<FlightTask>().AnyAsync(task => task.FlightId == id)).ShouldBeFalse();
            (await db.Set<FlightService>().AnyAsync(service => service.FlightId == id)).ShouldBeFalse();
            (await db.FlightUserActivities.AnyAsync(activity => activity.FlightId == id)).ShouldBeFalse();
            var auditRows = await db.OutboxMessages.AsNoTracking().Where(message =>
                    message.Type.Contains(nameof(AuditEntryRecorded)) && message.Content.Contains(id.ToString()))
                .Select(message => message.Content).ToArrayAsync();
            var deletion = auditRows.Select(row => JsonSerializer.Deserialize<AuditEntryRecorded>(row)!)
                .Where(item => item.EntityId == id && item.Action == AuditActions.Deleted).ShouldHaveSingleItem();
            deletion.ActorId.ShouldBe(expectedAuditActor);
            deletion.RootSubjectId.ShouldBe(id);
        }

        flightFiles.ShouldAllBe(path => File.Exists(path));
        await factory.DrainOutboxesAsync();
        flightFiles.ShouldAllBe(path => !File.Exists(path));
        using var missingMobile = await worker.GetAsync($"{Base}/flights/mobile/{id}");
        missingMobile.StatusCode.ShouldBe(HttpStatusCode.NotFound);

        var replacementId = await SchedulePortalFlightAtAsync(admin, refs, "8952", ata, []);
        var replacement = await PortalOperationsDetailAsync(admin, replacementId);
        using var canceled = await WritePortalOperationsAsync(admin, replacementId, HttpMethod.Put, "cancellation",
            new SaveFlightCancellationRequest(ata, "Canceled before service"), replacement.RowVersion);
        canceled.StatusCode.ShouldBe(HttpStatusCode.OK);
        var cancellation = (await canceled.Content.ReadFromJsonAsync<FlightCancellationSavedDto>())!;
        var replacementApproval = await ApprovePortalFlightAsync(admin, replacementId, cancellation.RowVersion);
        replacementApproval.WorkOrderNumber.ShouldBe(approved.WorkOrderNumber);
    }

    [Fact]
    public async Task Flight_deletion_prevents_mobile_adhoc_replay_after_creator_removes_flight()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var creatorLogin = await CreateStaffLoginAsync(admin, refs, PortalOperatorPermissions);
        var colleagueLogin = await CreateStaffLoginAsync(admin, refs, PortalOperatorPermissions);
        using var colleague = colleagueLogin.Client;
        using var creator = creatorLogin.Client;
        var id = Guid.NewGuid();
        var input = AdHocDetails(refs.CustomerId);
        using var first = await CreateMobileAdHocAsync(creator, id, input);
        first.StatusCode.ShouldBe(HttpStatusCode.OK);
        var detail = (await first.Content.ReadFromJsonAsync<FlightDetailDto>())!;
        detail.CanDelete.ShouldBeTrue();
        (await FlightDeletionItemAsync(creator, refs, id)).CanDelete.ShouldBeTrue();
        var orders = $"{Base}/flights?stationId={refs.StationId}&workOrdersOnly=true";
        foreach (var (client, canDelete) in new[] { (creator, true), (colleague, false) })
        {
            var grid = (await client.GetFromJsonAsync<PagedList<FlightListItemDto>>(orders))!;
            grid.Items.Single(item => item.Id == id).CanDelete.ShouldBe(canDelete);
            (await OperationsBatchDetailAsync(client, id)).CanDelete.ShouldBe(canDelete);
            using var batch = await client.PostAsJsonAsync($"{Base}/flights/mobile/details/batch",
                new MobileFlightDetailsBatchRequest([id]));
            batch.StatusCode.ShouldBe(HttpStatusCode.OK);
            (await batch.Content.ReadFromJsonAsync<MobileFlightDetailsBatchDto>())!.Items.ShouldHaveSingleItem().CanDelete.ShouldBe(canDelete);
        }

        await AssertFlightDeleteStatusAsync(colleague, id, detail.RowVersion, HttpStatusCode.Forbidden);
        await AssertFlightDeleteStatusAsync(creator, id, detail.RowVersion, HttpStatusCode.NoContent);
        using var replay = await CreateMobileAdHocAsync(creator, id, input);
        replay.StatusCode.ShouldBe(HttpStatusCode.NotFound);
        using var missing = await creator.GetAsync($"{Base}/flights/mobile/{id}");
        missing.StatusCode.ShouldBe(HttpStatusCode.NotFound);
        using var details = await creator.PostAsJsonAsync($"{Base}/flights/mobile/details/batch",
            new MobileFlightDetailsBatchRequest([id]));
        details.StatusCode.ShouldBe(HttpStatusCode.OK);
        (await details.Content.ReadFromJsonAsync<MobileFlightDetailsBatchDto>())!.MissingFlightIds.ShouldBe([id]);
    }

    private static async Task<FlightDetailDto> FlightDeletionDetailAsync(HttpClient client, Guid id) =>
        (await client.GetFromJsonAsync<FlightDetailDto>($"{Base}/flights/{id}"))!;

    private static async Task<FlightListItemDto> FlightDeletionItemAsync(HttpClient client, MasterDataRefs refs, Guid id)
    {
        var list = (await client.GetFromJsonAsync<PagedList<FlightListItemDto>>($"{Base}/flights?stationId={refs.StationId}"))!;
        return list.Items.Single(item => item.Id == id);
    }

    private static async Task AssertBulkFlightDeleteStatusAsync(HttpClient client, HttpStatusCode status,
        params FlightListItemDto[] selected)
    {
        var flights = selected.Select(row => new { flightId = row.Id, row.RowVersion }).ToArray();
        using var response = await client.PostAsJsonAsync($"{Base}/flights/bulk-delete", new { flights });
        response.StatusCode.ShouldBe(status, await response.Content.ReadAsStringAsync());
    }

    private static async Task AssertFlightDeleteStatusAsync(HttpClient client, Guid id, string? version, HttpStatusCode status)
    {
        using var request = new HttpRequestMessage(HttpMethod.Delete, $"{Base}/flights/{id}");
        if (version is not null)
            request.Headers.TryAddWithoutValidation("If-Match", version);
        using var response = await client.SendAsync(request);
        response.StatusCode.ShouldBe(status, await response.Content.ReadAsStringAsync());
    }

    private static async Task WriteFlightPlanningForDeletionAsync(HttpClient client, FlightDetailDto flight,
        HttpMethod method, string? route, object input)
    {
        var path = route is null ? $"{Base}/flights/{flight.Id}" : $"{Base}/flights/{flight.Id}/{route}";
        using var request = new HttpRequestMessage(method, path) { Content = JsonContent.Create(input) };
        request.Headers.TryAddWithoutValidation("If-Match", flight.RowVersion);
        using var response = await client.SendAsync(request);
        response.StatusCode.ShouldBe(HttpStatusCode.NoContent, await response.Content.ReadAsStringAsync());
    }

    private sealed class FlightDeletionSaveBarrier(Guid id) : SaveChangesInterceptor
    {
        private readonly TaskCompletionSource _deleteReady = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private readonly TaskCompletionSource _release = new(TaskCreationOptions.RunContinuationsAsynchronously);

        internal Task DeleteReady => _deleteReady.Task;

        internal void Release() => _release.TrySetResult();

        public override async ValueTask<InterceptionResult<int>> SavingChangesAsync(DbContextEventData eventData,
            InterceptionResult<int> result, CancellationToken cancellationToken = default)
        {
            if (eventData.Context is OperationsDbContext db && db.ChangeTracker.Entries<Flight>()
                .Any(entry => entry.Entity.Id == id && entry.State == EntityState.Deleted))
            {
                _deleteReady.TrySetResult();
                await _release.Task.WaitAsync(TimeSpan.FromSeconds(30), cancellationToken);
            }
            return result;
        }
    }

    private sealed class FailFlightDeleteFileStorage(IFileStorage inner) : IFileStorage
    {
        public Task<StoredFile> SaveAsync(string container, string fileName, string contentType, Stream content,
            CancellationToken cancellationToken = default) => inner.SaveAsync(container, fileName, contentType, content, cancellationToken);

        public Task<Stream?> OpenAsync(string storageKey, CancellationToken cancellationToken = default) =>
            inner.OpenAsync(storageKey, cancellationToken);

        public Task DeleteAsync(string storageKey, CancellationToken cancellationToken = default) =>
            throw new IOException("Simulated flight deletion file storage outage.");
    }
}
