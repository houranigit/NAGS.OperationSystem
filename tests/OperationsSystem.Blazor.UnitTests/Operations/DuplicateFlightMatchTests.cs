using OperationsSystem.Blazor.Client.Api;
using OperationsSystem.Blazor.Client.Features.Operations;
using Shouldly;

namespace OperationsSystem.Blazor.UnitTests.Operations;

public sealed class DuplicateFlightMatchTests
{
    [Fact]
    public void Mixed_groups_only_flag_the_rows_with_an_identical_arrival_and_keep_group_numbers_across_pages()
    {
        var start = new DateTimeOffset(2026, 12, 15, 23, 50, 0, TimeSpan.Zero);
        FlightListItem Row(int minutes) => new(Guid.NewGuid(), "SV100", null, "Customer", "JED", null,
            start.AddMinutes(minutes), null, false, "UTC");
        var first = new[] { Row(0), Row(10), Row(10), Row(35) };
        var second = new[] { Row(35), Row(65) };
        var matches = DuplicateFlightMatch.ForPage(new([new(first), new(second)], Page: 2, PageSize: 2, TotalCount: 4));

        first.Select(f => matches[f.Id].IsExact).ShouldBe([false, true, true, false]);
        first.Select(f => matches[f.Id].NearestGap.TotalMinutes).ShouldBe([10, 0, 0, 25]);
        first.ShouldAllBe(f => matches[f.Id].GroupNumber == 3);
        second.ShouldAllBe(f => matches[f.Id].GroupNumber == 4 && matches[f.Id].NearestGap.TotalMinutes == 30);
    }
}
