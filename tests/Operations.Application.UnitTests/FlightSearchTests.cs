using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Contracts.Authorization;
using BuildingBlocks.Domain.Results;
using MasterData.Contracts.Seeding;
using Microsoft.EntityFrameworkCore;
using Operations.Application.Abstractions;
using Operations.Application.Authorization;
using Operations.Application.Common;
using Operations.Application.Contracts;
using Operations.Application.Features.Flights;
using Operations.Domain.Authorization;
using Operations.Domain.Flights;
using Operations.Domain.ValueObjects;
using Operations.Infrastructure.Persistence;
using Shouldly;

namespace Operations.Application.UnitTests;

public sealed class FlightSearchTests
{
    private static readonly DateTimeOffset Now = new(2026, 11, 13, 12, 0, 0, TimeSpan.Zero);
    private static readonly byte[] Version = [1, 0, 0, 0, 0, 0, 0, 0];

    [Fact]
    public async Task Exact_discovery_includes_unassigned_regular_only_and_never_widens_normal_feed()
    {
        await using var f = new Fixture(); var regular = f.NewFlight();
        f.Db.Flights.AddRange(regular, f.NewFlight("1000"), f.NewFlight(perLanding: true), f.NewFlight(adHoc: true),
            f.NewFlight(station: Guid.NewGuid()), f.NewFlight(sta: Now.AddHours(13), std: Now.AddHours(14)));
        await f.Db.SaveChangesAsync(); f.Db.ChangeTracker.Clear();
        var found = await new GetMobileFlightSearchQueryHandler(f.Db, f.Scope, NoopCustomerLogoReader.Instance, f.Reader)
            .Handle(new(" sv100 "), CancellationToken.None);
        found.Value.Items.ShouldHaveSingleItem().Id.ShouldBe(regular.Id);
        var normal = await new GetMobileFlightsQueryHandler(f.Db, f.Scope, NoopCustomerLogoReader.Instance, f.Reader)
            .Handle(new(Category: "MyFlights"), CancellationToken.None);
        normal.Value.Items.ShouldBeEmpty();
        (await f.Db.FlightUserActivities.CountAsync()).ShouldBe(0);
    }

    [Fact]
    public async Task Offline_search_index_pages_pending_unassigned_flights_without_a_lower_schedule_cutoff()
    {
        await using var f = new Fixture();
        var current = f.NewFlight("101");
        var pastEdge = f.NewFlight("102", sta: Now.AddHours(-14), std: Now.AddHours(-12));
        var futureEdge = f.NewFlight("103", sta: Now.AddHours(12), std: Now.AddHours(13));
        var overdue = f.NewFlight("109", sta: Now.AddDays(-30), std: Now.AddDays(-30).AddHours(1));
        var otherAssigned = f.NewFlight("104");
        otherAssigned.ReplaceAssignedEmployees([new(Guid.NewGuid(), "Colleague", "E2")], Now).IsSuccess.ShouldBeTrue();
        var ownAssigned = f.NewFlight("105");
        ownAssigned.ReplaceAssignedEmployees([new(f.Actor.StaffMemberId, "Searcher", "E1")], Now).IsSuccess.ShouldBeTrue();
        f.Db.Flights.AddRange(current, pastEdge, futureEdge, overdue, otherAssigned, ownAssigned,
            f.NewFlight("106", perLanding: true), f.NewFlight("107", adHoc: true),
            f.NewFlight("108", station: Guid.NewGuid()),
            f.NewFlight("110", sta: Now.AddHours(12).AddTicks(1), std: Now.AddHours(13)));
        await f.Db.SaveChangesAsync(); f.Db.ChangeTracker.Clear();
        var handler = new GetMobileFlightSearchQueryHandler(f.Db, f.Scope, NoopCustomerLogoReader.Instance, f.Reader);
        var first = await handler.Handle(new("", PageSize: 2, UnassignedIndex: true), CancellationToken.None);
        var second = await handler.Handle(new("", Page: 2, PageSize: 2, UnassignedIndex: true), CancellationToken.None);
        var third = await handler.Handle(new("", Page: 3, PageSize: 2, UnassignedIndex: true), CancellationToken.None);
        var expected = new[] { current, pastEdge, futureEdge, overdue, otherAssigned }.OrderByDescending(item => item.Schedule.Sta)
            .ThenBy(item => item.Id).Select(item => item.Id).ToArray();
        first.IsSuccess.ShouldBeTrue(); second.IsSuccess.ShouldBeTrue();
        first.Value.Items.Concat(second.Value.Items).Concat(third.Value.Items).Select(item => item.Id).ShouldBe(expected);
        first.Value.TotalCount.ShouldBe(5); first.Value.HasNextPage.ShouldBeTrue(); second.Value.HasNextPage.ShouldBeTrue(); third.Value.HasNextPage.ShouldBeFalse();
        first.Value.StationId.ShouldBe(f.Actor.StationId); first.Value.AsOfUtc.ShouldBe(Now);
        first.Value.WindowStartUtc.ShouldBe(Now.AddHours(-12)); first.Value.WindowEndUtc.ShouldBe(Now.AddHours(12));
        first.Value.Items.Concat(second.Value.Items).ShouldAllBe(item => !item.IsMyFlight && !item.IsAdHocFlight && !item.IsPerLanding);
        f.Db.ChangeTracker.Entries<Flight>().ShouldBeEmpty();
        (await f.Db.FlightUserActivities.CountAsync()).ShouldBe(0);
        var empty = await handler.Handle(new("", Page: 4, PageSize: 2, UnassignedIndex: true), CancellationToken.None);
        empty.Value.Items.ShouldBeEmpty(); empty.Value.TotalCount.ShouldBe(5); empty.Value.StationId.ShouldBe(f.Actor.StationId);
        (await handler.Handle(new(""), CancellationToken.None)).Value.Items.ShouldBeEmpty();
    }

    [Fact]
    public async Task Offline_search_index_rejects_revoked_scope_and_missing_station_metadata()
    {
        await using var f = new Fixture(); await f.PersistAsync(f.NewFlight());
        var denied = await new GetMobileFlightSearchQueryHandler(f.Db, new DeniedScope(), NoopCustomerLogoReader.Instance, f.Reader)
            .Handle(new("", UnassignedIndex: true), CancellationToken.None);
        denied.Error.Code.ShouldBe("Operations.Scope.StationInactive");
        f.Reader.StationExists = false;
        var missing = await new GetMobileFlightSearchQueryHandler(f.Db, f.Scope, NoopCustomerLogoReader.Instance, f.Reader)
            .Handle(new("", UnassignedIndex: true), CancellationToken.None);
        missing.Error.Code.ShouldBe("Operations.Flight.StationDataUnavailable");
        (await f.Db.FlightUserActivities.CountAsync()).ShouldBe(0);
    }

    [Fact]
    public async Task Unassigned_employee_can_add_more_work_after_a_combined_save_without_joining_the_roster()
    {
        await using var f = new Fixture();
        var flight = await f.PersistAsync(f.NewFlight());
        var first = await f.BatchAsync(flight.Id, new(f.Arrival,
            ServiceChanges: [new(Guid.NewGuid(), f.Service)], TaskChanges: [new(Guid.NewGuid(), f.Task)]));
        first.IsSuccess.ShouldBeTrue();
        first.Value.IsUnassignedSearchFlight.ShouldBeTrue();
        first.Value.CanAddServices.ShouldBe(true);
        first.Value.CanAddTasks.ShouldBe(true);

        var more = await f.BatchAsync(flight.Id, new(TaskChanges: [new(Guid.NewGuid(), f.Task)]));
        more.IsSuccess.ShouldBeTrue();
        more.Value.Tasks!.Count.ShouldBe(2);
        more.Value.AssignedEmployees.ShouldBeEmpty();
        (await f.Db.FlightUserActivities.SingleAsync()).UsedSearch.ShouldBeTrue();
        var scheduled = await new GetMobileFlightsQueryHandler(f.Db, f.Scope, NoopCustomerLogoReader.Instance, f.Reader)
            .Handle(new(Category: "MyFlights"), CancellationToken.None);
        scheduled.Value.Items.ShouldBeEmpty();
    }

    [Fact]
    public async Task Unassigned_employee_can_save_arrival_then_record_the_planned_service_and_depart()
    {
        await using var f = new Fixture();
        var flight = await f.PersistAsync(f.NewFlight());
        (await f.BatchAsync(flight.Id, new(Arrival: f.Arrival))).IsSuccess.ShouldBeTrue();
        var service = f.Service;
        var end = Now.AddMinutes(30);
        var saved = await f.SaveServiceAsync(flight.Id, Guid.NewGuid(), service with
        {
            EndUtc = end, Performers = [service.Performers.Single() with { EndUtc = end }]
        });
        saved.IsSuccess.ShouldBeTrue();

        var departed = await f.BatchAsync(flight.Id, new(Departure: new(end, null, null, null)));
        departed.IsSuccess.ShouldBeTrue();
        departed.Value.DepartureSubmissions!.ShouldHaveSingleItem().Atd.ShouldBe(end);
        departed.Value.AssignedEmployees.ShouldBeEmpty();
    }

    [Fact]
    public async Task Unassigned_employee_can_cancel_and_revert_their_own_cancellation()
    {
        await using var f = new Fixture();
        var flight = await f.PersistAsync(f.NewFlight());
        (await f.DetailAsync(flight.Id)).Value.CanSaveCancellation.ShouldBeTrue();
        var save = new SaveFlightCancellationCommandHandler(f.Writes, f.Scope, new(f.Reader), new Clock(),
            NoopMobileSyncBroadcaster.Instance, NoopFlightWorkOrderEmailQueue.Instance);
        var canceled = await save.Handle(new(flight.Id, new(Now, null), Version), default);
        canceled.IsSuccess.ShouldBeTrue();
        canceled.Value.Submission.SubmittedByEmployee!.StaffMemberId.ShouldBe(f.Actor.StaffMemberId);
        var detail = (await f.DetailAsync(flight.Id)).Value;
        detail.CanSaveCancellation.ShouldBeTrue();
        detail.CanSaveArrival.ShouldBeFalse();
        detail.CanShare.ShouldBeFalse();

        var undo = new RevertFlightCancellationCommandHandler(f.Writes, f.Scope, new Clock(),
            NoopMobileSyncBroadcaster.Instance, NoopFlightWorkOrderEmailQueue.Instance);
        var reverted = await undo.Handle(new(flight.Id, canceled.Value.Submission.Id, Convert.FromBase64String(detail.RowVersion)), default);
        reverted.IsSuccess.ShouldBeTrue();
        reverted.Value.CancellationSubmissions.ShouldBeEmpty();
        (await f.DetailAsync(flight.Id)).Value.AssignedEmployees.ShouldBeEmpty();
    }

    [Fact]
    public async Task Unassigned_employee_cannot_close_a_service_outside_their_allowance_even_when_only_filling_missing_ends()
    {
        await using var f = new Fixture();
        var seeded = await f.SeedForeignWorkAsync();
        f.Reader.AllowedServicesOverride = new HashSet<Guid>();
        var detail = (await f.DetailAsync(seeded.FlightId)).Value;
        var card = detail.Services!.Single();
        card.CanCloseOnly.ShouldBeFalse();
        card.CanSetEnd.ShouldBeFalse();
        card.CanEdit.ShouldBeFalse();
        card.CanDelete.ShouldBeFalse();
        detail.CanAddServices.ShouldBe(false);
        detail.CanAddTasks.ShouldBe(true);
        var closed = seeded.Service with
        {
            EndUtc = Now.AddMinutes(30),
            Performers = seeded.Service.Performers.Select(item => item with { EndUtc = item.EndUtc ?? Now.AddMinutes(25) }).ToArray()
        };
        var result = await f.SaveServiceAsync(seeded.FlightId, seeded.ServiceId, closed);
        result.Error.Code.ShouldBe("Operations.WorkOrder.ServiceNotAllowed");
        var batch = await f.BatchAsync(seeded.FlightId, new(ServiceChanges: [new(seeded.ServiceId, closed)]));
        batch.Error.Code.ShouldBe("Operations.WorkOrder.ServiceNotAllowed");
        f.Writes.SaveCalls.ShouldBe(0);
        (await f.ReadAsync(seeded.FlightId)).Services.Single().Window.ToUtc.ShouldBeNull();
        (await f.Db.FlightUserActivities.CountAsync()).ShouldBe(0);
    }

    [Fact]
    public async Task Unassigned_employee_can_correct_colleagues_actuals_staff_and_duration_resources_in_one_save()
    {
        await using var f = new Fixture();
        var seeded = await f.SeedForeignWorkAsync(withTask: true);
        var before = (await f.DetailAsync(seeded.FlightId)).Value;
        before.CanSaveArrival.ShouldBeTrue();
        var originalService = before.Services.ShouldNotBeNull().ShouldHaveSingleItem();
        originalService.CanEdit.ShouldBeTrue();
        originalService.CanCloseOnly.ShouldBeFalse();
        var originalTask = before.Tasks.ShouldNotBeNull().ShouldHaveSingleItem();
        originalTask.CanEdit.ShouldBeTrue();
        originalTask.CanCloseOnly.ShouldBeFalse();
        var end = Now.AddMinutes(30);
        var closedService = seeded.Service with
        {
            EndUtc = end, Notes = "Updated",
            Performers = seeded.Service.Performers.Select(item => item with { EndUtc = end }).ToArray()
        };
        var task = seeded.Task!;
        var closedTask = task with
        {
            EndUtc = end, Notes = "Revised",
            Performers = task.Performers.Select(item => item with { EndUtc = end }).ToArray(),
            Tools = task.Tools.Select(item => item with { EndUtc = end }).ToArray()
        };
        var result = await f.BatchAsync(seeded.FlightId, new(
            Arrival: f.Arrival with { Remarks = "Reviewed", TargetSubmissionId = before.ArrivalSubmissions!.Single().Id },
            Departure: new(end.AddMinutes(5), null, null, null),
            ServiceChanges: [new(seeded.ServiceId, closedService)], TaskChanges: [new(seeded.TaskId!.Value, closedTask)]));
        result.IsSuccess.ShouldBeTrue(result.Error.ToString());
        var saved = result.Value;
        var savedArrival = saved.ArrivalSubmissions.ShouldNotBeNull().ShouldHaveSingleItem();
        savedArrival.Remarks.ShouldBe("Reviewed");
        savedArrival.CreatedByUserId.ShouldBe(f.AuthorUserId);
        saved.DepartureSubmissions.ShouldNotBeNull().ShouldHaveSingleItem().HasSignature.ShouldBeFalse();
        var savedService = saved.Services.ShouldNotBeNull().ShouldHaveSingleItem();
        var savedTask = saved.Tasks.ShouldNotBeNull().ShouldHaveSingleItem();
        savedService.Performers.ShouldAllBe(p => p.EndUtc == end);
        savedTask.Tools.ShouldAllBe(t => t.EndUtc == end);
        savedService.CreatedByUserId.ShouldBe(f.AuthorUserId);
        savedTask.UpdatedByUserId.ShouldBe(f.Actor.UserId);
        savedService.CanSetEnd.ShouldBeTrue();
        savedTask.CanSetEnd.ShouldBeTrue();
        saved.AssignedEmployees.ShouldBeEmpty();
        (await f.Db.FlightUserActivities.SingleAsync()).UsedSearch.ShouldBeTrue();
    }

    [Fact]
    public async Task Unassigned_mobile_employee_can_delete_colleagues_service_and_task_in_one_save()
    {
        await using var f = new Fixture();
        var seeded = await f.SeedForeignWorkAsync(withTask: true);
        var before = (await f.DetailAsync(seeded.FlightId)).Value;
        before.Services!.Single().CanDelete.ShouldBeTrue();
        before.Tasks!.Single().CanDelete.ShouldBeTrue();

        var result = await f.BatchAsync(seeded.FlightId, new(
            ServiceChanges: [new(seeded.ServiceId, null)], TaskChanges: [new(seeded.TaskId!.Value, null)]));
        result.IsSuccess.ShouldBeTrue();
        result.Value.Services!.ShouldBeEmpty();
        result.Value.Tasks!.ShouldBeEmpty();
        result.Value.AssignedEmployees.ShouldBeEmpty();
    }

    private sealed record Seeded(Guid FlightId, Guid ServiceId, SaveFlightServiceRequest Service, Guid? TaskId = null, SaveFlightTaskRequest? Task = null);
    private sealed class Fixture : IAsyncDisposable
    {
        public OperationsDbContext Db { get; } = new(new DbContextOptionsBuilder<OperationsDbContext>().UseInMemoryDatabase(Guid.NewGuid().ToString()).Options);
        public SchedulingMasterDataReader Reader { get; } = new();
        public MobileFlightScopeContext Actor { get; }
        public Scope Scope { get; }
        public WriteBoundary Writes { get; }
        public Guid AuthorUserId { get; } = Guid.NewGuid();
        private StaffMemberSnapshot Author { get; } = new(Guid.NewGuid(), "Original employee", "E2");
        private Guid AircraftId { get; } = Guid.NewGuid();
        public SaveFlightArrivalRequest Arrival => new(Now.AddHours(-1), AircraftId, "hz-test", null, null);
        public SaveFlightServiceRequest Service => new(Reader.ServiceId, Now, null, "ref", "Work", [new(Guid.NewGuid(), Actor.StaffMemberId, Now)]);
        public SaveFlightTaskRequest Task => new(0, null, Now, null, null, "Task", [new(Guid.NewGuid(), Actor.StaffMemberId, Now)], [], [], []);
        public Fixture()
        {
            Actor = new(Reader.StationId, Guid.NewGuid(), Guid.NewGuid(), Now); Scope = new(Actor); Writes = new(Db);
            Reader.StaffMembers[Actor.StaffMemberId] = new(Actor.StaffMemberId, "Searcher", "E1", Reader.StationId, Actor.UserId, true);
            Reader.AircraftTypes[AircraftId] = new(AircraftId, "Boeing", "737", true);
        }
        public Flight NewFlight(string number = "100", bool perLanding = false, bool adHoc = false, Guid? station = null, DateTimeOffset? sta = null, DateTimeOffset? std = null) =>
            Flight.ScheduleNew(new(Guid.NewGuid(), "SV", "Customer"), new(station ?? Reader.StationId, "RUH", "Riyadh"),
                new(adHoc ? WellKnownMasterDataIds.AdHocOperationType : Guid.NewGuid(), "Operation"), FlightNumber.Create("SV", number, null).Value,
                ScheduledTime.Create(sta ?? Now, std ?? Now.AddHours(1)).Value, null,
                [new(perLanding ? WellKnownMasterDataIds.AircraftPerLandingService : Reader.ServiceId, "Service")], [], AuthorUserId, Now).Value;
        public async Task<Flight> PersistAsync(Flight flight)
        {
            Db.Flights.Add(flight); Db.Entry(flight).Property(item => item.RowVersion).CurrentValue = Version.ToArray();
            await Db.SaveChangesAsync(); Db.ChangeTracker.Clear(); return flight;
        }
        public async Task<Seeded> SeedForeignWorkAsync(bool withTask = false)
        {
            var flight = NewFlight(); var aircraft = new AircraftTypeSnapshot(AircraftId, "Boeing", "737");
            flight.SubmitArrival(Author, ArrivalDetails.Create(null, Arrival.Ata, aircraft, Arrival.AircraftTailNumber, Author, null).Value, AuthorUserId, Now).IsSuccess.ShouldBeTrue();
            var service = Service with { Performers = [new(Guid.NewGuid(), Author.StaffMemberId, Now, Now.AddMinutes(20)), new(Guid.NewGuid(), Guid.NewGuid(), Now)] };
            var serviceId = Guid.NewGuid();
            flight.SaveService(serviceId, new(Reader.ServiceId, "Service"), service.CustomerReferenceNumber, TimeWindow.Create(Now, null).Value, service.Notes,
                service.Performers.Select(item => new FlightServicePerformerInput(new(item.StaffMemberId, "Employee", "E"), TimeWindow.Create(item.StartUtc, item.EndUtc).Value, item.Id)).ToArray(), AuthorUserId, Now).IsSuccess.ShouldBeTrue();
            Guid? taskId = null; SaveFlightTaskRequest? task = null;
            if (withTask)
            {
                var toolId = Guid.NewGuid(); var closedToolId = Guid.NewGuid(); taskId = Guid.NewGuid();
                task = Task with { Performers = [new(Guid.NewGuid(), Author.StaffMemberId, Now)], Tools = [new(Guid.NewGuid(), toolId, StartUtc: Now),
                    new(Guid.NewGuid(), closedToolId, StartUtc: Now, EndUtc: Now.AddMinutes(10))] };
                flight.SaveTask(taskId.Value, (FlightTaskType)task.TaskType, null, null, TimeWindow.Create(Now, null).Value, task.Notes,
                    [new(Author, TimeWindow.Create(Now, null).Value, null, task.Performers[0].Id)],
                    task.Tools.Select(item => new FlightTaskToolInput(new(item.ResourceId, "Duration tool", MasterData.Contracts.Resources.ResourceCalculationType.Duration),
                        ResourceUsage.Create(MasterData.Contracts.Resources.ResourceCalculationType.Duration, null, item.StartUtc, item.EndUtc).Value, null, item.Id)).ToArray(),
                    [], [], AuthorUserId, Now).IsSuccess.ShouldBeTrue();
            }
            await PersistAsync(flight); return new(flight.Id, serviceId, service, taskId, task);
        }
        public async Task<Flight> ReadAsync(Guid id) { Db.ChangeTracker.Clear(); return await Db.Flights.Include(item => item.ServiceRecords).ThenInclude(item => item.Performers).SingleAsync(item => item.Id == id); }
        private async Task<byte[]> CurrentVersion(Guid id) => (await Db.Flights.SingleAsync(item => item.Id == id)).RowVersion;
        public async Task<Result<FlightServiceSavedDto>> SaveServiceAsync(Guid flight, Guid record, SaveFlightServiceRequest input) =>
            await new SaveFlightServiceCommandHandler(Writes, Scope, new(Reader), new Clock(), NoopMobileSyncBroadcaster.Instance,
                    new Storage(), NoopFlightWorkOrderEmailQueue.Instance)
                .Handle(new(flight, record, input, await CurrentVersion(flight)), CancellationToken.None);
        public async Task<Result<FlightDetailDto>> BatchAsync(Guid id, SaveFlightOperationsBatchRequest input) =>
            await new SaveFlightOperationsBatchCommandHandler(Writes, Scope, new(Reader), Reader, new Clock(), NoopMobileSyncBroadcaster.Instance,
                    new Storage(), NoopFlightWorkOrderEmailQueue.Instance)
                .Handle(new(id, input, await CurrentVersion(id)), CancellationToken.None);
        public Task<Result<FlightDetailDto>> DetailAsync(Guid id) => new GetMobileFlightByIdQueryHandler(Db, Scope, Reader, new User(Actor.UserId)).Handle(new(id), CancellationToken.None);
        public ValueTask DisposeAsync() => Db.DisposeAsync();
    }
    private sealed class Scope(MobileFlightScopeContext actor) : IMobileFlightScope { public Task<Result<MobileFlightScopeContext>> ResolveAsync(CancellationToken ct) => Task.FromResult(Result.Success(actor)); }
    private sealed class DeniedScope : IMobileFlightScope { public Task<Result<MobileFlightScopeContext>> ResolveAsync(CancellationToken ct) => Task.FromResult(Result.Failure<MobileFlightScopeContext>(Error.Forbidden("Station is inactive.", "Operations.Scope.StationInactive"))); }
    private sealed class Clock : TimeProvider { public override DateTimeOffset GetUtcNow() => Now; }
    private sealed class User(Guid id) : IUserContext
    {
        public bool IsAuthenticated => true;
        public Guid? UserId => id;
        public UserType? UserType => BuildingBlocks.Contracts.Authorization.UserType.StationStaff;
        public Guid? ExternalReferenceId => null;
        public bool HasPermission(string permission) => permission == OperationsPermissions.Flights.Operate;
    }
    private sealed class Storage : IFileStorage { public Task<StoredFile> SaveAsync(string a, string b, string c, Stream d, CancellationToken ct = default) => throw new NotSupportedException(); public Task<Stream?> OpenAsync(string key, CancellationToken ct = default) => Task.FromResult<Stream?>(null); public Task DeleteAsync(string key, CancellationToken ct = default) => Task.CompletedTask; }
    private sealed class WriteBoundary(OperationsDbContext db) : IOperationsDbContext
    {
        public int SaveCalls { get; private set; }
        public DbSet<Flight> Flights => db.Flights; public DbSet<FlightShare> FlightShares => db.FlightShares; public DbSet<FlightUserActivity> FlightUserActivities => db.FlightUserActivities;
        public DbSet<OutboxMessage> OutboxMessages => db.OutboxMessages; public DbSet<InboxMessage> InboxMessages => db.InboxMessages;
        public Task<Microsoft.EntityFrameworkCore.Storage.IDbContextTransaction?> BeginFlightArrivalWriteAsync(
            Guid stationId, Guid customerId, CancellationToken cancellationToken) =>
            db.BeginFlightArrivalWriteAsync(stationId, customerId, cancellationToken);
        public Task<bool> IsFlightIdReservedAsync(Guid flightId, CancellationToken cancellationToken) =>
            db.IsFlightIdReservedAsync(flightId, cancellationToken);
        public void RemoveFlight(Flight flight) => db.RemoveFlight(flight);
        public void SuppressFlightEditTrackingForSave(Flight flight) => db.SuppressFlightEditTrackingForSave(flight);
        public void SetOriginalRowVersion<TEntity>(TEntity entity, byte[] version) where TEntity : class => db.SetOriginalRowVersion(entity, version);
        public Task<int> SaveChangesAsync(CancellationToken ct = default) { SaveCalls++; return db.SaveChangesAsync(ct); }
    }
}
