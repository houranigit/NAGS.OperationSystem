using MasterData.Contracts.Readers;
using MigraDoc.DocumentObjectModel;
using MigraDoc.DocumentObjectModel.IO;
using MigraDoc.DocumentObjectModel.Tables;
using Operations.Api.Exports;
using Operations.Application.Contracts;
using Operations.Application.Features.Flights;
using Shouldly;
using static Operations.Application.Contracts.FlightReportStatus;

namespace Operations.IntegrationTests;

public sealed class StationFlightReportPdfTests
{
    private static readonly DateTimeOffset ReportTime = new(2026, 12, 13, 22, 0, 0, TimeSpan.Zero);
    private static readonly StationFlightReportSchedule Station = new(Guid.NewGuid(), "RUH", "Riyadh", "Asia/Riyadh",
        ReportTime, 8, [], Enum.GetNames<FlightReportStatus>());

    [Fact]
    public void Rows_use_station_time_and_their_own_legend_color_including_both_departure_types()
    {
        var flight = new FlightExportRowDto(Guid.NewGuid(), "123", "AB", "Test airline", "RUH", "Old name", "Transit",
            ReportTime.AddHours(2), null, Station.TimeZoneId, "Scheduled", false, ["Planned service"], [], null);
        var actual = flight with
        {
            ApprovedWorkOrder = new("WO-999", "456", null, null, null, "A330", null,
                ["Performed service"], [], [], [], "Complete")
        };
        StationFlightReportRow Row(FlightReportStatus status, int minutes, bool rtr = false) =>
            new((status is Scheduled or DueSoon ? flight : actual) with { Status = status.ToString() },
                status, ReportTime.AddMinutes(minutes), rtr, "A320");

        var document = StationFlightReportPdfRenderer.BuildDocument(Station, ReportTime,
        [
            Row(Scheduled, 120), Row(DueSoon, 15), Row(ArrivalNotRecorded, -1), Row(OnGround, -45),
            Row(ReturnedToRamp, -65), Row(Departed, -75), Row(Departed, -85, rtr: true),
            Row(AutoClosed, -95), Row(Canceled, -105), Row(Conflict, -115)
        ]);

        var table = document.LastSection.Elements.OfType<Table>().Single(t => t.Rows[0].HeadingFormat);
        Texts(table.Rows[0]).ShouldBe(["#", "Flight#", "Status", "Customer", "Aircraft", "Services", "Remarks"]);
        Texts(table.Rows[1]).ShouldBe(["1", "AB-123", "STA 14 Dec 2026 03:00", "Test airline", "A320", "Planned service", ""]);
        Texts(table.Rows[6]).ShouldBe(["6", "AB-456", "ATD 13 Dec 2026 23:45", "Test airline", "A330", "Performed service", "Complete"]);
        var rows = table.Rows.OfType<Row>().Skip(1).ToArray();
        rows.Select(row => Texts(row)[2]).ShouldBe([
            "STA 14 Dec 2026 03:00", "STA 14 Dec 2026 01:15", "STA 14 Dec 2026 00:59", "STA 14 Dec 2026 00:15",
            "RTR 13 Dec 2026 23:55", "ATD 13 Dec 2026 23:45", "RTRD 13 Dec 2026 23:35",
            "13 Dec 2026 23:25", "13 Dec 2026 23:15", "-"
        ]);

        var legend = document.LastSection.Footers.Primary.Elements.OfType<Table>().Single().Rows[0];
        var labelsByColor = legend.Cells.OfType<Cell>().Chunk(2).ToDictionary(pair => pair[0].Shading.Color, pair => TextOf(pair[1]));
        rows.Select(row => labelsByColor[row.Shading.Color]).ShouldBe([
            "Scheduled", "Due soon", "Awaiting ATA", "On ground", "RTR", "Departed", "Departed", "Auto Closed", "Canceled", "Conflict"
        ]);
    }

    [Fact]
    public void Empty_report_still_identifies_the_station_and_selected_statuses()
    {
        var document = StationFlightReportPdfRenderer.BuildDocument(Station with { Statuses = ["DueSoon"] }, ReportTime, []);
        var text = DdlWriter.WriteToString(document);
        text.ShouldContain("RUH - Riyadh");
        text.ShouldContain("No flights match");
        text.ShouldContain("Due soon");
        text.ShouldNotContain("Canceled");
        text.ShouldNotContain("Per Landing");
    }

    private static string[] Texts(Row row) => row.Cells.OfType<Cell>().Select(TextOf).ToArray();

    private static string TextOf(Cell cell) =>
        string.Concat(cell.Elements.OfType<Paragraph>().SelectMany(p => p.Elements.OfType<Text>()).Select(text => text.Content));
}
