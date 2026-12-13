using MasterData.Contracts;
using MasterData.Domain.Stations;
using Shouldly;

namespace MasterData.Domain.UnitTests.Stations;

public sealed class StationFlightReportTests
{
    private static readonly DateTimeOffset Now = new(2026, 12, 13, 7, 0, 0, TimeSpan.Zero);
    private static readonly StationFlightReportSettings Report = new(true, new(12, 0), 8,
        [new(" Duty Manager ", " Duty@Example.com ")], ["Scheduled", "OnGround"]);

    [Fact]
    public void Changes_to_recipients_or_statuses_keep_the_original_schedule_but_timing_changes_restart_it()
    {
        var station = Station.Create("JED", null, "Jeddah", null, Guid.NewGuid(), Now, timeZoneId: "Asia/Riyadh").Value;
        station.FirstFlightReportUtc.ShouldBeNull();
        station.SetFlightReport(Report, Now).IsSuccess.ShouldBeTrue();
        station.FirstFlightReportUtc.ShouldBe(Now.AddHours(2));

        var changed = Report with { Recipients = [new("Ops", "ops@example.com")], Statuses = ["Canceled"] };
        station.SetFlightReport(changed, Now.AddHours(3)).IsSuccess.ShouldBeTrue();
        station.FirstFlightReportUtc.ShouldBe(Now.AddHours(2));

        station.SetFlightReport(changed with { IntervalHours = 7 }, Now.AddHours(3)).IsSuccess.ShouldBeTrue();
        station.FirstFlightReportUtc.ShouldBe(Now.AddHours(26));

        station.Update("JED", null, station.Name, null, station.CountryId, Now.AddHours(3), timeZoneId: "UTC")
            .IsSuccess.ShouldBeTrue();
        station.FirstFlightReportUtc.ShouldBe(Now.AddHours(5));

        station.Deactivate(Now.AddHours(4));
        station.FirstFlightReportUtc.ShouldBeNull();
        station.Activate(Now.AddHours(6));
        station.FirstFlightReportUtc.ShouldBe(Now.AddHours(29));

        station.SetFlightReport(Report with { Enabled = false }, Now.AddHours(7)).IsSuccess.ShouldBeTrue();
        station.FirstFlightReportUtc.ShouldBeNull();
        station.FlightReport!.Recipients.ShouldHaveSingleItem().Email.ShouldBe("duty@example.com");
        station.SetFlightReport(Report, Now.AddHours(30)).IsSuccess.ShouldBeTrue();
        station.FirstFlightReportUtc.ShouldBe(Now.AddHours(53));
    }

    [Theory]
    [InlineData(3, 8, 7, 2, 8)] // 02:30 is skipped, 03:00 CDT is the next valid minute.
    [InlineData(11, 1, 6, 1, 6)] // First 01:30 CDT.
    [InlineData(11, 1, 7, 1, 7)] // Second 01:30 CST.
    public void First_start_uses_the_next_real_station_local_time(int month, int day, int nowHour, int startHour, int expectedHour)
    {
        var now = new DateTimeOffset(2026, month, day, nowHour, 0, 0, TimeSpan.Zero);
        var station = Station.Create("ORD", null, "Chicago", null, Guid.NewGuid(), now, timeZoneId: "America/Chicago").Value;
        station.SetFlightReport(Report with { StartTime = new(startHour, 30) }, now).IsSuccess.ShouldBeTrue();
        station.FirstFlightReportUtc.ShouldBe(new DateTimeOffset(2026, month, day, expectedHour, month == 3 ? 0 : 30, 0, TimeSpan.Zero));
    }

    [Fact]
    public void Invalid_settings_are_rejected_without_replacing_the_existing_schedule()
    {
        var station = Station.Create("JED", null, "Jeddah", null, Guid.NewGuid(), Now).Value;
        station.SetFlightReport(Report, Now).IsSuccess.ShouldBeTrue();
        var original = station.FlightReport;
        var invalid = new[]
        {
            Report with { StartTime = new(4, 0, 1) },
            Report with { IntervalHours = 0 },
            Report with { IntervalHours = 8761 },
            Report with { Statuses = [] },
            Report with { Statuses = ["Scheduled", "Other"] },
            Report with { Recipients = [] },
            Report with { Recipients = [null!] },
            Report with { Recipients = [new("", "ops@example.com")] },
            Report with { Recipients = [new("Ops", "invalid")] },
            Report with { Recipients = [new("A", "a@example.com"), new("B", " A@Example.com ")] }
        };

        foreach (var settings in invalid)
        {
            station.SetFlightReport(settings, Now.AddDays(1)).IsFailure.ShouldBeTrue();
            station.FlightReport.ShouldBeSameAs(original);
            station.FirstFlightReportUtc.ShouldBe(Now.AddHours(5));
        }
    }
}
