using System.Net;
using System.Net.Http.Json;
using BuildingBlocks.Application.Email;
using MasterData.Application.Contracts;
using MasterData.Contracts;
using MasterData.Contracts.Readers;
using MasterData.Contracts.Seeding;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using Operations.Application.Contracts;
using Operations.Application.Features.Flights;
using Operations.Domain.Flights;
using Operations.Domain.ValueObjects;
using Operations.Infrastructure.BackgroundJobs;
using Operations.Infrastructure.Persistence;
using PdfSharp.Pdf.IO;
using Shouldly;

namespace Operations.IntegrationTests;

public sealed partial class FlightVisibilityScopeTests
{
    [Fact]
    public async Task Station_flight_report_queues_each_interval_once_with_one_private_PDF_per_recipient()
    {
        using var admin = await factory.CreateAuthenticatedAdminClientAsync();
        var refs = await SetupMasterDataAsync(admin);
        var settings = new StationFlightReportSettings(true, new(12, 0), 8,
            [new("Day shift", "day@example.com"), new("Night shift", "night@example.com")], ["Scheduled"]);
        var code = NextThreeLetterCode();
        var stationId = await PostForIdAsync(admin, $"{MasterDataBase}/stations", new
        {
            iataCode = code, name = "Report station", refs.CountryId, timeZoneId = "Asia/Riyadh", flightReport = settings
        });
        var path = $"{MasterDataBase}/stations/{stationId}";
        var restricted = await CreateStaffLoginAsync(admin, refs with { StationId = stationId },
            ["masterdata.stations.view", "masterdata.stations.update", "operations.flights.view", "operations.flights.export"]);
        using var restrictedClient = restricted.Client;
        var hidden = (await restrictedClient.GetFromJsonAsync<StationDto>(path))!;
        hidden.FlightReport.ShouldBeNull();
        using var forbidden = new HttpRequestMessage(HttpMethod.Put, path)
        {
            Content = JsonContent.Create(new { hidden.IataCode, hidden.Name, hidden.CountryId, hidden.TimeZoneId, flightReport = settings })
        };
        forbidden.Headers.TryAddWithoutValidation("If-Match", hidden.RowVersion);
        (await restrictedClient.SendAsync(forbidden)).StatusCode.ShouldBe(HttpStatusCode.Forbidden);

        var station = (await admin.GetFromJsonAsync<StationDto>(path))!;
        station.FlightReport!.Recipients.ShouldBe(settings.Recipients);
        station.FlightReport.Statuses.ShouldBe(settings.Statuses);

        await using var scope = factory.Services.CreateAsyncScope();
        var reader = scope.ServiceProvider.GetRequiredService<IStationFlightReportReader>();
        var report = (await reader.GetEnabledAsync(default)).Single(s => s.StationId == stationId);
        var start = report.FirstSendUtc;
        start.Hour.ShouldBe(9);
        var db = scope.ServiceProvider.GetRequiredService<OperationsDbContext>();
        db.Flights.AddRange(Scheduled("101", stationId, start.AddHours(8)),
            Scheduled("102", stationId, start.AddHours(9)),
            Scheduled("103", stationId, start.AddMinutes(30)),
            Scheduled("104", refs.StationId, start.AddHours(4)));
        await db.SaveChangesAsync();

        async Task Scan(DateTimeOffset now)
        {
            var job = new StationFlightReportJob(factory.Services.GetRequiredService<IServiceScopeFactory>(),
                new AutoCloseTestClock(now), NullLogger<StationFlightReportJob>.Instance);
            await job.RunOnceAsync(default);
        }

        await Scan(start.AddSeconds(-1));
        (await db.StationFlightReportDispatches.AnyAsync(d => d.StationId == stationId)).ShouldBeFalse();
        await Scan(start.AddSeconds(15));
        await Scan(start.AddMinutes(5));
        var first = await db.StationFlightReportDispatches.AsNoTracking().SingleAsync(d => d.StationId == stationId);
        first.LastReportAtUtc.ShouldBe(start);
        await Task.WhenAll(Scan(start.AddHours(8)), Scan(start.AddHours(8)));
        await Scan(start.AddHours(16));
        await Scan(start.AddHours(24));
        await factory.DrainOutboxesAsync();
        var messages = factory.Emails.Messages.Where(m => m.Subject.StartsWith($"{code} flight report")).ToArray();
        messages.Length.ShouldBe(8);
        foreach (var recipient in settings.Recipients)
        {
            var delivered = messages.Where(m => m.ToEmail == recipient.Email).ToArray();
            delivered.ShouldAllBe(m => m.ToName == recipient.Name);
            delivered.Select(m => m.Subject[^5..]).ShouldBe(["12:00", "20:00", "04:00", "12:00"], ignoreOrder: true);
            var firstEmail = delivered.Single(m => m.Subject.EndsWith("12:00") && m.PlainTextBody!.Contains("one flight"));
            var attachment = firstEmail.Attachments!.ShouldHaveSingleItem();
            attachment.ContentType.ShouldBe("application/pdf");
            using var pdf = PdfReader.Open(new MemoryStream(attachment.Content), PdfDocumentOpenMode.Import);
            pdf.PageCount.ShouldBe(2); // Dashboard and the matching flight.
            delivered.Count(m => m.PlainTextBody!.Contains("No flights matched")).ShouldBe(2);
        }

        using var disable = new HttpRequestMessage(HttpMethod.Put, path)
        {
            Content = JsonContent.Create(new
            {
                station.IataCode, station.Name, station.CountryId, station.TimeZoneId, flightReport = settings with { Enabled = false }
            })
        };
        disable.Headers.TryAddWithoutValidation("If-Match", station.RowVersion);
        (await admin.SendAsync(disable)).StatusCode.ShouldBe(HttpStatusCode.NoContent);
        await Scan(start.AddHours(32));
        var last = await db.StationFlightReportDispatches.AsNoTracking().SingleAsync(d => d.StationId == stationId);
        last.LastReportAtUtc.ShouldBe(start.AddHours(24));

        Flight Scheduled(string number, Guid id, DateTimeOffset sta) => Flight.ScheduleNew(
            new(refs.CustomerId, null, "Customer"), new(id, code, "Report station"),
            new(refs.OperationTypeId, "Transit"), FlightNumber.Create(null, number, null).Value,
            ScheduledTime.Create(sta, sta.AddHours(1)).Value, new(refs.AircraftTypeId, "Airbus", "A320"),
            [new(refs.ServiceId, "Marshalling")], [], Guid.NewGuid(), start.AddDays(-1)).Value;
    }
    [Fact]
    public async Task Station_flight_report_applies_windows_to_the_right_events_and_keeps_all_open_statuses()
    {
        await using var scope = factory.Services.CreateAsyncScope();
        var db = scope.ServiceProvider.GetRequiredService<OperationsDbContext>();
        var now = new DateTimeOffset(2026, 12, 13, 12, 0, 0, TimeSpan.Zero);
        var station = new StationFlightReportSchedule(Guid.NewGuid(), "RUH", "Riyadh", "Asia/Riyadh",
            now, 6, [new("Manager", "manager@example.com")], Enum.GetNames<FlightReportStatus>());
        var employee = new StaffMemberSnapshot(Guid.NewGuid(), "Operator", "OP");
        var actor = Guid.NewGuid();
        var flights = new List<Flight>();
        var previous = now.AddHours(-6);
        var scheduled = Create(now.AddHours(6));
        Create(now.AddHours(6).AddSeconds(1));
        var dueSoon = Create(now.AddMinutes(30));
        var awaiting = Create(now.AddDays(-3));
        var onGround = Arrived();
        var returned = Departed(now.AddDays(-1));
        Ramp(returned, now.AddHours(-10), null);
        var departed = Departed(now);
        Departed(previous);
        Departed(now.AddSeconds(1));
        var afterRamp = Departed(previous.AddSeconds(1));
        Ramp(afterRamp, now.AddHours(-5), now.AddHours(-4));
        Ramp(afterRamp, now.AddHours(-3), now.AddHours(-2));
        var earlierDeparture = Departed(previous);
        Ramp(earlierDeparture, now.AddHours(-3), now.AddHours(-1));
        var canceled = Canceled(now.AddMinutes(-1));
        Canceled(previous);
        Canceled(now.AddSeconds(1));
        var conflict = Arrived();
        conflict.SubmitCancellation(new(Guid.NewGuid(), "Other", "OTH"),
            CancellationDetails.Create(now.AddDays(-1), null).Value, Guid.NewGuid(), now).IsSuccess.ShouldBeTrue();
        var autoClosed = Create(now.AddDays(-2), true);
        autoClosed.AutoClose(now.AddHours(-1), 1).IsSuccess.ShouldBeTrue();
        Create(now.AddDays(-2), true).AutoClose(previous, 2).IsSuccess.ShouldBeTrue();
        Create(now.AddHours(1), isFlight: false);
        db.Flights.AddRange(flights);
        await db.SaveChangesAsync();

        var capture = new ReportCapture();
        var queue = new StationFlightReportEmailQueue(db, capture, scope.ServiceProvider.GetRequiredService<IEmailContentProtector>());
        await queue.EnqueueAsync(station, now, default);
        var rows = capture.Rows.ToDictionary(row => row.Flight.Id);
        rows.Count.ShouldBe(10);
        Verify(scheduled, FlightReportStatus.Scheduled, scheduled.Schedule.Sta);
        Verify(dueSoon, FlightReportStatus.DueSoon, dueSoon.Schedule.Sta);
        Verify(awaiting, FlightReportStatus.ArrivalNotRecorded, awaiting.Schedule.Sta);
        Verify(onGround, FlightReportStatus.OnGround, onGround.Schedule.Sta);
        Verify(returned, FlightReportStatus.ReturnedToRamp, now.AddHours(-10));
        Verify(departed, FlightReportStatus.Departed, now);
        Verify(afterRamp, FlightReportStatus.Departed, now.AddHours(-2), true);
        Verify(canceled, FlightReportStatus.Canceled, now.AddMinutes(-1));
        Verify(conflict, FlightReportStatus.Conflict, null);
        Verify(autoClosed, FlightReportStatus.AutoClosed, now.AddHours(-1));

        void Verify(Flight flight, FlightReportStatus status, DateTimeOffset? time, bool rtr = false)
        {
            var row = rows[flight.Id];
            row.Status.ShouldBe(status);
            row.StatusTimeUtc.ShouldBe(time);
            row.IsRtrDeparture.ShouldBe(rtr);
        }

        Flight Create(DateTimeOffset sta, bool perLanding = false, bool isFlight = true)
        {
            var flight = Flight.ScheduleNew(new(Guid.NewGuid(), null, "Customer"),
                new(station.StationId, station.IataCode, station.Name), new(Guid.NewGuid(), "Transit"),
                FlightNumber.Create(null, (200 + flights.Count).ToString(), null).Value, ScheduledTime.Create(sta, sta.AddHours(1)).Value,
                null, [new(perLanding ? WellKnownMasterDataIds.AircraftPerLandingService : Guid.NewGuid(), "Service")],
                [], actor, now.AddDays(-4), isFlight: isFlight).Value;
            flights.Add(flight);
            return flight;
        }

        Flight Arrived()
        {
            var flight = Create(now.AddDays(-2));
            flight.SubmitArrival(employee, ArrivalDetails.Create(null, now.AddDays(-2).AddMinutes(7),
                new(Guid.NewGuid(), "Airbus", "A320"), "HZ-TEST", employee, null).Value, actor, now).IsSuccess.ShouldBeTrue();
            return flight;
        }

        Flight Departed(DateTimeOffset atd)
        {
            var flight = Arrived();
            flight.SubmitDeparture(employee, DepartureDetails.Create(atd, null, employee, null).Value, actor, now).IsSuccess.ShouldBeTrue();
            return flight;
        }

        Flight Canceled(DateTimeOffset canceledAt)
        {
            var flight = Create(now.AddDays(-2));
            flight.SubmitCancellation(employee, CancellationDetails.Create(canceledAt, null).Value, actor, now).IsSuccess.ShouldBeTrue();
            return flight;
        }

        void Ramp(Flight flight, DateTimeOffset from, DateTimeOffset? to)
        {
            var ramp = flight.StartReturnToRamp(RtrArrivalDetails.Create(from, employee, null).Value, actor, now).Value;
            if (to is null)
                return;

            var window = TimeWindow.Create(from, from.AddMinutes(15)).Value;
            flight.AddService(new(Guid.NewGuid(), "Ramp assistance"), null, window, null, actor, now,
                ramp.Id, [new(employee, window)]).IsSuccess.ShouldBeTrue();
            flight.CloseReturnToRamp(ramp.Id, RtrDepartureDetails.Create(to.Value, null, employee, null).Value,
                actor, now).IsSuccess.ShouldBeTrue();
        }
    }

    private sealed class ReportCapture : IStationFlightReportPdfRenderer
    {
        public IReadOnlyList<StationFlightReportRow> Rows { get; private set; } = [];

        public byte[] Render(StationFlightReportSchedule station, DateTimeOffset reportAtUtc, IReadOnlyList<StationFlightReportRow> rows)
        {
            Rows = rows;
            return [1];
        }
    }
}
