using MasterData.Contracts.Resources;
using MigraDoc.DocumentObjectModel;
using MigraDoc.DocumentObjectModel.IO;
using MigraDoc.DocumentObjectModel.Tables;
using Operations.Api.Exports;
using Operations.Application.Contracts;
using Shouldly;

namespace Operations.IntegrationTests;

public sealed class WorkOrderPrintLayoutTests
{
    private static readonly DateTimeOffset ArrivalTime = new(2026, 11, 30, 10, 0, 0, TimeSpan.Zero);

    [Fact]
    public void Empty_non_flight_print_keeps_identity_and_omits_empty_sections()
    {
        var source = EmptyWorkOrder();
        source = source with { WorkOrder = source.WorkOrder with { IsFlight = false } };

        var document = WorkOrderPrintDocumentFactory.BuildDocument(source, TimeZoneInfo.Utc);

        Headings(document).ShouldBe(["Non-Flight Overview", "Submission and Customer Acceptance", "Document Control"],
            ignoreOrder: true);
    }

    [Fact]
    public void Schedule_copy_keeps_arrival_and_an_assigned_roster_without_empty_departure_or_service_rows()
    {
        var source = EmptyWorkOrder();
        source = source with
        {
            WorkOrder = source.WorkOrder with { ScheduledArrivalUtc = ArrivalTime },
            Flight = source.Flight with { AssignedEmployees = [new(Guid.NewGuid(), "Assigned technician", "T1")] }
        };

        var document = WorkOrderPrintDocumentFactory.BuildDocument(source, TimeZoneInfo.Utc);

        Headings(document).ShouldContain("Assigned Flight Roster (1)");
        Headings(document).ShouldNotContain(heading => heading.StartsWith("Planned Flight Services", StringComparison.Ordinal));
        var timeTable = Tables(document).Single(table => Heading(table) == "Flight Schedule and Actual Times");
        var schedule = DdlWriter.WriteToString(timeTable);
        schedule.ShouldContain("Arrival");
        schedule.ShouldNotContain("Departure");
    }

    [Fact]
    public void Populated_print_keeps_recorded_work_and_hides_the_empty_return_to_ramp_subtables()
    {
        var source = EmptyWorkOrder();
        var departureTime = ArrivalTime.AddHours(1);
        var returnTime = departureTime.AddMinutes(10);
        var worker = new WorkOrderPrintPerformerDto(Guid.NewGuid(), "Line technician", "T1",
            ArrivalTime.AddMinutes(5), ArrivalTime.AddMinutes(20));
        var task = new WorkOrderTaskDto("Minor", "Secured access panel", worker.FromUtc, worker.ToUtc, null, null, null,
            [], [Quantity("Torque wrench")], [], [], []);
        var performed = new WorkOrderServiceLineDto("Safety walkaround", worker.FromUtc, worker.ToUtc, null, null,
            [worker], [new("Document", "walkaround.pdf", "application/pdf", 250)]);
        var ramp = new WorkOrderReturnToRampDto(Guid.NewGuid(), 1, returnTime, null, "Returned for inspection", [], [], null);
        source = source with
        {
            WorkOrder = source.WorkOrder with
            {
                ActualArrivalUtc = ArrivalTime,
                ActualDepartureUtc = departureTime,
                SubmittedAtUtc = departureTime,
                ServiceLines = [performed],
                Tasks = [task],
                ReturnToRamps = [ramp],
                Submissions =
                [
                    new("Arrival", ArrivalTime, "Receiving technician", null, ArrivalTime, null),
                    new("Departure", departureTime, "Handling technician", null, departureTime, "Released to customer")
                ],
                Materials = [Quantity("Cotter pin")],
                GeneralSupports = [Quantity("Tow support")]
            },
            Flight = source.Flight with { PlannedServices = [new(Guid.NewGuid(), "Ground inspection", false)] }
        };

        var document = WorkOrderPrintDocumentFactory.BuildDocument(source, TimeZoneInfo.Utc);

        var headings = Headings(document);
        foreach (var heading in new[]
        {
            "Planned Flight Services (1)", "Performed Services (1)", "CA-01  CORRECTIVE ACTION", "Return to Ramp",
            "Remarks", "RTR no. 1", "Tools Used (1)", "Materials Used (1)", "General Support (1)",
            "Staff Utilization (1)", "Attachment Register (1)"
        })
        {
            headings.ShouldContain(heading);
        }
        headings.ShouldNotContain(heading => heading.EndsWith("(0)", StringComparison.Ordinal));
        headings.ShouldNotContain("RTR no. 1 - Customer Acceptance (Optional)");

        var text = DdlWriter.WriteToString(document);
        foreach (var value in new[]
        {
            "Ground inspection", "Safety walkaround", "Secured access panel", "Receiving technician", "Released to customer",
            "Returned for inspection", "Torque wrench", "Cotter pin", "Tow support", "Line technician", "walkaround.pdf"
        })
        {
            text.ShouldContain(value);
        }
    }

    private static WorkOrderPrintResourceDto Quantity(string name) =>
        new(name, ResourceCalculationType.Quantity, 1, null, null, null);

    private static WorkOrderPrintDto EmptyWorkOrder() =>
        new(new(Guid.NewGuid(), "Scheduled", null, null, "Test customer", "RUH", "Test station", "Transit", "1234",
            null, null, null, null, null, null, null, null, null, [], [], null, [], [], null),
            new(false, null, null, [], []), "Etc/UTC", null, [], null, new Dictionary<Guid, byte[]>());

    private static IEnumerable<Table> Tables(Document document) =>
        document.Sections.OfType<Section>().SelectMany(section => section.Elements.OfType<Table>());

    private static string[] Headings(Document document) =>
        Tables(document).Where(table => table.Rows[0].HeadingFormat).Select(Heading).ToArray();

    private static string Heading(Table table) =>
        string.Concat(table.Rows[0].Cells[0].Elements.OfType<Paragraph>()
            .SelectMany(paragraph => paragraph.Elements.OfType<Text>())
            .Select(text => text.Content));
}
