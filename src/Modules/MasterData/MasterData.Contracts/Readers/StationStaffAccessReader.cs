namespace MasterData.Contracts.Readers;

public sealed record StationStaffAccessOption(Guid StaffMemberId, string FullName, string StationName, byte[] RowVersion);

public interface IStationStaffAccessReader
{
    public Task<IReadOnlyList<StationStaffAccessOption>> GetEligibleStaffAsync(string loginEmail, CancellationToken cancellationToken);
}
