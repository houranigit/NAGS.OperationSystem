using Operations.Contracts;
using System.Text.Json;
using MasterData.Contracts.Seeding;
using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Domain.Results;
using Microsoft.EntityFrameworkCore;
using Operations.Application.Abstractions;
using Operations.Application.Authorization;
using Operations.Application.Common;
using Operations.Application.Contracts;
using Operations.Application.Features.Flights;
using Operations.Domain.Flights;
using Operations.Domain.ValueObjects;
using Operations.Infrastructure.Persistence;
using Shouldly;

namespace Operations.Application.UnitTests;

public sealed class FlightServiceSaveTests
{
    private static readonly DateTimeOffset Now = new(2026, 11, 11, 12, 0, 0, TimeSpan.Zero);
    private static readonly byte[] InitialVersion = [1, 0, 0, 0, 0, 0, 0, 0];
    private static readonly byte[] Png = Convert.FromBase64String(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/l9sAAAAASUVORK5CYII=");

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Closing_with_an_open_employee_period_returns_field_errors_before_any_write_or_upload(bool existing)
    {
        await using var fixture = await Fixture.CreateAsync();
        var id = Guid.NewGuid();
        if (existing) (await fixture.SaveAsync(id)).IsSuccess.ShouldBeTrue();
        var writes = fixture.Writes.SaveCalls;
        var input = fixture.Input with
        {
            EndUtc = Now.AddMinutes(30), Attachments = [NewImage()],
            Performers = [fixture.ClosedPerformerInput.Performers.Single(),
                new(Guid.NewGuid(), fixture.Other.StaffMemberId, Now)]
        };

        var result = await fixture.SaveAsync(id, input);

        result.Error.Code.ShouldBe("Operations.FlightService.OpenPerformerPeriods");
        result.Error.Failures!.Keys.ShouldContain("EndUtc");
        result.Error.Failures.Keys.ShouldContain("Performers[1].EndUtc");
        result.Error.Failures.Keys.ShouldNotContain("Performers[0].EndUtc");
        fixture.Writes.SaveCalls.ShouldBe(writes);
        fixture.Storage.SaveCalls.ShouldBe(0);
        var records = (await fixture.ReadAsync()).Services;
        records.Count.ShouldBe(existing ? 1 : 0);
        if (existing) records.Single().Window.ToUtc.ShouldBeNull();
    }

    [Fact]
    public async Task Another_users_end_locks_selection_and_delete_without_locking_creator_core_corrections()
    {
        await using var fixture = await Fixture.CreateAsync(assigned: false);
        var id = Guid.NewGuid();
        var input = fixture.ClosedPerformerInput;
        (await fixture.SaveAsync(id, input)).IsSuccess.ShouldBeTrue();
        input = input with { EndUtc = Now.AddMinutes(30) };
        (await fixture.SaveAsync(id, input, fixture.Other)).IsSuccess.ShouldBeTrue();
        var correction = await fixture.SaveAsync(id, input with { Notes = "Creator's correction preserves contributors" });
        correction.IsSuccess.ShouldBeTrue();
        correction.Value.Service.CanEdit.ShouldBeTrue();
        correction.Value.Service.CanChangeService.ShouldBeFalse();
        correction.Value.Service.CanDelete.ShouldBeFalse();
        var nextServiceId = Guid.NewGuid();
        fixture.Reader.AllowedServicesOverride = new HashSet<Guid> { input.ServiceId, nextServiceId };
        var writes = fixture.Writes.SaveCalls;

        var change = await fixture.SaveAsync(id, input with { ServiceId = nextServiceId });
        var deletion = await fixture.DeleteAsync(id);

        change.Error.Code.ShouldBe("Operations.FlightService.SelectionReadOnly");
        deletion.Error.Code.ShouldBe("Operations.FlightService.DeleteReadOnly");
        fixture.Writes.SaveCalls.ShouldBe(writes);
        var retained = (await fixture.ReadAsync()).Services.ShouldHaveSingleItem();
        retained.Service.ServiceId.ShouldBe(input.ServiceId);
        retained.Notes.ShouldBe("Creator's correction preserves contributors");
        retained.HasOtherUserEnd.ShouldBeTrue();
        retained.UpdatedByUserId.ShouldBe(fixture.Owner.UserId); // Last-editor audit is not contribution ownership.
    }

    [Fact]
    public async Task Own_only_contributions_allow_selection_changes_and_delete()
    {
        await using var fixture = await Fixture.CreateAsync();
        var id = Guid.NewGuid();
        var input = fixture.ClosedPerformerInput with { EndUtc = Now.AddMinutes(30), Attachments = [NewImage()] };
        var created = await fixture.SaveAsync(id, input);
        created.IsSuccess.ShouldBeTrue();
        created.Value.Service.CanChangeService.ShouldBeTrue();
        created.Value.Service.CanDelete.ShouldBeTrue();
        var nextServiceId = Guid.NewGuid();
        fixture.Reader.AllowedServicesOverride = new HashSet<Guid> { input.ServiceId, nextServiceId };

        var changed = await fixture.SaveAsync(id, input with { ServiceId = nextServiceId, Attachments = null });

        changed.IsSuccess.ShouldBeTrue();
        changed.Value.Service.ServiceId.ShouldBe(nextServiceId);
        changed.Value.Service.CanDelete.ShouldBeTrue();
        (await fixture.DeleteAsync(id)).IsSuccess.ShouldBeTrue();
        fixture.Storage.Files.ShouldBeEmpty();
    }

    [Fact]
    public async Task Exact_retry_acknowledges_legacy_closed_work_with_open_staff_before_applying_the_new_rule()
    {
        await using var fixture = await Fixture.CreateAsync();
        var id = Guid.NewGuid();
        (await fixture.SaveAsync(id)).IsSuccess.ShouldBeTrue();
        var flight = await fixture.ReadAsync();
        var service = flight.Services.Single();
        var closed = TimeWindow.Create(fixture.Input.StartUtc, Now.AddMinutes(30)).Value;
        typeof(FlightService).GetProperty(nameof(FlightService.Window))!.SetValue(service, closed);
        typeof(FlightService).GetProperty(nameof(FlightService.EndedByUserId))!.SetValue(service, fixture.Owner.UserId);
        await fixture.Db.SaveChangesAsync();
        fixture.Db.ChangeTracker.Clear();
        await fixture.ChangeVersionAsync();
        var input = fixture.Input with { EndUtc = closed.ToUtc };
        var writes = fixture.Writes.SaveCalls;

        var acknowledged = await fixture.SaveAsync(id, input, version: InitialVersion);
        var changed = await fixture.SaveAsync(id, input with { Notes = "A new invalid correction" });

        acknowledged.IsSuccess.ShouldBeTrue();
        acknowledged.Value.Service.Performers.Single().EndUtc.ShouldBeNull();
        changed.Error.Code.ShouldBe("Operations.FlightService.OpenPerformerPeriods");
        fixture.Writes.SaveCalls.ShouldBe(writes);
    }

    [Fact]
    public async Task Legacy_end_without_known_attribution_keeps_existing_delete_protection()
    {
        await using var fixture = await Fixture.CreateAsync(assigned: false);
        var id = Guid.NewGuid();
        (await fixture.SaveAsync(id, fixture.ClosedPerformerInput with { EndUtc = Now.AddMinutes(30) }))
            .IsSuccess.ShouldBeTrue();
        var flight = await fixture.ReadAsync();
        var record = flight.Services.Single();
        typeof(FlightService).GetProperty(nameof(FlightService.EndedByUserId))!.SetValue(record, null);
        await fixture.Db.SaveChangesAsync();
        fixture.Db.ChangeTracker.Clear();

        FlightServiceDto.Map(record, fixture.Owner.UserId, true).CanDelete.ShouldBeFalse();
        (await fixture.DeleteAsync(id)).Error.Code.ShouldBe("Operations.FlightService.DeleteReadOnly");
        (await fixture.ReadAsync()).Services.ShouldHaveSingleItem().Id.ShouldBe(id);
    }

    [Fact]
    public async Task Save_preserves_client_ids_and_distinct_ids_allow_repeated_catalog_services()
    {
        await using var fixture = await Fixture.CreateAsync();
        var firstId = Guid.NewGuid();
        var secondId = Guid.NewGuid();

        var first = await fixture.SaveAsync(firstId, fixture.Input with { EndUtc = Now,
            Performers = [fixture.Input.Performers.Single() with { EndUtc = Now }] });
        var second = await fixture.SaveAsync(secondId, fixture.Input with
        {
            StartUtc = Now,
            Performers = [fixture.Input.Performers.Single() with { Id = Guid.NewGuid(), StartUtc = Now }]
        });

        first.IsSuccess.ShouldBeTrue();
        second.IsSuccess.ShouldBeTrue();
        first.Value.Service.Id.ShouldBe(firstId);
        second.Value.Service.Id.ShouldBe(secondId);
        first.Value.Service.Performers.ShouldHaveSingleItem().Id.ShouldBe(fixture.Input.Performers.Single().Id);
        var flight = await fixture.ReadAsync();
        flight.Services.Count.ShouldBe(2);
        flight.Services.ShouldAllBe(service => service.Service.ServiceId == fixture.Input.ServiceId);
    }

    [Fact]
    public async Task Noncreator_may_set_the_end_of_open_work_without_changing_its_creator_or_core()
    {
        await using var fixture = await Fixture.CreateAsync(assigned: false);
        var id = Guid.NewGuid();
        (await fixture.SaveAsync(id, fixture.ClosedPerformerInput)).IsSuccess.ShouldBeTrue();
        var end = Now.AddMinutes(30);

        var result = await fixture.SaveAsync(id, fixture.ClosedPerformerInput with { EndUtc = end }, fixture.Other);

        result.IsSuccess.ShouldBeTrue();
        result.Value.Service.CreatedByUserId.ShouldBe(fixture.Owner.UserId);
        result.Value.Service.EndedByUserId.ShouldBe(fixture.Other.UserId);
        result.Value.Service.EndUtc.ShouldBe(end);
        result.Value.Service.Notes.ShouldBe(fixture.ClosedPerformerInput.Notes);
        result.Value.Service.CanEdit.ShouldBeFalse();
        result.Value.Service.CanSetEnd.ShouldBeFalse();
    }

    [Theory]
    [InlineData("notes")]
    [InlineData("performer")]
    [InlineData("media")]
    public async Task Noncreator_cannot_mix_a_core_performer_or_media_change_with_closing_work(string change)
    {
        await using var fixture = await Fixture.CreateAsync(assigned: false);
        var id = Guid.NewGuid();
        (await fixture.SaveAsync(id, fixture.ClosedPerformerInput)).IsSuccess.ShouldBeTrue();
        var input = fixture.ClosedPerformerInput with { EndUtc = Now.AddMinutes(30) };
        input = change switch
        {
            "notes" => input with { Notes = "Unauthorized correction" },
            "performer" => input with { Performers = [input.Performers.Single() with { StartUtc = Now }] },
            _ => input with { Attachments = [NewImage()] }
        };
        var writes = fixture.Writes.SaveCalls;

        var result = await fixture.SaveAsync(id, input, fixture.Other);

        result.IsFailure.ShouldBeTrue();
        fixture.Writes.SaveCalls.ShouldBe(writes);
        fixture.Storage.Files.ShouldBeEmpty();
        var service = (await fixture.ReadAsync()).Services.ShouldHaveSingleItem();
        service.Window.ToUtc.ShouldBeNull();
        service.Notes.ShouldBe(fixture.ClosedPerformerInput.Notes);
        service.Performers.ShouldHaveSingleItem().Window.FromUtc.ShouldBe(fixture.ClosedPerformerInput.Performers.Single().StartUtc);
        service.Attachments.ShouldBeEmpty();
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Creator_cannot_change_or_clear_another_users_recorded_end(bool clear)
    {
        await using var fixture = await Fixture.CreateAsync(assigned: false);
        var id = Guid.NewGuid();
        var end = Now.AddMinutes(30);
        (await fixture.SaveAsync(id, fixture.ClosedPerformerInput)).IsSuccess.ShouldBeTrue();
        (await fixture.SaveAsync(id, fixture.ClosedPerformerInput with { EndUtc = end }, fixture.Other)).IsSuccess.ShouldBeTrue();
        var writes = fixture.Writes.SaveCalls;

        var result = await fixture.SaveAsync(id, fixture.ClosedPerformerInput with { EndUtc = clear ? null : end.AddMinutes(5) });

        result.IsFailure.ShouldBeTrue();
        fixture.Writes.SaveCalls.ShouldBe(writes);
        var service = (await fixture.ReadAsync()).Services.ShouldHaveSingleItem();
        service.Window.ToUtc.ShouldBe(end);
        service.EndedByUserId.ShouldBe(fixture.Other.UserId);
    }

    [Fact]
    public async Task Creator_can_correct_core_fields_while_preserving_another_users_end()
    {
        await using var fixture = await Fixture.CreateAsync();
        var id = Guid.NewGuid();
        var end = Now.AddMinutes(30);
        (await fixture.SaveAsync(id, fixture.ClosedPerformerInput)).IsSuccess.ShouldBeTrue();
        (await fixture.SaveAsync(id, fixture.ClosedPerformerInput with { EndUtc = end }, fixture.Other)).IsSuccess.ShouldBeTrue();

        var result = await fixture.SaveAsync(id, fixture.ClosedPerformerInput with
        {
            EndUtc = end, Notes = "Corrected service notes", CustomerReferenceNumber = "REF-CORRECTED"
        });

        result.IsSuccess.ShouldBeTrue();
        result.Value.Service.Notes.ShouldBe("Corrected service notes");
        result.Value.Service.CustomerReferenceNumber.ShouldBe("REF-CORRECTED");
        result.Value.Service.EndUtc.ShouldBe(end);
        result.Value.Service.EndedByUserId.ShouldBe(fixture.Other.UserId);
        result.Value.Service.CreatedByUserId.ShouldBe(fixture.Owner.UserId);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Recorded_closer_can_correct_or_clear_the_end_without_owning_the_core(bool clear)
    {
        await using var fixture = await Fixture.CreateAsync();
        var id = Guid.NewGuid();
        var end = Now.AddMinutes(30);
        (await fixture.SaveAsync(id, fixture.ClosedPerformerInput)).IsSuccess.ShouldBeTrue();
        (await fixture.SaveAsync(id, fixture.ClosedPerformerInput with { EndUtc = end }, fixture.Other)).IsSuccess.ShouldBeTrue();
        DateTimeOffset? corrected = clear ? null : end.AddMinutes(5);

        var result = await fixture.SaveAsync(id, fixture.ClosedPerformerInput with { EndUtc = corrected }, fixture.Other);

        result.IsSuccess.ShouldBeTrue();
        result.Value.Service.EndUtc.ShouldBe(corrected);
        result.Value.Service.EndedByUserId.ShouldBe(clear ? null : fixture.Other.UserId);
        result.Value.Service.CreatedByUserId.ShouldBe(fixture.Owner.UserId);
        result.Value.Service.Notes.ShouldBe(fixture.ClosedPerformerInput.Notes);
    }

    [Fact]
    public async Task Creator_cannot_delete_work_closed_by_someone_else()
    {
        await using var fixture = await Fixture.CreateAsync(assigned: false);
        var id = Guid.NewGuid();
        (await fixture.SaveAsync(id, fixture.ClosedPerformerInput)).IsSuccess.ShouldBeTrue();
        (await fixture.SaveAsync(id, fixture.ClosedPerformerInput with { EndUtc = Now.AddMinutes(30) }, fixture.Other))
            .IsSuccess.ShouldBeTrue();

        var result = await fixture.DeleteAsync(id);

        result.IsFailure.ShouldBeTrue();
        (await fixture.ReadAsync()).Services.ShouldHaveSingleItem().Id.ShouldBe(id);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Creator_can_delete_open_work_or_work_they_closed(bool closed)
    {
        await using var fixture = await Fixture.CreateAsync();
        var id = Guid.NewGuid();
        var input = fixture.Input with { EndUtc = closed ? Now.AddMinutes(30) : null,
            Performers = closed ? fixture.ClosedPerformerInput.Performers : fixture.Input.Performers };
        (await fixture.SaveAsync(id, input)).IsSuccess.ShouldBeTrue();

        var result = await fixture.DeleteAsync(id);

        result.IsSuccess.ShouldBeTrue();
        result.Value.Id.ShouldBe(id);
        (await fixture.ReadAsync()).Services.ShouldBeEmpty();
    }

    [Theory]
    [InlineData("none")]
    [InlineData("duplicate-id")]
    [InlineData("overlapping-staff")]
    public async Task Invalid_performer_collections_reject_the_whole_service_save_without_mutation(string invalid)
    {
        await using var fixture = await Fixture.CreateAsync();
        var id = Guid.NewGuid();
        (await fixture.SaveAsync(id)).IsSuccess.ShouldBeTrue();
        var original = fixture.Input.Performers.Single();
        IReadOnlyList<SaveFlightServicePerformerRequest> performers = invalid switch
        {
            "none" => [],
            "duplicate-id" => [original, original with { StaffMemberId = fixture.Other.StaffMemberId }],
            _ => [original, original with { Id = Guid.NewGuid() }]
        };
        var writes = fixture.Writes.SaveCalls;

        var result = await fixture.SaveAsync(id, fixture.Input with { Notes = "Must not leak", Performers = performers });

        result.IsFailure.ShouldBeTrue();
        fixture.Writes.SaveCalls.ShouldBe(writes);
        var service = (await fixture.ReadAsync()).Services.ShouldHaveSingleItem();
        service.Notes.ShouldBe(fixture.Input.Notes);
        service.Performers.ShouldHaveSingleItem().Id.ShouldBe(original.Id);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Repeated_employee_can_work_on_different_days_and_overlapping_corrections_do_not_publish(bool combined)
    {
        await using var f = await Fixture.CreateAsync();
        var id = Guid.NewGuid(); var first = f.Input.Performers.Single() with { EndUtc = Now.AddHours(2) };
        var next = new SaveFlightServicePerformerRequest(Guid.NewGuid(), first.StaffMemberId,
            Now.AddDays(1), Now.AddDays(1).AddHours(4));
        var input = f.Input with { EndUtc = Now.AddDays(2), Performers = [first, next] };
        if (combined) (await f.BatchAsync(new(ServiceChanges: [new(id, input)]))).IsSuccess.ShouldBeTrue();
        else (await f.SaveAsync(id, input)).IsSuccess.ShouldBeTrue();

        var saved = (await f.ReadAsync()).Services.ShouldHaveSingleItem();
        saved.Performers.Select(item => item.Id).Order().ShouldBe(input.Performers.Select(item => item.Id).Order());
        saved.Performers.Select(item => item.Employee.StaffMemberId).Distinct().ShouldHaveSingleItem().ShouldBe(first.StaffMemberId);
        var writes = f.Writes.SaveCalls;
        var invalid = input with { Notes = "Must not leak", Performers = [first, next with { StartUtc = Now }] };
        if (combined) (await f.BatchAsync(new(ServiceChanges: [new(id, invalid)]))).Error.Code.ShouldBe("Operations.WorkOrder.EmployeeOverlappingPeriods");
        else (await f.SaveAsync(id, invalid)).Error.Code.ShouldBe("Operations.WorkOrder.EmployeeOverlappingPeriods");
        f.Writes.SaveCalls.ShouldBe(writes);
        var unchanged = (await f.ReadAsync()).Services.ShouldHaveSingleItem();
        unchanged.Notes.ShouldBe(input.Notes);
        unchanged.Performers.Single(item => item.Id == next.Id).Window.FromUtc.ShouldBe(next.StartUtc);
    }

    [Fact]
    public async Task Exact_retry_with_old_version_and_same_media_does_not_add_a_second_blob_or_write()
    {
        await using var fixture = await Fixture.CreateAsync();
        var id = Guid.NewGuid();
        var input = fixture.Input with { Attachments = [NewImage()] };
        var saved = await fixture.SaveAsync(id, input, version: InitialVersion);
        saved.IsSuccess.ShouldBeTrue();
        await fixture.ChangeVersionAsync();
        var writes = fixture.Writes.SaveCalls;

        var retry = await fixture.SaveAsync(id, input, version: InitialVersion);

        retry.IsSuccess.ShouldBeTrue();
        retry.Value.Service.Id.ShouldBe(id);
        retry.Value.Service.Attachments.ShouldHaveSingleItem().Id.ShouldBe(input.Attachments!.Single().Id);
        fixture.Writes.SaveCalls.ShouldBe(writes);
        fixture.Storage.SaveCalls.ShouldBe(1);
        fixture.Storage.Files.ShouldHaveSingleItem();
    }

    [Fact]
    public async Task Changed_payload_with_old_version_returns_conflict_before_uploading_or_mutating()
    {
        await using var fixture = await Fixture.CreateAsync();
        var id = Guid.NewGuid();
        (await fixture.SaveAsync(id)).IsSuccess.ShouldBeTrue();
        await fixture.ChangeVersionAsync();
        var writes = fixture.Writes.SaveCalls;

        var result = await fixture.SaveAsync(id, fixture.Input with { Notes = "Stale correction", Attachments = [NewImage()] },
            version: InitialVersion);

        result.Error.Code.ShouldBe("General.ConcurrencyConflict");
        fixture.Writes.SaveCalls.ShouldBe(writes);
        fixture.Storage.Files.ShouldBeEmpty();
        (await fixture.ReadAsync()).Services.ShouldHaveSingleItem().Notes.ShouldBe(fixture.Input.Notes);
    }

    [Fact]
    public async Task Null_attachments_preserve_existing_media_and_empty_attachments_remove_it()
    {
        await using var fixture = await Fixture.CreateAsync();
        var id = Guid.NewGuid();
        var attachment = NewImage();
        (await fixture.SaveAsync(id, fixture.Input with { Attachments = [attachment] })).IsSuccess.ShouldBeTrue();

        var preserved = await fixture.SaveAsync(id, fixture.Input with { Notes = "Core correction", Attachments = null });

        preserved.IsSuccess.ShouldBeTrue();
        preserved.Value.Service.Attachments.ShouldHaveSingleItem().Id.ShouldBe(attachment.Id);
        fixture.Storage.Files.ShouldHaveSingleItem();

        var removed = await fixture.SaveAsync(id, fixture.Input with { Notes = "Core correction", Attachments = [] });

        removed.IsSuccess.ShouldBeTrue();
        removed.Value.Service.Attachments.ShouldBeEmpty();
        fixture.Storage.Files.ShouldBeEmpty();
    }

    [Fact]
    public async Task Existing_attachment_identity_cannot_be_reused_for_replacement_bytes()
    {
        await using var fixture = await Fixture.CreateAsync();
        var id = Guid.NewGuid();
        var attachment = NewImage();
        (await fixture.SaveAsync(id, fixture.Input with { Attachments = [attachment] })).IsSuccess.ShouldBeTrue();
        var replacement = attachment with { Content = [.. Png, 0x01] };
        var writes = fixture.Writes.SaveCalls;

        var result = await fixture.SaveAsync(id, fixture.Input with { Attachments = [replacement] });

        result.IsFailure.ShouldBeTrue();
        fixture.Writes.SaveCalls.ShouldBe(writes);
        fixture.Storage.SaveCalls.ShouldBe(1);
        fixture.Storage.Files.ShouldHaveSingleItem().Value.ShouldBe(Png);
        (await fixture.ReadAsync()).Services.ShouldHaveSingleItem().Attachments.ShouldHaveSingleItem().Id.ShouldBe(attachment.Id);
    }

    [Fact]
    public async Task Mime_case_normalization_retains_an_existing_attachment_for_exact_acknowledgment_and_core_correction()
    {
        await using var fixture = await Fixture.CreateAsync();
        var id = Guid.NewGuid();
        var attachment = NewImage() with { ContentType = "IMAGE/PNG" };
        (await fixture.SaveAsync(id, fixture.Input with { Attachments = [attachment] })).IsSuccess.ShouldBeTrue();
        var storageKey = fixture.Storage.Files.Keys.Single();
        var retained = attachment with { ContentType = "image/png", Content = null };
        var sameInput = fixture.Input with { Attachments = [retained] };
        var writes = fixture.Writes.SaveCalls;

        var acknowledgment = await fixture.SaveAsync(id, sameInput);

        acknowledgment.IsSuccess.ShouldBeTrue();
        acknowledgment.Value.Service.Attachments.ShouldHaveSingleItem().Id.ShouldBe(attachment.Id);
        fixture.Writes.SaveCalls.ShouldBe(writes);
        fixture.Storage.SaveCalls.ShouldBe(1);

        var corrected = await fixture.SaveAsync(id, sameInput with { Notes = "Core correction with normalized media metadata" });

        corrected.IsSuccess.ShouldBeTrue();
        corrected.Value.Service.Notes.ShouldBe("Core correction with normalized media metadata");
        corrected.Value.Service.Attachments.ShouldHaveSingleItem().Id.ShouldBe(attachment.Id);
        fixture.Storage.SaveCalls.ShouldBe(1);
        fixture.Storage.Files.ShouldHaveSingleItem().Key.ShouldBe(storageKey);
        fixture.Storage.Files.Single().Value.ShouldBe(Png);
        fixture.Storage.DeleteTokens.ShouldBeEmpty();
    }

    [Fact]
    public async Task Unexpected_save_failure_cleans_unreferenced_new_bytes_and_keeps_the_original_error()
    {
        await using var fixture = await Fixture.CreateAsync();
        var failure = new InvalidOperationException("Injected service save failure");
        fixture.Writes.Save = _ => throw failure;

        var thrown = await Should.ThrowAsync<InvalidOperationException>(() => fixture.SaveAsync(Guid.NewGuid(),
            fixture.Input with { Attachments = [NewImage()] }));

        thrown.ShouldBeSameAs(failure);
        fixture.Storage.Files.ShouldBeEmpty();
        fixture.Storage.DeleteTokens.ShouldHaveSingleItem().CanBeCanceled.ShouldBeFalse();
    }

    [Fact]
    public async Task Ambiguous_commit_retains_referenced_media_and_exact_replay_acknowledges_the_saved_service()
    {
        await using var fixture = await Fixture.CreateAsync();
        var id = Guid.NewGuid();
        var input = fixture.Input with { Attachments = [NewImage()] };
        fixture.Writes.Save = async _ =>
        {
            await fixture.Db.SaveChangesAsync(CancellationToken.None);
            throw new InvalidOperationException("Injected lost service response after commit");
        };

        await Should.ThrowAsync<InvalidOperationException>(() => fixture.SaveAsync(id, input));

        fixture.Storage.Files.ShouldHaveSingleItem();
        fixture.Storage.DeleteTokens.ShouldBeEmpty();
        fixture.Db.ChangeTracker.Clear();
        fixture.Writes.Save = null;
        var retry = await fixture.SaveAsync(id, input, version: InitialVersion);

        retry.IsSuccess.ShouldBeTrue();
        retry.Value.Service.Id.ShouldBe(id);
        fixture.Storage.Files.ShouldHaveSingleItem();
        fixture.Storage.SaveCalls.ShouldBe(1);
        fixture.Writes.SaveCalls.ShouldBe(1);
    }

    [Fact]
    public async Task Concurrency_failure_releases_only_new_unreferenced_media_and_returns_conflict()
    {
        await using var fixture = await Fixture.CreateAsync();
        fixture.Writes.Save = _ => throw new DbUpdateConcurrencyException("Injected service race");

        var result = await fixture.SaveAsync(Guid.NewGuid(), fixture.Input with { Attachments = [NewImage()] });

        result.Error.Code.ShouldBe("General.ConcurrencyConflict");
        fixture.Storage.Files.ShouldBeEmpty();
    }

    [Fact]
    public async Task Ambiguous_delete_commit_releases_unreferenced_media_and_old_version_replay_acknowledges_without_another_write()
    {
        await using var fixture = await Fixture.CreateAsync();
        var id = Guid.NewGuid();
        (await fixture.SaveAsync(id, fixture.Input with { Attachments = [NewImage()] })).IsSuccess.ShouldBeTrue();
        var oldVersion = (await fixture.Db.Flights.SingleAsync(f => f.Id == fixture.FlightId)).RowVersion.ToArray();
        var failure = new InvalidOperationException("Injected lost delete response after commit");
        fixture.Writes.Save = async _ =>
        {
            await fixture.Db.SaveChangesAsync(CancellationToken.None);
            throw failure;
        };

        var thrown = await Should.ThrowAsync<InvalidOperationException>(() => fixture.DeleteAsync(id, version: oldVersion));

        thrown.ShouldBeSameAs(failure);
        fixture.Storage.Files.ShouldBeEmpty();
        fixture.Storage.DeleteTokens.ShouldHaveSingleItem().CanBeCanceled.ShouldBeFalse();
        fixture.Db.ChangeTracker.Clear();
        (await fixture.ReadAsync()).Services.ShouldBeEmpty();
        await fixture.ChangeVersionAsync(); // A later flight edit must not break the exact deletion acknowledgement.
        fixture.Writes.Save = null;
        var writes = fixture.Writes.SaveCalls;

        var replay = await fixture.DeleteAsync(id, version: oldVersion);

        replay.IsSuccess.ShouldBeTrue();
        replay.Value.Id.ShouldBe(id);
        replay.Value.RowVersion.ShouldNotBe(Convert.ToBase64String(oldVersion));
        fixture.Writes.SaveCalls.ShouldBe(writes);
        fixture.Storage.SaveCalls.ShouldBe(1);
        fixture.Storage.Files.ShouldBeEmpty();
        fixture.Storage.DeleteTokens.Count.ShouldBe(1);
    }

    [Fact]
    public async Task Delete_failure_before_commit_keeps_media_referenced_by_the_persisted_service()
    {
        await using var fixture = await Fixture.CreateAsync();
        var id = Guid.NewGuid();
        var attachment = NewImage();
        (await fixture.SaveAsync(id, fixture.Input with { Attachments = [attachment] })).IsSuccess.ShouldBeTrue();
        var failure = new InvalidOperationException("Injected delete failure before commit");
        fixture.Writes.Save = _ => throw failure;

        var thrown = await Should.ThrowAsync<InvalidOperationException>(() => fixture.DeleteAsync(id));

        thrown.ShouldBeSameAs(failure);
        fixture.Storage.Files.ShouldHaveSingleItem().Value.ShouldBe(Png);
        fixture.Storage.DeleteTokens.ShouldBeEmpty();
        var retained = (await fixture.ReadAsync()).Services.ShouldHaveSingleItem();
        retained.Id.ShouldBe(id);
        retained.Attachments.ShouldHaveSingleItem().Id.ShouldBe(attachment.Id);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Ambiguous_correction_commit_reclaims_removed_media_preserves_replacement_and_replays_without_extra_work(bool replacement)
    {
        await using var fixture = await Fixture.CreateAsync();
        var id = Guid.NewGuid();
        var original = NewImage();
        (await fixture.SaveAsync(id, fixture.Input with { Attachments = [original] })).IsSuccess.ShouldBeTrue();
        var originalKey = fixture.Storage.Files.Keys.Single();
        var oldVersion = (await fixture.Db.Flights.SingleAsync(f => f.Id == fixture.FlightId)).RowVersion.ToArray();
        var nextAttachment = NewImage() with { FileName = "replacement.png", Content = [.. Png, 0x01] };
        var correction = fixture.Input with
        {
            Notes = "Committed correction before response loss",
            Attachments = replacement ? [nextAttachment] : []
        };
        var failure = new InvalidOperationException("Injected lost correction response after commit");
        fixture.Writes.Save = async _ =>
        {
            await fixture.Db.SaveChangesAsync(CancellationToken.None);
            throw failure;
        };

        var thrown = await Should.ThrowAsync<InvalidOperationException>(() => fixture.SaveAsync(id, correction, version: oldVersion));

        thrown.ShouldBeSameAs(failure);
        fixture.Storage.Files.ContainsKey(originalKey).ShouldBeFalse();
        fixture.Storage.Files.Count.ShouldBe(replacement ? 1 : 0);
        var stored = (await fixture.ReadAsync()).Services.ShouldHaveSingleItem();
        stored.Notes.ShouldBe(correction.Notes);
        if (replacement)
        {
            stored.Attachments.ShouldHaveSingleItem().Id.ShouldBe(nextAttachment.Id);
            fixture.Storage.Files.ShouldHaveSingleItem().Value.ShouldBe(nextAttachment.Content);
        }
        else stored.Attachments.ShouldBeEmpty();
        fixture.Writes.Save = null;
        await fixture.ChangeVersionAsync();
        var writes = fixture.Writes.SaveCalls;
        var blobWrites = fixture.Storage.SaveCalls;

        var retry = await fixture.SaveAsync(id, correction, version: oldVersion);

        retry.IsSuccess.ShouldBeTrue();
        retry.Value.Service.Id.ShouldBe(id);
        retry.Value.Service.Attachments.Count.ShouldBe(replacement ? 1 : 0);
        if (replacement) retry.Value.Service.Attachments.Single().Id.ShouldBe(nextAttachment.Id);
        fixture.Writes.SaveCalls.ShouldBe(writes);
        fixture.Storage.SaveCalls.ShouldBe(blobWrites);
        fixture.Storage.Files.Count.ShouldBe(replacement ? 1 : 0);
    }

    [Fact]
    public async Task Active_catalog_service_outside_the_callers_manpower_allowlist_cannot_be_created()
    {
        await using var fixture = await Fixture.CreateAsync();
        var disallowedId = Guid.NewGuid();
        var catalog = await fixture.Reader.GetServicesAsync([disallowedId], CancellationToken.None);
        catalog.ShouldHaveSingleItem().IsActive.ShouldBeTrue();

        var result = await fixture.SaveAsync(Guid.NewGuid(), fixture.Input with
        {
            ServiceId = disallowedId, Attachments = [NewImage()]
        });

        result.Error.Code.ShouldBe("Operations.WorkOrder.ServiceNotAllowed");
        fixture.Writes.SaveCalls.ShouldBe(0);
        fixture.Storage.SaveCalls.ShouldBe(0);
        (await fixture.ReadAsync()).Services.ShouldBeEmpty();
    }

    [Fact]
    public async Task Revoked_manpower_allowance_blocks_end_only_changes_deletes_and_exact_replays()
    {
        await using var fixture = await Fixture.CreateAsync();
        var id = Guid.NewGuid();
        var original = fixture.Input with { Attachments = [NewImage()] };
        (await fixture.SaveAsync(id, original)).IsSuccess.ShouldBeTrue();
        var writes = fixture.Writes.SaveCalls;
        fixture.Reader.AllowedServicesOverride = new HashSet<Guid>();

        var endOnly = await fixture.SaveAsync(id, fixture.Input with { EndUtc = Now.AddMinutes(30) });
        var deletion = await fixture.DeleteAsync(id);
        var replay = await fixture.SaveAsync(id, original, version: InitialVersion);

        endOnly.Error.Code.ShouldBe("Operations.WorkOrder.ServiceNotAllowed");
        deletion.Error.Code.ShouldBe("Operations.WorkOrder.ServiceNotAllowed");
        replay.Error.Code.ShouldBe("Operations.WorkOrder.ServiceNotAllowed");
        fixture.Writes.SaveCalls.ShouldBe(writes);
        fixture.Storage.SaveCalls.ShouldBe(1);
        fixture.Storage.Files.ShouldHaveSingleItem();
        var unchanged = (await fixture.ReadAsync()).Services.ShouldHaveSingleItem();
        unchanged.Window.ToUtc.ShouldBeNull();
        unchanged.EndedByUserId.ShouldBeNull();
        unchanged.Attachments.ShouldHaveSingleItem();
    }

    [Theory]
    [InlineData(false, "Operations.Ref.StaffInactive")]
    [InlineData(true, "Operations.Ref.StaffStationMismatch")]
    public async Task Inactive_or_relocated_performer_selection_is_rejected_before_writes_or_uploads(bool relocated, string code)
    {
        await using var fixture = await Fixture.CreateAsync();
        var staff = fixture.Reader.StaffMembers[fixture.Other.StaffMemberId];
        fixture.Reader.StaffMembers[staff.Id] = relocated
            ? staff with { StationId = Guid.NewGuid() }
            : staff with { IsActive = false };
        var performer = fixture.Input.Performers.Single() with { StaffMemberId = staff.Id };

        var result = await fixture.SaveAsync(Guid.NewGuid(), fixture.Input with
        {
            Performers = [performer], Attachments = [NewImage()]
        });

        result.Error.Code.ShouldBe(code);
        fixture.Writes.SaveCalls.ShouldBe(0);
        fixture.Storage.SaveCalls.ShouldBe(0);
        (await fixture.ReadAsync()).Services.ShouldBeEmpty();
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task A_permitted_closer_preserves_unchanged_historical_performer_snapshots_after_deactivation_or_move(bool relocated)
    {
        await using var fixture = await Fixture.CreateAsync(assigned: false);
        var id = Guid.NewGuid();
        var saved = await fixture.SaveAsync(id, fixture.ClosedPerformerInput);
        saved.IsSuccess.ShouldBeTrue();
        var original = saved.Value.Service.Performers.Single();
        var staff = fixture.Reader.StaffMembers[original.StaffMemberId];
        fixture.Reader.StaffMembers[staff.Id] = relocated
            ? staff with { StationId = Guid.NewGuid(), FullName = "Moved employee" }
            : staff with { IsActive = false, FullName = "Inactive employee" };

        var result = await fixture.SaveAsync(id, fixture.ClosedPerformerInput with { EndUtc = Now.AddMinutes(30) }, fixture.Other);

        result.IsSuccess.ShouldBeTrue();
        result.Value.Service.CanEdit.ShouldBeFalse();
        result.Value.Service.EndedByUserId.ShouldBe(fixture.Other.UserId);
        result.Value.Service.Performers.ShouldHaveSingleItem().ShouldBe(original);
        var replacement = fixture.ClosedPerformerInput with { StartUtc = Now.AddMinutes(30),
            Performers = [fixture.ClosedPerformerInput.Performers.Single() with { Id = Guid.NewGuid(), StartUtc = Now.AddMinutes(30), EndUtc = null }] };
        var rejected = await fixture.SaveAsync(Guid.NewGuid(), replacement, fixture.Other);
        rejected.Error.Code.ShouldBe("Operations.Search.NewWorkReadOnly");
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task A_changed_service_after_departure_requires_its_own_service_and_staff_ends(bool serviceEndPresent)
    {
        await using var fixture = await Fixture.CreateAsync();
        await fixture.RecordDepartureAsync();
        var input = fixture.Input with { EndUtc = serviceEndPresent ? Now.AddMinutes(30) : null, Attachments = [NewImage()] };
        var result = await fixture.SaveAsync(Guid.NewGuid(), input);
        result.Error.Code.ShouldBe("Operations.FlightService.EndRequiredAfterDeparture");
        fixture.Writes.SaveCalls.ShouldBe(0);
        fixture.Storage.SaveCalls.ShouldBe(0);
        (await fixture.ReadAsync()).Services.ShouldBeEmpty();
    }

    [Fact]
    public async Task A_new_service_after_departure_can_save_when_its_service_and_staff_periods_are_closed()
    {
        await using var fixture = await Fixture.CreateAsync();
        await fixture.RecordDepartureAsync();
        var input = fixture.Input with { EndUtc = Now.AddMinutes(30),
            Performers = [fixture.Input.Performers.Single() with { EndUtc = Now.AddMinutes(20) }] };
        var result = await fixture.SaveAsync(Guid.NewGuid(), input);
        result.IsSuccess.ShouldBeTrue();
        result.Value.Service.EndUtc.ShouldBe(input.EndUtc);
        result.Value.Service.Performers.Single().EndUtc.ShouldBe(input.Performers.Single().EndUtc);
    }

    [Fact]
    public async Task Completing_one_service_after_departure_does_not_block_on_another_creators_legacy_open_work()
    {
        await using var fixture = await Fixture.CreateAsync();
        var repairedId = Guid.NewGuid();
        var otherId = Guid.NewGuid();
        var otherService = Guid.NewGuid();
        fixture.Reader.AllowedServicesOverride = new HashSet<Guid> { fixture.Input.ServiceId, otherService };
        var otherInput = fixture.Input with { ServiceId = otherService, Performers = [fixture.Input.Performers.Single() with { Id = Guid.NewGuid() }] };
        (await fixture.SaveAsync(repairedId)).IsSuccess.ShouldBeTrue();
        (await fixture.SaveAsync(otherId, otherInput, fixture.Other)).IsSuccess.ShouldBeTrue();
        await fixture.RecordDepartureAsync();
        var corrected = fixture.Input with { EndUtc = Now.AddMinutes(30), Notes = "Completed legacy work",
            Performers = [fixture.Input.Performers.Single() with { EndUtc = Now.AddMinutes(20) }] };

        var result = await fixture.SaveAsync(repairedId, corrected);

        result.IsSuccess.ShouldBeTrue();
        result.Value.ActiveWorkCount.ShouldBe(1);
        result.Value.CompletedWorkCount.ShouldBe(1);
        var other = (await fixture.ReadAsync()).Services.Single(service => service.Id == otherId);
        other.Window.ToUtc.ShouldBeNull();
        other.Performers.Single().Window.ToUtc.ShouldBeNull();
        await fixture.ChangeVersionAsync();
        var replay = await fixture.SaveAsync(otherId, otherInput, fixture.Other, InitialVersion);
        replay.IsSuccess.ShouldBeTrue(); // Acknowledgment precedes the mutable completion rule.
        var changedOpen = await fixture.SaveAsync(otherId, otherInput with { Notes = "New input still open" }, fixture.Other);
        changedOpen.Error.Code.ShouldBe("Operations.FlightService.EndRequiredAfterDeparture");
    }

    private static SaveFlightServiceAttachmentRequest NewImage() =>
        new(Guid.NewGuid(), (int)AttachmentKind.Image, "photo.png", "image/png", Png);

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Assigned_employee_fully_corrects_active_or_done_service_preserving_creator_and_notifying_once(bool done)
    {
        await using var f = await Fixture.CreateAsync();
        var id = Guid.NewGuid();
        var image = NewImage();
        var input = f.ClosedPerformerInput with { EndUtc = done ? Now.AddMinutes(30) : null, Attachments = [image] };
        var initial = await f.SaveAsync(id, input);
        initial.IsSuccess.ShouldBeTrue();
        (await f.Db.OutboxMessages.CountAsync()).ShouldBe(0);
        var nextService = Guid.NewGuid();
        f.Reader.AllowedServicesOverride = new HashSet<Guid> { input.ServiceId, nextService };
        var replacement = NewImage();
        var changed = input with { ServiceId = nextService, Notes = " Assigned correction ", CustomerReferenceNumber = "CORRECTED",
            Performers = [input.Performers.Single() with { StartUtc = Now }], Attachments = [replacement] };

        var corrected = await f.SaveAsync(id, changed, f.Other);

        corrected.IsSuccess.ShouldBeTrue();
        var dto = corrected.Value.Service;
        dto.Id.ShouldBe(id); dto.CreatedByUserId.ShouldBe(f.Owner.UserId); dto.CreatedAtUtc.ShouldBe(initial.Value.Service.CreatedAtUtc);
        dto.CreatedByDisplayName.ShouldBe("Original creator account"); dto.UpdatedByUserId.ShouldBe(f.Other.UserId);
        dto.CanEdit.ShouldBeTrue(); dto.CanSetEnd.ShouldBeTrue(); dto.CanChangeService.ShouldBeTrue(); dto.CanDelete.ShouldBeTrue();
        dto.EndedByUserId.ShouldBe(done ? f.Owner.UserId : null);
        dto.Performers.Single().Id.ShouldBe(input.Performers.Single().Id); dto.Notes.ShouldBe("Assigned correction");
        dto.Attachments.Single().Id.ShouldBe(replacement.Id); f.Storage.Files.ShouldHaveSingleItem();
        var envelope = await f.Db.OutboxMessages.SingleAsync();
        var notice = JsonSerializer.Deserialize<FlightSubmissionUpdated>(envelope.Content)!;
        notice.SubmissionKind.ShouldBe(FlightSubmissionKind.Service); notice.SubmissionId.ShouldBe(id);
        notice.SubmittedByUserId.ShouldBe(f.Owner.UserId); notice.SubmittedByStaffMemberId.ShouldBeNull();
        notice.UpdatedByDisplayName.ShouldBe("Assigned editor account");
        var saves = f.Writes.SaveCalls; var uploads = f.Storage.SaveCalls;
        await f.ChangeVersionAsync();
        f.Names.Values[f.Owner.UserId] = "Renamed creator account";
        (await f.SaveAsync(id, changed, f.Other, InitialVersion)).Value.Service.CreatedByDisplayName.ShouldBe("Renamed creator account");
        f.Writes.SaveCalls.ShouldBe(saves); f.Storage.SaveCalls.ShouldBe(uploads); (await f.Db.OutboxMessages.CountAsync()).ShouldBe(1);
        (await f.SaveAsync(id, changed with { Notes = "Stale" }, f.Other, InitialVersion)).Error.Code.ShouldBe("General.ConcurrencyConflict");
        var immutable = changed with { Attachments = [replacement with { FileName = "different.png" }] };
        (await f.SaveAsync(id, immutable, f.Other)).Error.Code.ShouldBe("Operations.FlightService.AttachmentImmutable");
        (await f.Db.OutboxMessages.CountAsync()).ShouldBe(1);
        var ended = changed with { EndUtc = Now.AddMinutes(35) };
        (await f.SaveAsync(id, ended, f.Other)).Value.Service.EndedByUserId.ShouldBe(f.Other.UserId);
        // The assigned creator may correct selection while retaining the other employee's End.
        var ownerEdit = await f.SaveAsync(id, ended with { ServiceId = input.ServiceId });
        ownerEdit.IsSuccess.ShouldBeTrue(); ownerEdit.Value.Service.EndedByUserId.ShouldBe(f.Other.UserId);
        ownerEdit.Value.Service.CanDelete.ShouldBeTrue(); (await f.Db.OutboxMessages.CountAsync()).ShouldBe(2);
        (await f.DeleteAsync(id, f.Other)).IsSuccess.ShouldBeTrue();
        (await f.Db.OutboxMessages.OrderBy(item => item.OccurredOnUtc).ToListAsync()).Count.ShouldBe(3);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Foreign_service_correction_commit_failure_or_lost_response_never_duplicates_its_event(bool committed)
    {
        await using var f = await Fixture.CreateAsync(); var id = Guid.NewGuid();
        (await f.SaveAsync(id)).IsSuccess.ShouldBeTrue();
        var changed = f.Input with { Notes = "Assigned correction" };
        f.Writes.Save = committed ? async ct => { await f.Db.SaveChangesAsync(ct); throw new IOException("Response loss"); }
            : _ => throw new DbUpdateConcurrencyException("Stale write");
        if (committed) await Should.ThrowAsync<IOException>(() => f.SaveAsync(id, changed, f.Other));
        else (await f.SaveAsync(id, changed, f.Other)).Error.Code.ShouldBe("General.ConcurrencyConflict");
        f.Db.ChangeTracker.Clear();
        (await f.Db.OutboxMessages.CountAsync()).ShouldBe(committed ? 1 : 0);
        if (committed) (await f.SaveAsync(id, changed, f.Other, InitialVersion)).IsSuccess.ShouldBeTrue();
        (await f.Db.OutboxMessages.CountAsync()).ShouldBe(committed ? 1 : 0);
    }

    [Theory]
    [InlineData(false, false)]
    [InlineData(false, true)]
    [InlineData(true, false)]
    [InlineData(true, true)]
    public async Task Assigned_foreign_delete_active_or_done_notifies_creator_once_even_after_response_loss(bool done, bool responseLoss)
    {
        await using var f = await Fixture.CreateAsync(); var id = Guid.NewGuid();
        var input = f.ClosedPerformerInput with { EndUtc = done ? Now.AddMinutes(30) : null, Attachments = [NewImage()] };
        (await f.SaveAsync(id, input)).IsSuccess.ShouldBeTrue();
        if (responseLoss) f.Writes.Save = async ct => { await f.Db.SaveChangesAsync(ct); throw new IOException("Response loss"); };
        if (responseLoss) await Should.ThrowAsync<IOException>(() => f.DeleteAsync(id, f.Other));
        else (await f.DeleteAsync(id, f.Other)).IsSuccess.ShouldBeTrue();
        f.Db.ChangeTracker.Clear();
        var notice = JsonSerializer.Deserialize<FlightSubmissionUpdated>((await f.Db.OutboxMessages.SingleAsync()).Content)!;
        notice.Action.ShouldBe(FlightSubmissionAction.Deleted); notice.SubmittedByUserId.ShouldBe(f.Owner.UserId);
        notice.SubmissionId.ShouldBe(id); notice.SubmissionKind.ShouldBe(FlightSubmissionKind.Service);
        notice.UpdatedByDisplayName.ShouldBe("Assigned editor account");
        f.Storage.Files.ShouldBeEmpty();
        (await f.DeleteAsync(id, f.Other, InitialVersion)).IsSuccess.ShouldBeTrue();
        (await f.Db.OutboxMessages.CountAsync()).ShouldBe(1);
    }

    [Fact]
    public async Task Rejected_foreign_delete_preserves_record_media_and_has_no_notification()
    {
        await using var f = await Fixture.CreateAsync(); var id = Guid.NewGuid();
        (await f.SaveAsync(id, f.Input with { Attachments = [NewImage()] })).IsSuccess.ShouldBeTrue();
        await f.ChangeVersionAsync();
        (await f.DeleteAsync(id, f.Other, InitialVersion)).Error.Code.ShouldBe("General.ConcurrencyConflict");
        f.Writes.Save = _ => throw new DbUpdateConcurrencyException("Injected race");
        (await f.DeleteAsync(id, f.Other)).Error.Code.ShouldBe("General.ConcurrencyConflict");
        f.Db.ChangeTracker.Clear();
        (await f.Db.OutboxMessages.CountAsync()).ShouldBe(0); f.Storage.Files.ShouldHaveSingleItem();
        (await f.ReadAsync()).Services.ShouldHaveSingleItem().Id.ShouldBe(id);
    }

    [Fact]
    public async Task New_service_requires_arrival_without_publishing_work_or_media()
    {
        await using var f = await Fixture.CreateAsync(withArrival: false);
        var result = await f.SaveAsync(Guid.NewGuid(), f.Input with { Attachments = [NewImage()] });
        result.Error.Code.ShouldBe("Operations.Flight.ArrivalRequired");
        f.Writes.SaveCalls.ShouldBe(0); f.Storage.SaveCalls.ShouldBe(0);
        (await f.ReadAsync()).Services.ShouldBeEmpty();
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Repeated_known_service_rejects_overlap_including_ongoing_occurrences(bool closed)
    {
        await using var f = await Fixture.CreateAsync();
        var first = f.Input with { EndUtc = closed ? Now.AddMinutes(30) : null,
            Performers = [f.Input.Performers.Single() with { EndUtc = closed ? Now : null }] };
        (await f.SaveAsync(Guid.NewGuid(), first)).IsSuccess.ShouldBeTrue();
        var writes = f.Writes.SaveCalls;
        var next = f.Input with { StartUtc = Now, Performers = [new(Guid.NewGuid(), f.Owner.StaffMemberId, Now)] };
        (await f.SaveAsync(Guid.NewGuid(), next)).Error.Code.ShouldBe("Operations.FlightService.OverlappingPeriods");
        f.Writes.SaveCalls.ShouldBe(writes); (await f.ReadAsync()).Services.Count.ShouldBe(1);
    }

    [Fact]
    public async Task Unknown_services_require_distinct_nonoverlapping_periods_and_remarks()
    {
        await using var f = await Fixture.CreateAsync();
        f.Reader.AllowedServicesOverride = new HashSet<Guid> { WellKnownMasterDataIds.UnknownService };
        var input = f.Input with { ServiceId = WellKnownMasterDataIds.UnknownService, EndUtc = Now,
            Performers = [f.Input.Performers.Single() with { EndUtc = Now }] };
        (await f.SaveAsync(Guid.NewGuid(), input)).IsSuccess.ShouldBeTrue();
        (await f.SaveAsync(Guid.NewGuid(), input with { Performers = [input.Performers.Single() with { Id = Guid.NewGuid() }] }))
            .Error.Code.ShouldBe("Operations.FlightService.OverlappingPeriods");
        var adjacent = input with { StartUtc = Now, EndUtc = Now.AddMinutes(30),
            Performers = [new(Guid.NewGuid(), f.Owner.StaffMemberId, Now, Now.AddMinutes(30))] };
        (await f.SaveAsync(Guid.NewGuid(), adjacent with { Notes = null })).Error.Code.ShouldBe("Operations.WorkOrder.UnknownDescriptionRequired");
        (await f.SaveAsync(Guid.NewGuid(), adjacent)).IsSuccess.ShouldBeTrue();
        (await f.ReadAsync()).Services.Count.ShouldBe(2);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Repeated_identical_zero_duration_service_periods_are_rejected_without_a_write(bool combined)
    {
        await using var f = await Fixture.CreateAsync();
        var point = f.Input with { StartUtc = Now, EndUtc = Now,
            Performers = [new(Guid.NewGuid(), f.Owner.StaffMemberId, Now, Now)] };
        (await f.SaveAsync(Guid.NewGuid(), point)).IsSuccess.ShouldBeTrue();
        var writes = f.Writes.SaveCalls;
        var repeated = point with { Performers = [point.Performers.Single() with { Id = Guid.NewGuid() }] };
        if (combined) (await f.BatchAsync(new(ServiceChanges: [new(Guid.NewGuid(), repeated)])))
            .Error.Code.ShouldBe("Operations.FlightService.OverlappingPeriods");
        else (await f.SaveAsync(Guid.NewGuid(), repeated)).Error.Code.ShouldBe("Operations.FlightService.OverlappingPeriods");
        f.Writes.SaveCalls.ShouldBe(writes); (await f.ReadAsync()).Services.ShouldHaveSingleItem();
    }

    [Theory]
    [InlineData(0)]
    [InlineData(1)]
    public async Task Combined_task_save_preserves_repeated_employee_occurrences_and_rejects_period_conflicts(int type)
    {
        await using var f = await Fixture.CreateAsync(); var id = Guid.NewGuid();
        var first = new SaveFlightTaskPerformerRequest(Guid.NewGuid(), f.Owner.StaffMemberId, Now, Now.AddHours(2));
        var next = new SaveFlightTaskPerformerRequest(Guid.NewGuid(), f.Owner.StaffMemberId,
            Now.AddDays(1), Now.AddDays(1).AddHours(4));
        var input = new SaveFlightTaskRequest(type, null, Now, Now.AddDays(2), "TASK", null, [first, next], [], [], []);
        var saved = await f.BatchAsync(new(TaskChanges: [new(id, input)]));
        saved.IsSuccess.ShouldBeTrue();
        saved.Value.Tasks!.Single().Performers.Select(item => item.Id).Order().ShouldBe(input.Performers.Select(item => item.Id).Order());
        var writes = f.Writes.SaveCalls;
        var conflicting = input with { Performers = [first, next with { StartUtc = first.StartUtc }] };
        (await f.BatchAsync(new(TaskChanges: [new(id, conflicting)]))).Error.Code.ShouldBe("Operations.WorkOrder.EmployeeOverlappingPeriods");
        f.Writes.SaveCalls.ShouldBe(writes);
        f.Db.ChangeTracker.Clear();
        var retained = await f.Db.Flights.Include(item => item.TaskRecords).ThenInclude(item => item.Performers).SingleAsync();
        retained.Tasks.Single().Performers.Single(item => item.Id == next.Id).Window.FromUtc.ShouldBe(next.StartUtc);
    }

    [Fact]
    public async Task Combined_save_uses_final_periods_and_can_delete_a_conflicting_occurrence()
    {
        await using var f = await Fixture.CreateAsync();
        var oldId = Guid.NewGuid(); var newId = Guid.NewGuid();
        (await f.SaveAsync(oldId)).IsSuccess.ShouldBeTrue();
        var next = f.Input with { Performers = [f.Input.Performers.Single() with { Id = Guid.NewGuid() }] };
        var result = await f.BatchAsync(new(ServiceChanges: [new(newId, next), new(oldId, null)]));
        result.IsSuccess.ShouldBeTrue();
        (await f.ReadAsync()).Services.ShouldHaveSingleItem().Id.ShouldBe(newId);
    }

    [Fact]
    public async Task Combined_save_can_close_then_repeat_ongoing_service_regardless_of_change_order()
    {
        await using var f = await Fixture.CreateAsync();
        var firstId = Guid.NewGuid(); var nextId = Guid.NewGuid();
        (await f.SaveAsync(firstId)).IsSuccess.ShouldBeTrue();
        var closed = f.Input with { EndUtc = Now, Performers = [f.Input.Performers.Single() with { EndUtc = Now }] };
        var next = f.Input with { StartUtc = Now, Performers = [new(Guid.NewGuid(), f.Owner.StaffMemberId, Now)] };
        var result = await f.BatchAsync(new(ServiceChanges: [new(nextId, next), new(firstId, closed)]));
        result.IsSuccess.ShouldBeTrue(); (await f.ReadAsync()).Services.Count.ShouldBe(2);
    }

    [Fact]
    public async Task Combined_arrival_and_work_satisfy_prerequisite_and_normalize_frozen_lowercase_input()
    {
        await using var f = await Fixture.CreateAsync(withArrival: false);
        var aircraftId = Guid.NewGuid(); f.Reader.AircraftTypes[aircraftId] = new(aircraftId, "Boeing", "737", true);
        var input = new SaveFlightOperationsBatchRequest(
            Arrival: new(Now.AddHours(-1), aircraftId, " hz-ab1 ", " pkg-a ", null),
            ServiceChanges: [new(Guid.NewGuid(), f.Input with { CustomerReferenceNumber = " cust-a " })]);
        var result = await f.BatchAsync(input);
        result.IsSuccess.ShouldBeTrue();
        result.Value.ArrivalSubmissions!.Single().AircraftTailNumber.ShouldBe("HZ-AB1");
        result.Value.ArrivalSubmissions!.Single().CustomerWorkReferenceNumber.ShouldBe("PKG-A");
        result.Value.Services!.Single().CustomerReferenceNumber.ShouldBe("CUST-A");
        var writes = f.Writes.SaveCalls; await f.ChangeVersionAsync();
        (await f.BatchAsync(input, InitialVersion)).IsSuccess.ShouldBeTrue();
        f.Writes.SaveCalls.ShouldBe(writes);
    }

    [Fact]
    public async Task Rejected_combined_overlap_does_not_publish_arrival_work_files_or_outbox()
    {
        await using var f = await Fixture.CreateAsync(withArrival: false);
        var aircraftId = Guid.NewGuid(); f.Reader.AircraftTypes[aircraftId] = new(aircraftId, "Boeing", "737", true);
        var input = f.Input with { Attachments = [NewImage()] };
        var result = await f.BatchAsync(new(Arrival: new(Now.AddHours(-1), aircraftId, "HZ-A", null, null),
            ServiceChanges: [new(Guid.NewGuid(), input), new(Guid.NewGuid(), input with {
                Performers = [input.Performers.Single() with { Id = Guid.NewGuid() }], Attachments = null })]));
        result.Error.Code.ShouldBe("Operations.FlightService.OverlappingPeriods");
        f.Writes.SaveCalls.ShouldBe(0); f.Storage.SaveCalls.ShouldBe(0);
        f.Db.ChangeTracker.Clear();
        (await f.Db.Flights.Include(item => item.ArrivalSubmissions).SingleAsync()).ArrivalSubmissions.ShouldBeEmpty();
        (await f.ReadAsync()).Services.ShouldBeEmpty(); (await f.Db.OutboxMessages.CountAsync()).ShouldBe(0);
    }

    [Fact]
    public async Task Legacy_exact_replays_acknowledge_without_arrival_and_metadata_changes_must_satisfy_new_rules()
    {
        await using var f = await Fixture.CreateAsync(withArrival: false); var id = Guid.NewGuid();
        var input = f.Input with { CustomerReferenceNumber = "ref-old" };
        await f.SeedHistoricalServiceAsync(id, input);
        var historical = (await f.ReadAsync()).Services.Single();
        f.Db.Entry(historical).Property(item => item.CustomerReferenceNumber).CurrentValue = "ref-old";
        await f.Db.SaveChangesAsync(); await f.ChangeVersionAsync();
        (await f.SaveAsync(id, input, version: InitialVersion)).IsSuccess.ShouldBeTrue();
        (await f.BatchAsync(new(ServiceChanges: [new(id, input)]), InitialVersion)).IsSuccess.ShouldBeTrue();
        f.Writes.SaveCalls.ShouldBe(0);
        (await f.SaveAsync(id, input with { Notes = "New metadata" })).Error.Code.ShouldBe("Operations.Flight.ArrivalRequired");
    }

    [Fact]
    public async Task Untouched_historical_overlaps_do_not_block_unrelated_edits_but_changed_overlapping_work_is_rejected()
    {
        await using var f = await Fixture.CreateAsync(); var first = Guid.NewGuid(); var second = Guid.NewGuid();
        await f.SeedHistoricalServiceAsync(first, f.Input);
        await f.SeedHistoricalServiceAsync(second, f.Input with { Performers = [f.Input.Performers.Single() with { Id = Guid.NewGuid() }] });
        var otherService = Guid.NewGuid();
        f.Reader.AllowedServicesOverride = new HashSet<Guid> { f.Input.ServiceId, otherService };
        var unrelated = f.Input with { ServiceId = otherService, Performers = [f.Input.Performers.Single() with { Id = Guid.NewGuid() }] };
        (await f.BatchAsync(new(ServiceChanges: [new(Guid.NewGuid(), unrelated)]))).IsSuccess.ShouldBeTrue();
        (await f.SaveAsync(first, f.Input with { Notes = "Metadata correction" })).Error.Code.ShouldBe("Operations.FlightService.OverlappingPeriods");
        (await f.BatchAsync(new(ServiceChanges: [new(first, f.Input with { Notes = "Metadata correction" })])))
            .Error.Code.ShouldBe("Operations.FlightService.OverlappingPeriods");
    }

    [Fact]
    public async Task Zero_duration_service_periods_remain_valid_beside_ongoing_work()
    {
        await using var f = await Fixture.CreateAsync(); (await f.SaveAsync(Guid.NewGuid())).IsSuccess.ShouldBeTrue();
        var point = f.Input with { StartUtc = Now, EndUtc = Now, Performers = [new(Guid.NewGuid(), f.Owner.StaffMemberId, Now, Now)] };
        (await f.SaveAsync(Guid.NewGuid(), point)).IsSuccess.ShouldBeTrue();
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Existing_adhoc_unknown_customer_requires_remarks_when_saving_new_arrival(bool combined)
    {
        await using var f = await Fixture.CreateAsync(withArrival: false);
        var flight = await f.Db.Flights.SingleAsync();
        f.Db.Entry(flight.Customer).Property(item => item.CustomerId).CurrentValue = WellKnownMasterDataIds.UnknownCustomer;
        f.Db.Entry(flight.OperationType).Property(item => item.OperationTypeId).CurrentValue = WellKnownMasterDataIds.AdHocOperationType;
        await f.Db.SaveChangesAsync(); f.Db.ChangeTracker.Clear();
        var aircraftId = Guid.NewGuid(); f.Reader.AircraftTypes[aircraftId] = new(aircraftId, "Boeing", "737", true);
        var arrival = new SaveFlightArrivalRequest(Now.AddHours(-1), aircraftId, "HZ-A", null, null);
        if (combined)
        {
            (await f.BatchAsync(new(Arrival: arrival))).Error.Code.ShouldBe("Operations.ArrivalDetails.RemarksRequiredForUnknownCustomer");
            f.Writes.SaveCalls.ShouldBe(0);
            (await f.BatchAsync(new(Arrival: arrival with { Remarks = "Customer identified locally" }))).IsSuccess.ShouldBeTrue();
        }
        else
        {
            var handler = new SaveFlightArrivalCommandHandler(f.Writes,
                new Scope(new(f.Reader.StationId, f.Owner.StaffMemberId, f.Owner.UserId, Now)), new MasterDataResolver(f.Reader),
                new Clock(), NoopMobileSyncBroadcaster.Instance, NoopFlightWorkOrderEmailQueue.Instance, f.Names);
            (await handler.Handle(new(f.FlightId, arrival, InitialVersion), CancellationToken.None)).Error.Code
                .ShouldBe("Operations.ArrivalDetails.RemarksRequiredForUnknownCustomer");
            f.Writes.SaveCalls.ShouldBe(0);
            (await handler.Handle(new(f.FlightId, arrival with { Remarks = "Customer identified locally" }, InitialVersion), CancellationToken.None))
                .IsSuccess.ShouldBeTrue();
        }
    }

    private sealed record Actor(Guid StaffMemberId, Guid UserId);

    private sealed class Fixture : IAsyncDisposable
    {
        public required OperationsDbContext Db { get; init; }
        public required WriteBoundary Writes { get; init; }
        public required MemoryStorage Storage { get; init; }
        public required SchedulingMasterDataReader Reader { get; init; }
        public required WorkUserNames Names { get; init; }
        public required Guid FlightId { get; init; }
        public required Actor Owner { get; init; }
        public required Actor Other { get; init; }
        private bool RemoveCreatorAssignmentAfterFirstSave { get; set; }
        public required SaveFlightServiceRequest Input { get; init; }
        public SaveFlightServiceRequest ClosedPerformerInput => Input with
        {
            Performers = [Input.Performers.Single() with { EndUtc = Now.AddMinutes(20) }]
        };

        public async Task<Result<FlightServiceSavedDto>> SaveAsync(Guid recordId, SaveFlightServiceRequest? input = null,
            Actor? actor = null, byte[]? version = null)
        {
            var acting = actor ?? Owner;
            var current = version ?? (await Db.Flights.SingleAsync(f => f.Id == FlightId)).RowVersion;
            var handler = new SaveFlightServiceCommandHandler(Writes,
                new Scope(new(Reader.StationId, acting.StaffMemberId, acting.UserId, Now)),
                new MasterDataResolver(Reader), new Clock(), NoopMobileSyncBroadcaster.Instance, Storage, NoopFlightWorkOrderEmailQueue.Instance, Names);
            var result = await handler.Handle(new SaveFlightServiceCommand(FlightId, recordId, input ?? Input, current), CancellationToken.None);
            if (result.IsSuccess && RemoveCreatorAssignmentAfterFirstSave)
            {
                // Exercise retained own-record rights after a real scheduling assignment is removed.
                RemoveCreatorAssignmentAfterFirstSave = false;
                var flight = await Db.Flights.Include(item => item.AssignedEmployees).SingleAsync(item => item.Id == FlightId);
                flight.ReplaceAssignedEmployees([], Now).IsSuccess.ShouldBeTrue();
                await Db.SaveChangesAsync();
            }
            return result;
        }

        public async Task SeedHistoricalServiceAsync(Guid id, SaveFlightServiceRequest input)
        {
            var flight = await ReadAsync(); var employee = Reader.StaffMembers[Owner.StaffMemberId];
            flight.SaveService(id, new(input.ServiceId, "Planned service"), input.CustomerReferenceNumber,
                TimeWindow.Create(input.StartUtc, input.EndUtc).Value, input.Notes,
                input.Performers.Select(item => new FlightServicePerformerInput(
                    new(employee.Id, employee.FullName, employee.EmployeeId), TimeWindow.Create(item.StartUtc, item.EndUtc).Value, item.Id)).ToList(),
                Owner.UserId, Now).IsSuccess.ShouldBeTrue();
            await Db.SaveChangesAsync(); Db.ChangeTracker.Clear();
        }

        public async Task<Result<FlightDetailDto>> BatchAsync(SaveFlightOperationsBatchRequest input, byte[]? version = null)
        {
            var current = version ?? (await Db.Flights.SingleAsync(f => f.Id == FlightId)).RowVersion;
            return await new SaveFlightOperationsBatchCommandHandler(Writes,
                new Scope(new(Reader.StationId, Owner.StaffMemberId, Owner.UserId, Now)), new MasterDataResolver(Reader),
                Reader, new Clock(), NoopMobileSyncBroadcaster.Instance, Storage, NoopFlightWorkOrderEmailQueue.Instance, Names)
                .Handle(new(FlightId, input, current), CancellationToken.None);
        }

        public async Task<Result<FlightServiceRemovedDto>> DeleteAsync(Guid recordId, Actor? actor = null, byte[]? version = null)
        {
            var acting = actor ?? Owner;
            var current = version ?? (await Db.Flights.SingleAsync(f => f.Id == FlightId)).RowVersion;
            var handler = new DeleteFlightServiceCommandHandler(Writes,
                new Scope(new(Reader.StationId, acting.StaffMemberId, acting.UserId, Now)),
                new Clock(), NoopMobileSyncBroadcaster.Instance, Storage, new MasterDataResolver(Reader), NoopFlightWorkOrderEmailQueue.Instance, Names);
            return await handler.Handle(new DeleteFlightServiceCommand(FlightId, recordId, current), CancellationToken.None);
        }

        public async Task<Flight> ReadAsync()
        {
            Db.ChangeTracker.Clear();
            return await Db.Flights.Include(f => f.ServiceRecords).ThenInclude(s => s.Performers)
                .Include(f => f.ServiceRecords).ThenInclude(s => s.Attachments).SingleAsync(f => f.Id == FlightId);
        }

        public async Task RecordDepartureAsync()
        {
            var flight = await ReadAsync();
            var staff = Reader.StaffMembers[Owner.StaffMemberId];
            var employee = new StaffMemberSnapshot(staff.Id, staff.FullName, staff.EmployeeId);
            var signature = CustomerSignature.Create("signature.png", "seed/signature.png", "image/png", Png.Length, Now).Value;
            flight.SubmitDeparture(employee, DepartureDetails.Create(Now.AddHours(1), signature, employee, "Departure").Value,
                Owner.UserId, Now).IsSuccess.ShouldBeTrue();
            await Db.SaveChangesAsync();
            Db.ChangeTracker.Clear();
        }

        public async Task ChangeVersionAsync()
        {
            var flight = await Db.Flights.SingleAsync(f => f.Id == FlightId);
            Db.Entry(flight).Property(f => f.RowVersion).CurrentValue = [2, 0, 0, 0, 0, 0, 0, 0];
            await Db.SaveChangesAsync();
            Db.ChangeTracker.Clear();
        }

        public static async Task<Fixture> CreateAsync(bool assigned = true, bool withArrival = true)
        {
            var db = new OperationsDbContext(new DbContextOptionsBuilder<OperationsDbContext>()
                .UseInMemoryDatabase(Guid.NewGuid().ToString()).Options);
            var reader = new SchedulingMasterDataReader();
            var owner = new Actor(Guid.NewGuid(), Guid.NewGuid());
            var other = new Actor(Guid.NewGuid(), Guid.NewGuid());
            reader.StaffMembers[owner.StaffMemberId] = new(owner.StaffMemberId, "Service creator", "E1", reader.StationId, owner.UserId, true);
            reader.StaffMembers[other.StaffMemberId] = new(other.StaffMemberId, "Other operator", "E2", reader.StationId, other.UserId, true);
            var flight = Flight.ScheduleNew(new CustomerSnapshot(Guid.NewGuid(), "SV", "Customer"),
                new StationSnapshot(reader.StationId, "RUH", "Riyadh"),
                new OperationTypeSnapshot(Guid.NewGuid(), "Transit"), FlightNumber.Create("SV100", "SV").Value,
                ScheduledTime.Create(Now.AddHours(-1), Now.AddHours(1)).Value, null,
                [new ServiceSnapshot(reader.ServiceId, "Planned service")],
                assigned ? [new StaffMemberSnapshot(owner.StaffMemberId, "Service creator", "E1"),
                    new StaffMemberSnapshot(other.StaffMemberId, "Other operator", "E2")]
                    : [new StaffMemberSnapshot(owner.StaffMemberId, "Service creator", "E1")], owner.UserId, Now).Value;
            if (withArrival)
            {
                var employee = new StaffMemberSnapshot(owner.StaffMemberId, "Receiving employee", "E1");
                flight.SubmitArrival(employee, ArrivalDetails.Create(null, Now.AddHours(-2),
                    new AircraftTypeSnapshot(Guid.NewGuid(), "Boeing", "737"), "HZ-TEST", employee, null).Value,
                    owner.UserId, Now.AddHours(-2)).IsSuccess.ShouldBeTrue();
            }
            db.Flights.Add(flight);
            db.Entry(flight).Property(f => f.RowVersion).CurrentValue = InitialVersion.ToArray();
            await db.SaveChangesAsync();
            return new Fixture
            {
                Db = db, Writes = new WriteBoundary(db), Storage = new MemoryStorage(), Reader = reader,
                FlightId = flight.Id, Owner = owner, Other = other, RemoveCreatorAssignmentAfterFirstSave = !assigned,
                Names = new(new Dictionary<Guid, string> { [owner.UserId] = "Original creator account", [other.UserId] = "Assigned editor account" }),
                Input = new(reader.ServiceId, Now.AddMinutes(-30), null, "REF-1", "Service notes",
                    [new(Guid.NewGuid(), owner.StaffMemberId, Now.AddMinutes(-20))])
            };
        }

        public ValueTask DisposeAsync() => Db.DisposeAsync();
    }

    private sealed class WriteBoundary(OperationsDbContext db) : IOperationsDbContext
    {
        public Func<CancellationToken, Task<int>>? Save { get; set; }
        public int SaveCalls { get; private set; }
        public DbSet<Flight> Flights => db.Flights; public DbSet<FlightShare> FlightShares => db.FlightShares;
        public DbSet<FlightUserActivity> FlightUserActivities => db.FlightUserActivities;
        public DbSet<OutboxMessage> OutboxMessages => db.OutboxMessages;
        public DbSet<InboxMessage> InboxMessages => db.InboxMessages;
        public Task<bool> IsFlightIdReservedAsync(Guid flightId, CancellationToken cancellationToken) =>
            db.IsFlightIdReservedAsync(flightId, cancellationToken);
        public void RemoveFlight(Flight flight) => db.RemoveFlight(flight);
        public void SuppressFlightEditTrackingForSave(Flight flight) => db.SuppressFlightEditTrackingForSave(flight);
        public void SetOriginalRowVersion<TEntity>(TEntity entity, byte[] rowVersion) where TEntity : class =>
            db.SetOriginalRowVersion(entity, rowVersion);
        public Task<int> SaveChangesAsync(CancellationToken cancellationToken = default)
        {
            SaveCalls++;
            return Save?.Invoke(cancellationToken) ?? db.SaveChangesAsync(cancellationToken);
        }
    }

    private sealed class MemoryStorage : IFileStorage
    {
        public Dictionary<string, byte[]> Files { get; } = [];
        public List<CancellationToken> DeleteTokens { get; } = [];
        public int SaveCalls { get; private set; }
        public async Task<StoredFile> SaveAsync(string container, string fileName, string contentType, Stream content,
            CancellationToken cancellationToken = default)
        {
            SaveCalls++;
            using var buffer = new MemoryStream();
            await content.CopyToAsync(buffer, cancellationToken);
            var key = $"{container}/{Guid.NewGuid():N}-{Path.GetFileName(fileName)}";
            Files[key] = buffer.ToArray();
            return new(key, contentType, buffer.Length);
        }
        public Task<Stream?> OpenAsync(string storageKey, CancellationToken cancellationToken = default) =>
            Task.FromResult<Stream?>(Files.TryGetValue(storageKey, out var bytes) ? new MemoryStream(bytes) : null);
        public Task DeleteAsync(string storageKey, CancellationToken cancellationToken = default)
        {
            DeleteTokens.Add(cancellationToken);
            cancellationToken.ThrowIfCancellationRequested();
            Files.Remove(storageKey);
            return Task.CompletedTask;
        }
    }

    private sealed class Scope(MobileFlightScopeContext context) : IMobileFlightScope
    {
        public Task<Result<MobileFlightScopeContext>> ResolveAsync(CancellationToken cancellationToken) =>
            Task.FromResult(Result.Success(context));
    }

    private sealed class Clock : TimeProvider { public override DateTimeOffset GetUtcNow() => Now; }
}
