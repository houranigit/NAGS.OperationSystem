using System.Text.RegularExpressions;
using MigraDoc.DocumentObjectModel;
using MigraDoc.DocumentObjectModel.Shapes;
using MigraDoc.DocumentObjectModel.Tables;
using MigraDoc.DocumentObjectModel.Visitors;
using Operations.Api.Exports;
using Operations.Application.Contracts;
using Shouldly;

namespace Operations.IntegrationTests;

public sealed class WorkOrderPrintLayoutTests
{
    private static readonly DateTimeOffset ArrivalTime = new(2026, 11, 30, 20, 50, 0, TimeSpan.Zero);
    private static readonly WorkOrderPrintDto Empty = new("RUH", "Riyadh", "Test customer",
        TimeZoneInfo.FindSystemTimeZoneById("Asia/Riyadh"), new());

    [Fact]
    public void Empty_non_flight_print_keeps_identity_and_omits_missing_fields_and_sections()
    {
        var text = PrintedText(Empty with { WorkOrder = new() { ArrivalRemarks = "  " } });

        text.ShouldContain("RUH");
        text.ShouldContain("Riyadh");
        text.ShouldContain("Test customer");
        foreach (var missing in new[]
        {
            "Flight No", "Operation type", "Aircraft", "Performed services", "Performed by", "Tasks",
            "Resources", "Remarks", "Customer signature", "Return to ramp", "Not recorded", "Document control"
        })
            text.ShouldNotContain(missing);
    }

    [Fact]
    public void Flight_details_use_station_dates_across_midnight_without_a_zone_or_offset()
    {
        var text = PrintedText(Empty with
        {
            ApprovalNumber = "RUH-0011",
            FlightNumber = "AZ 1234/1235",
            OperationTypeName = "Transit",
            AircraftManufacturer = "Airbus",
            AircraftModel = "A320",
            AircraftTailNumber = "HZ-TEST",
            ScheduledArrivalUtc = ArrivalTime,
            ScheduledDepartureUtc = ArrivalTime.AddHours(1),
            WorkOrder = new()
            {
                ActualArrivalUtc = ArrivalTime.AddMinutes(5),
                ActualDepartureUtc = ArrivalTime.AddMinutes(65),
                ArrivalRemarks = "Parked at gate",
                DepartureRemarks = "Released to customer"
            }
        });

        // The date and clock share a time block but occupy separate cells.
        text = Regex.Replace(text, @"\s+", " ");
        foreach (var value in new[]
        {
            "RUH-0011", "AZ 1234/1235", "Transit", "Airbus", "A320", "HZ-TEST",
            "30 Nov 2026 23:50", "STD", "01 Dec 2026 00:50",
            "ATA", "30 Nov 2026 23:55", "ATD", "01 Dec 2026 00:55",
            "Parked at gate", "Released to customer"
        })
            text.ShouldContain(value);
        text.ShouldMatch(@"\bSTA\b");
        text.ShouldNotContain("Asia/Riyadh");
        text.ShouldNotContain("+03:00");
        text.ShouldNotContain("UTC");
    }

    [Fact]
    public void Work_shows_each_performer_period_and_remarks_for_services_tasks_and_their_resources()
    {
        var document = WorkOrderPrintDocumentFactory.BuildDocument(Empty with
        {
            WorkOrder = new()
            {
                ServiceLines =
                [
                    new("Safety walkaround", TimeSpan.FromMinutes(65),
                        [new("Omar Ali", "Technician", TimeSpan.FromMinutes(15)), new("Lina Salem", "Technician", TimeSpan.FromMinutes(22))],
                        "No defects found")
                ],
                Tasks =
                [
                    new("Minor", "52", "Doors", TimeSpan.FromMinutes(30),
                        [new("Hana Sami", "Engineer", TimeSpan.FromMinutes(18))], "Secured access panel",
                        [new("Tool", "Torque wrench", null, TimeSpan.FromMinutes(9), "Calibration checked")]),
                    new("Major", null, null, null, [new("Sami Zaid", null, TimeSpan.FromMinutes(12))], "Inspection ongoing", [])
                ],
                Resources =
                [
                    new("Material", "Hydraulic fluid", 2.5m, null, "Sealed containers"),
                    new("General support", "Tow support", null, TimeSpan.FromMinutes(14), "To hangar")
                ]
            }
        });

        AssertPerformerRow(document, "Omar Ali", "Technician", "15m");
        AssertPerformerRow(document, "Lina Salem", "Technician", "22m");
        AssertPerformerRow(document, "Hana Sami", "Engineer", "18m");
        AssertPerformerRow(document, "Sami Zaid", "Unspecified", "12m");
        var text = document.GetElementsRecursively<Paragraph>(includeHeaderFooter: true).GetText();
        foreach (var value in new[]
        {
            "Performed services", "Safety walkaround", "1h 05m", "Performed by", "No defects found",
            "Tasks", "Minor", "52", "Doors", "30m", "Secured access panel",
            "Major", "Open", "Inspection ongoing", "Resources", "Torque wrench", "9m", "Calibration checked",
            "Hydraulic fluid", "2.5", "Sealed containers", "Tow support", "14m", "To hangar"
        })
            text.ShouldContain(value);
        text.ShouldNotContain("Employee ID");
        text.ShouldNotContain("Staff utilization");
        text.ShouldNotContain("Attachments");
    }

    [Fact]
    public void Return_to_ramp_includes_its_own_work_remarks_and_drawn_signature_only_once()
    {
        const string signature = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=";
        var document = WorkOrderPrintDocumentFactory.BuildDocument(Empty with
        {
            ReturnToRamps =
            [
                new()
                {
                    ReturnToRampSequence = 1,
                    ActualArrivalUtc = ArrivalTime,
                    ArrivalRemarks = "Returned for inspection",
                    ActualDepartureUtc = ArrivalTime.AddMinutes(20),
                    DepartureRemarks = "Released from stand",
                    ServiceLines = [new("Panel check", TimeSpan.FromMinutes(10), [new("Nora Adel", "Mechanic", TimeSpan.FromMinutes(6))], null)],
                    CustomerSignatureContent = Convert.FromBase64String(signature)
                }
            ]
        });

        var text = document.GetElementsRecursively<Paragraph>().GetText();
        text.ShouldContain("Return to ramp 1");
        text.ShouldContain("Returned to ramp");
        text.ShouldContain("Departed from ramp");
        text.ShouldNotMatch(@"\b(ATA|ATD)\b");
        text.ShouldContain("Returned for inspection");
        text.ShouldContain("Released from stand");
        text.ShouldContain("Panel check");
        AssertPerformerRow(document, "Nora Adel", "Mechanic", "6m");
        text.ShouldNotContain("Tasks");
        text.ShouldNotContain("Resources");
        Regex.Count(text, "Customer signature", RegexOptions.IgnoreCase).ShouldBe(1);
        document.GetElementsRecursively<Image>().Count(image => image.Name == "base64:" + signature).ShouldBe(1);
    }

    [Fact]
    public void Return_pages_identify_their_own_visit_even_when_an_earlier_visit_was_removed()
    {
        var document = WorkOrderPrintDocumentFactory.BuildDocument(Empty with
        {
            ReturnToRamps =
            [
                new() { ReturnToRampSequence = 1, ActualArrivalUtc = ArrivalTime, ActualDepartureUtc = ArrivalTime.AddMinutes(20) },
                new() { ReturnToRampSequence = 3, ActualArrivalUtc = ArrivalTime.AddHours(1) }
            ]
        });

        document.Sections[0].GetElementsRecursively<Paragraph>(includeHeaderFooter: true).GetText().ShouldNotContain("Return to ramp");
        var last = document.LastSection;
        last.Headers.Primary.GetElementsRecursively<Paragraph>().GetText().ShouldContain("Return to ramp 3 (continued)");
        foreach (var footer in new[] { last.Footers.FirstPage, last.Footers.Primary })
            footer.GetElementsRecursively<Paragraph>().GetText().ShouldContain("Return to ramp 3");
        last.GetElementsRecursively<Paragraph>().GetText().ShouldNotContain("Departed from ramp");
    }

    private static void AssertPerformerRow(Document document, string name, string type, string time)
    {
        var row = document.GetElementsRecursively<Row>()
            .Single(row => row.Cells.Count == 4 && row.Cells[2].GetText().Contains(name, StringComparison.Ordinal));
        row.Cells[2].Elements.OfType<Paragraph>().Select(p => p.GetText().Trim()).ShouldBe(new[] { name, type });
        row.Cells[3].GetText().Trim().ShouldBe(time);
    }

    private static string PrintedText(WorkOrderPrintDto source) =>
        WorkOrderPrintDocumentFactory.BuildDocument(source).GetElementsRecursively<Paragraph>(includeHeaderFooter: true).GetText();
}
