using Operations.Api.Exports;
using Operations.Application.Contracts;
using Operations.Application.Features.Flights;
using PdfSharp.Pdf.IO;
using Shouldly;
using static Operations.Application.Contracts.FlightReportStatus;

namespace Operations.IntegrationTests;

public sealed class FlightGridPdfTests
{
    private static readonly DateTimeOffset ReportTime = new(2026, 12, 20, 19, 44, 0, TimeSpan.Zero);
    private static readonly FlightExportCriteria All = new(null, [], [], null, [], null, null, FlightListType.All);

    [Fact]
    public void Dashboard_counts_current_approvals_and_only_services_and_remarks_shown_in_the_grid()
    {
        var approved = new ApprovedWorkOrderExportDto("JED-0012", "AB 12", null, null, null, null, null,
            [], [], [], [], null) { WorkOrderStatus = "Approved" };
        var pending = approved with
        {
            ApprovalNumber = "JED-0011", ActualFlightNumber = "AB 11", WorkOrderStatus = "PendingRtr",
            ServiceNames = ["Ground power", "Headset"], Remarks = "Awaiting clearance"
        };
        var report = new FlightGridReport(
        [
            Row("AB 12", AutoClosed) with { IsPerLanding = true, ApprovedWorkOrder = approved },
            Row("AB 11", ReturnedToRamp) with { ApprovedWorkOrder = pending },
            Row("AB 10", Scheduled) with { IsPerLanding = true },
            Row("AB 09", Scheduled) with { PlannedServiceNames = ["Ground power"] },
            Row("AB 08", Canceled) with { IsPerLanding = true },
            Row("AB 07", Conflict) with { IsPerLanding = true }
        ], All);

        report.Approved.ShouldBe(1);
        report.WithServices.ShouldBe(2); // Recorded services and the Per Landing fallback.
        report.WithRemarks.ShouldBe(1);
        report.PerLanding.ShouldBe(2);
        report.Canceled.ShouldBe(1);
        report.Conflicts.ShouldBe(1);
    }

    [Fact]
    public void Breakdowns_group_the_filtered_rows_by_identity_without_reordering_the_details()
    {
        var first = Row("AB 13", OnGround);
        var second = Row("AB 12", OnGround) with { StationName = "Riyadh", StationIata = "RUH" };
        var third = Row("AB 11", OnGround) with { StationId = second.StationId, StationName = "Riyadh",
            StationIata = "RUH", CustomerId = first.CustomerId };
        var report = new FlightGridReport([first, second, third], All with { Statuses = [OnGround] });

        report.Rows.Select(r => r.FlightNumber).ShouldBe(["AB 13", "AB 12", "AB 11"]);
        report.Stations.Select(s => (s.Name, s.Count)).ShouldBe([("Riyadh", 2), ("Jeddah", 1)]);
        // Separate customer records can have the same display name.
        report.Customers.Select(c => c.Count).ShouldBe([2, 1]);
    }

    [Fact]
    public void A_cancellation_filter_limits_the_highlights_even_when_a_flight_is_per_landing()
    {
        var row = Row("AB 12", Canceled) with { IsPerLanding = true };
        var report = new FlightGridReport([row], All with { Statuses = [Canceled] });

        var highlight = report.Highlights.ShouldHaveSingleItem();
        highlight.Style.Label.ShouldBe("Canceled");
        highlight.Count.ShouldBe(1);
        report.PerLanding.ShouldBe(0);
    }

    [Fact]
    public void A_long_remark_continues_onto_more_detail_pages_even_for_one_filtered_flight()
    {
        var remarks = string.Join("\n", Enumerable.Range(1, 80).Select(i => $"Entry {i} for an extended transit check."));
        var flight = Row("AB 41", OnGround) with
        {
            ApprovedWorkOrder = new(null, "AB 41", null, null, null, "A320", null, [], [], [], [], remarks)
        };
        var filters = All with { StationIds = [flight.StationId], CustomerIds = [flight.CustomerId], Statuses = [OnGround] };

        var bytes = FlightGridPdfRenderer.Render([flight], filters, ReportTime, TimeZoneInfo.Utc);
        using var pdf = PdfReader.Open(new MemoryStream(bytes), PdfDocumentOpenMode.Import);
        pdf.PageCount.ShouldBeGreaterThan(2);
    }

    private static FlightExportRowDto Row(string flightNumber, FlightReportStatus status) =>
        new(Guid.NewGuid(), flightNumber, "AB", "Sample Air", "JED", "Jeddah", "Transit",
            ReportTime, null, "Asia/Riyadh", status.ToString(), false, [], [], null)
        {
            StationId = Guid.NewGuid(), CustomerId = Guid.NewGuid()
        };
}
