using BuildingBlocks.Application.Pagination;

namespace Operations.Application.Abstractions;

public sealed record DuplicateFlightKey(Guid Id, byte[] RowVersion);

public sealed record DuplicateFlightFilter(Guid? StationId, bool ExactSta, bool NearbySta,
    string? Term, string? CompactTerm, Guid? FlightId);

public interface IDuplicateFlightReader
{
    /// <summary>The page size and total count refer to complete groups, not individual flights.</summary>
    public Task<PagedResult<DuplicateFlightKey[]>> ReadAsync(PageRequest paging, DuplicateFlightFilter filter, CancellationToken cancellationToken);
}
