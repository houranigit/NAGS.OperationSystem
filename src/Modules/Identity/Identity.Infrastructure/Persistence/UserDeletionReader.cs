using Identity.Contracts;
using Microsoft.EntityFrameworkCore;

namespace Identity.Infrastructure.Persistence;

public sealed class UserDeletionReader(IdentityDbContext db) : IUserDeletionReader
{
    public Task<bool> IsDeletedAsync(Guid userId, CancellationToken cancellationToken) =>
        db.Users.AsNoTracking().AnyAsync(u => u.Id == userId && u.DeletedAtUtc != null, cancellationToken);
}
