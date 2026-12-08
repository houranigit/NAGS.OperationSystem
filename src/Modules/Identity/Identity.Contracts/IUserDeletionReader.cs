namespace Identity.Contracts;

/// <summary>Lets a portal owner discard a delayed provisioning reply for a deleted account.</summary>
public interface IUserDeletionReader
{
    public Task<bool> IsDeletedAsync(Guid userId, CancellationToken cancellationToken);
}
