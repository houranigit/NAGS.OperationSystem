using BuildingBlocks.Application.Pagination;
using Microsoft.EntityFrameworkCore;
using Operations.Application.Abstractions;
using Operations.Application.Features.Flights;

namespace Operations.Infrastructure.Persistence;

internal sealed class DuplicateFlightReader(OperationsDbContext db) : IDuplicateFlightReader
{
    private sealed record RankedFlight(Guid Id, byte[] RowVersion, long GroupRank, long TotalGroups);

    public async Task<PagedResult<DuplicateFlightKey[]>> ReadAsync(PageRequest paging, DuplicateFlightFilter filter,
        CancellationToken cancellationToken)
    {
        var windowSeconds = filter.ExactSta ? 0L : FlightArrivalWarning.WindowMinutes * 60L;
        var windowNs = windowSeconds * 1_000_000_000L;

        // Adjacent arrivals connect a group. A gap above the window starts a new one,
        // including the first row of each station/customer. Check seconds first so a
        // very large date difference cannot overflow DATEDIFF_BIG(nanosecond, ...).
        var rows = await db.Database.SqlQuery<RankedFlight>($"""
            WITH Arrivals AS (
                SELECT Id, RowVersion, StationId, CustomerId, ScheduledArrivalUtc AS Sta, CreatedAtUtc,
                    CASE WHEN {filter.Term} IS NULL OR Id = {filter.FlightId}
                        OR CHARINDEX({filter.Term}, LOWER(CustomerName)) > 0
                        OR CHARINDEX({filter.Term}, LOWER(StationIataCode)) > 0
                        OR CHARINDEX(NULLIF({filter.CompactTerm}, N''), LOWER(CONCAT(CustomerCode, ArrivalFlightNumber,
                            CASE WHEN DepartureFlightNumber IS NOT NULL THEN '/' + DepartureFlightNumber END))) > 0
                        OR CHARINDEX(NULLIF({filter.CompactTerm}, N''), LOWER(CONCAT(CustomerCode, DepartureFlightNumber))) > 0
                        THEN 1 ELSE 0 END AS SearchMatch,
                    LAG(ScheduledArrivalUtc) OVER (
                        PARTITION BY StationId, CustomerId ORDER BY ScheduledArrivalUtc, CreatedAtUtc, Id
                    ) AS PreviousSta
                FROM [operations].[flights]
                WHERE IsFlight = 1 AND ScheduledArrivalUtc IS NOT NULL
                    AND ({filter.StationId} IS NULL OR StationId = {filter.StationId})
            ), Gaps AS (
                SELECT *, CASE WHEN DATEDIFF_BIG(second, PreviousSta, Sta) <= {windowSeconds}
                    THEN DATEDIFF_BIG(nanosecond, PreviousSta, Sta) ELSE {windowNs + 1} END AS GapNs
                FROM Arrivals
            ), Grouped AS (
                SELECT *, SUM(CASE WHEN GapNs > {windowNs} THEN 1 ELSE 0 END) OVER (
                    ORDER BY StationId, CustomerId, Sta, CreatedAtUtc, Id ROWS UNBOUNDED PRECEDING
                ) AS GroupId
                FROM Gaps
            ), Scores AS (
                SELECT *, MIN(GapNs) OVER (PARTITION BY GroupId) AS NearestGap,
                    MIN(Sta) OVER (PARTITION BY GroupId) AS EarliestSta,
                    MAX(Sta) OVER (PARTITION BY GroupId) AS LatestSta,
                    -- Search retains the entire group, including partners whose numbers differ.
                    MAX(SearchMatch) OVER (PARTITION BY GroupId) AS GroupMatches
                FROM Grouped
            ), Ranked AS (
                SELECT *, DENSE_RANK() OVER (ORDER BY NearestGap, LatestSta DESC, GroupId) AS GroupRank
                FROM Scores
                WHERE NearestGap <= {windowNs} AND GroupMatches = 1
                    -- Nearby findings need distinct arrival times. Keep any exact pairs in the same finding.
                    AND ({filter.NearbySta} = 0 OR EarliestSta < LatestSta)
            ), Counted AS (
                SELECT *, MAX(GroupRank) OVER () AS TotalGroups FROM Ranked
            )
            SELECT Id, RowVersion, GroupRank, TotalGroups
            FROM Counted
            WHERE (GroupRank > {paging.Skip} AND GroupRank <= {(long)paging.Skip + paging.PageSize})
                -- Preserve the count on an out-of-range page by returning only the first group's first key.
                OR (TotalGroups <= {paging.Skip} AND GroupRank = 1 AND GapNs > {windowNs})
            ORDER BY GroupRank, Sta, CreatedAtUtc, Id
            """).ToListAsync(cancellationToken);

        var total = rows.FirstOrDefault()?.TotalGroups ?? 0;
        if (paging.IsOutOfRange(total))
            return paging.Empty<DuplicateFlightKey[]>(total);

        var groups = rows.GroupBy(row => row.GroupRank)
            .Select(group => group.Select(row => new DuplicateFlightKey(row.Id, row.RowVersion)).ToArray()).ToArray();
        return paging.ToResult(groups, total);
    }
}
