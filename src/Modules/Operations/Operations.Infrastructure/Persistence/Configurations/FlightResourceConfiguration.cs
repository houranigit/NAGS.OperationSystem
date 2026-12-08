using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;
using MasterData.Contracts.Resources;
using Operations.Domain.Flights;

namespace Operations.Infrastructure.Persistence.Configurations;

public sealed class FlightToolConfiguration : IEntityTypeConfiguration<FlightTool>
{
    public void Configure(EntityTypeBuilder<FlightTool> builder)
    {
        builder.ToTable("flight_tools", table => table.HasCheckConstraint(
            "CK_flight_tools_ResourceUsage",
            "([CalculationType] = 0 AND [Quantity] IS NOT NULL AND [Quantity] > 0 AND [FromUtc] IS NULL AND [ToUtc] IS NULL) OR ([CalculationType] = 1 AND [Quantity] IS NULL AND [FromUtc] IS NOT NULL AND ([ToUtc] IS NULL OR [ToUtc] >= [FromUtc]))"));
        builder.HasKey(t => new { t.FlightId, t.Id });
        builder.Property(t => t.Id).ValueGeneratedNever();
        builder.Property(t => t.Notes).HasMaxLength(2000);
        // EF-only index property shares the snapshot column; Tool owns the resource identity.
        builder.Property<Guid>("ToolId").HasColumnName("ToolId").IsRequired();
        builder.HasIndex(nameof(FlightTool.FlightId), "ToolId").IsUnique();

        builder.OwnsOne(t => t.Tool, tool =>
        {
            tool.Property(t => t.ToolId).HasColumnName("ToolId").IsRequired();
            tool.Property(t => t.Name).HasColumnName("ToolName").HasMaxLength(200).IsRequired();
            tool.Property(t => t.CalculationType).HasColumnName("CalculationType").HasConversion<int>()
                .HasDefaultValue(ResourceCalculationType.Duration).ValueGeneratedNever().IsRequired();
        });
        builder.Navigation(t => t.Tool).IsRequired();

        builder.OwnsOne(t => t.Usage, usage =>
        {
            usage.Property(u => u.Quantity).HasColumnName("Quantity").HasPrecision(18, 2);
            usage.Property(u => u.FromUtc).HasColumnName("FromUtc");
            usage.Property(u => u.ToUtc).HasColumnName("ToUtc");
            usage.Ignore(u => u.CalculationType);
        });
        builder.Navigation(t => t.Usage).IsRequired();
    }
}

public sealed class FlightMaterialConfiguration : IEntityTypeConfiguration<FlightMaterial>
{
    public void Configure(EntityTypeBuilder<FlightMaterial> builder)
    {
        builder.ToTable("flight_materials", table => table.HasCheckConstraint(
            "CK_flight_materials_ResourceUsage",
            "([CalculationType] = 0 AND [Quantity] IS NOT NULL AND [Quantity] > 0 AND [FromUtc] IS NULL AND [ToUtc] IS NULL) OR ([CalculationType] = 1 AND [Quantity] IS NULL AND [FromUtc] IS NOT NULL AND ([ToUtc] IS NULL OR [ToUtc] >= [FromUtc]))"));
        builder.HasKey(m => new { m.FlightId, m.Id });
        builder.Property(m => m.Id).ValueGeneratedNever();
        builder.Property(m => m.Notes).HasMaxLength(2000);
        // EF-only index property shares the snapshot column; Material owns the resource identity.
        builder.Property<Guid>("MaterialId").HasColumnName("MaterialId").IsRequired();
        builder.HasIndex(nameof(FlightMaterial.FlightId), "MaterialId").IsUnique();

        builder.OwnsOne(m => m.Material, material =>
        {
            material.Property(m => m.MaterialId).HasColumnName("MaterialId").IsRequired();
            material.Property(m => m.Name).HasColumnName("MaterialName").HasMaxLength(200).IsRequired();
            material.Property(m => m.CalculationType).HasColumnName("CalculationType").HasConversion<int>()
                .HasDefaultValue(ResourceCalculationType.Quantity).ValueGeneratedNever().IsRequired();
        });
        builder.Navigation(m => m.Material).IsRequired();

        builder.OwnsOne(m => m.Usage, usage =>
        {
            usage.Property(u => u.Quantity).HasColumnName("Quantity").HasPrecision(18, 2);
            usage.Property(u => u.FromUtc).HasColumnName("FromUtc");
            usage.Property(u => u.ToUtc).HasColumnName("ToUtc");
            usage.Ignore(u => u.CalculationType);
        });
        builder.Navigation(m => m.Usage).IsRequired();
    }
}

public sealed class FlightGeneralSupportConfiguration : IEntityTypeConfiguration<FlightGeneralSupport>
{
    public void Configure(EntityTypeBuilder<FlightGeneralSupport> builder)
    {
        builder.ToTable("flight_general_supports", table => table.HasCheckConstraint(
            "CK_flight_general_supports_ResourceUsage",
            "([CalculationType] = 0 AND [Quantity] IS NOT NULL AND [Quantity] > 0 AND [FromUtc] IS NULL AND [ToUtc] IS NULL) OR ([CalculationType] = 1 AND [Quantity] IS NULL AND [FromUtc] IS NOT NULL AND ([ToUtc] IS NULL OR [ToUtc] >= [FromUtc]))"));
        builder.HasKey(g => new { g.FlightId, g.Id });
        builder.Property(g => g.Id).ValueGeneratedNever();
        builder.Property(g => g.Notes).HasMaxLength(2000);
        // EF-only index property shares the snapshot column; GeneralSupport owns the resource identity.
        builder.Property<Guid>("GeneralSupportId").HasColumnName("GeneralSupportId").IsRequired();
        builder.HasIndex(nameof(FlightGeneralSupport.FlightId), "GeneralSupportId").IsUnique();

        builder.OwnsOne(g => g.GeneralSupport, support =>
        {
            support.Property(g => g.GeneralSupportId).HasColumnName("GeneralSupportId").IsRequired();
            support.Property(g => g.Name).HasColumnName("GeneralSupportName").HasMaxLength(200).IsRequired();
            support.Property(g => g.CalculationType).HasColumnName("CalculationType").HasConversion<int>()
                .HasDefaultValue(ResourceCalculationType.Quantity).ValueGeneratedNever().IsRequired();
        });
        builder.Navigation(g => g.GeneralSupport).IsRequired();

        builder.OwnsOne(g => g.Usage, usage =>
        {
            usage.Property(u => u.Quantity).HasColumnName("Quantity").HasPrecision(18, 2);
            usage.Property(u => u.FromUtc).HasColumnName("FromUtc");
            usage.Property(u => u.ToUtc).HasColumnName("ToUtc");
            usage.Ignore(u => u.CalculationType);
        });
        builder.Navigation(g => g.Usage).IsRequired();
    }
}
