using MasterData.Contracts.Readers;
using Operations.Api.Exports;
using Operations.Application.Contracts;
using Operations.Application.Features.Flights;
using PdfSharp.Pdf.IO;
using Shouldly;
using static Operations.Application.Contracts.FlightReportStatus;

namespace Operations.IntegrationTests;

public sealed class StationFlightReportPdfTests
{
    private static readonly DateTimeOffset ReportTime = new(2026, 12, 13, 22, 0, 0, TimeSpan.Zero);
    private static readonly StationFlightReportSchedule Station = new(Guid.NewGuid(), "RUH", "Riyadh", "Asia/Riyadh",
        ReportTime, 8, [], Enum.GetNames<FlightReportStatus>());

    [Fact]
    public void Selected_statuses_limit_the_dashboard_and_details_even_when_other_flights_are_supplied()
    {
        var station = Station with { Statuses = ["ArrivalNotRecorded", "OnGround"] };
        var report = new StationFlightReport(station, ReportTime,
        [
            Row(Departed, -90), Row(Conflict, -80), Row(ReturnedToRamp, -65), Row(OnGround, -45),
            Row(ArrivalNotRecorded, -1), Row(DueSoon, 15), Row(Scheduled, 120)
        ]);

        report.Counts.Keys.ShouldBe([ArrivalNotRecorded, OnGround], ignoreOrder: true);
        report.Counts[OnGround].ShouldBe(1);
        report.Counts[ArrivalNotRecorded].ShouldBe(1);
        report.Rows.Select(row => row.Status).ShouldBe([OnGround, ArrivalNotRecorded]);
        report.Metrics.Select(metric => (metric.Label, metric.Value)).ShouldBe(
            [("Flights in report", 2), ("On ground", 1), ("Awaiting ATA", 1)], ignoreOrder: true);
        report.Arrivals.ShouldBeEmpty();
        report.Review.ShouldHaveSingleItem().Status.ShouldBe(ArrivalNotRecorded);
        report.Window.ShouldNotContain("Scheduled");
        report.Window.ShouldNotContain("Departures");
    }

    [Fact]
    public void Dashboard_counts_each_departure_once_and_details_use_local_times_and_recorded_work()
    {
        var departed = Row(Departed, -75);
        var work = new ApprovedWorkOrderExportDto("WO-999", "AB 456", null, null, null, "A330", null,
            ["Performed service"], [], [], [], "Complete");
        StationFlightReportRow[] input =
        [
            Row(Conflict, -115), Row(Canceled, -105), Row(AutoClosed, -95), Row(Departed, -85, rtr: true),
            departed with { Flight = departed.Flight with { ApprovedWorkOrder = work } },
            Row(ReturnedToRamp, -65), Row(OnGround, -45), Row(ArrivalNotRecorded, -1), Row(DueSoon, 15), Row(Scheduled, 120)
        ];
        var report = new StationFlightReport(Station, ReportTime, input);

        report.Counts.Count.ShouldBe(9);
        report.Counts[Departed].ShouldBe(2);
        report.Counts.Values.Sum().ShouldBe(input.Length);
        report.Arrivals.Select(row => row.Status).ShouldBe([DueSoon, Scheduled]);
        report.Review.Select(row => row.Status).ShouldBe([ArrivalNotRecorded, ReturnedToRamp, Conflict], ignoreOrder: true);
        report.LocalTime.Offset.ShouldBe(TimeSpan.FromHours(3));
        report.Rows.Select(row => row.TimeLabel).ShouldBe(["", "", "", "RTRD", "ATD", "RTR", "STA", "STA", "STA", "STA"]);
        report.Rows[0].Time.ShouldBeNull();
        report.Rows[3].Time.ShouldNotBeNull().DateTime.ShouldBe(new DateTime(2026, 12, 13, 23, 35, 0));
        var actual = report.Rows[4];
        actual.Number.ShouldBe("AB 456");
        actual.Customer.ShouldBe("Test airline");
        actual.Time.ShouldNotBeNull().DateTime.ShouldBe(new DateTime(2026, 12, 13, 23, 45, 0));
        actual.Aircraft.ShouldBe("A330");
        actual.Services.ShouldBe("Performed service");
        actual.Remarks.ShouldBe("Complete");
        var scheduled = report.Rows[^1];
        scheduled.Time.ShouldNotBeNull().DateTime.ShouldBe(new DateTime(2026, 12, 14, 3, 0, 0));
        scheduled.Aircraft.ShouldBe("A320");
        scheduled.Services.ShouldBe("Planned service");
        PageCount(Station, input).ShouldBe(2);
    }

    [Fact]
    public void Selected_status_with_no_matches_still_has_a_zero_count_and_only_a_dashboard()
    {
        var station = Station with { Statuses = ["DueSoon"] };
        var report = new StationFlightReport(station, ReportTime, []);

        report.Counts.Keys.ShouldBe([DueSoon]);
        report.Counts[DueSoon].ShouldBe(0);
        report.Arrivals.ShouldBeEmpty();
        report.Review.ShouldBeEmpty();
        PageCount(station, []).ShouldBe(1);
        PageCount(station, [Row(Departed, -5)]).ShouldBe(1);
    }

    [Fact]
    public void A_selected_status_without_matches_stays_visible_alongside_matching_flights()
    {
        var station = Station with { Statuses = ["Scheduled", "ReturnedToRamp"] };
        var scheduled = Row(Scheduled, 120);
        var report = new StationFlightReport(station, ReportTime,
        [
            scheduled with { Flight = scheduled.Flight with { IsPerLanding = true } },
            Row(ArrivalNotRecorded, -10), Row(DueSoon, 5)
        ]);

        report.Counts[ReturnedToRamp].ShouldBe(0);
        report.Counts[Scheduled].ShouldBe(1);
        report.Arrivals.ShouldHaveSingleItem().Services.ShouldBe("Per Landing");
        report.Review.ShouldBeEmpty();
        report.Window.ShouldContain("14 Dec at 09:00");
        report.Metrics.Select(metric => metric.Label).ShouldBe(["Flights in report", "Return to ramp", "Scheduled"]);
    }

    [Fact]
    public void Arrival_preview_is_limited_to_five_while_details_span_multiple_pages()
    {
        var input = Enumerable.Range(1, 30).Reverse().Select(i => Row(DueSoon, i)).ToArray();
        var report = new StationFlightReport(Station, ReportTime, input);

        report.Arrivals.Select(row => row.Time).ShouldBe(Enumerable.Range(1, 5).Select(i => (DateTimeOffset?)ReportTime.AddMinutes(i)));
        report.Counts[DueSoon].ShouldBe(30);
        PageCount(Station, input).ShouldBeGreaterThan(2);
    }

    private static StationFlightReportRow Row(FlightReportStatus status, int minutes, bool rtr = false)
    {
        var time = ReportTime.AddMinutes(minutes);
        var flight = new FlightExportRowDto(Guid.NewGuid(), $"AB {200 + minutes}", "AB", "Test airline", "RUH", "Riyadh",
            "Transit", time, null, Station.TimeZoneId, status.ToString(), false, ["Planned service"], [], null);
        return new(flight, status, status == Conflict ? null : time, rtr, "A320");
    }

    private static int PageCount(StationFlightReportSchedule station, IReadOnlyList<StationFlightReportRow> rows)
    {
        var bytes = new StationFlightReportPdfRenderer().Render(station, ReportTime, rows);
        using var pdf = PdfReader.Open(new MemoryStream(bytes), PdfDocumentOpenMode.Import);
        return pdf.PageCount;
    }
}
