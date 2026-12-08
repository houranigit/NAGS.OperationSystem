using Identity.Domain.Users;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace Identity.Infrastructure.Persistence.Configurations;

public sealed class StationStaffAccessChangeConfiguration : IEntityTypeConfiguration<StationStaffAccessChange>
{
    public void Configure(EntityTypeBuilder<StationStaffAccessChange> builder)
    {
        builder.ToTable("station_staff_access_changes");
        builder.HasKey(change => change.Id);
        builder.HasIndex(change => new { change.UserId, change.CreatedAtUtc });
        builder.Property(change => change.Status).HasConversion<string>().HasMaxLength(24);
        builder.Property(change => change.ExpectedUserRowVersion).HasMaxLength(8);
        builder.Property(change => change.ExpectedTargetRolePermissions).HasMaxLength(32);
        builder.Property(change => change.ErrorCode).HasMaxLength(128);
    }
}
