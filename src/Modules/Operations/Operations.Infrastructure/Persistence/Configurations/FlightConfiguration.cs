using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;
using Operations.Domain.Flights;

namespace Operations.Infrastructure.Persistence.Configurations;

public sealed class FlightConfiguration : IEntityTypeConfiguration<Flight>
{
    public void Configure(EntityTypeBuilder<Flight> builder)
    {
        builder.ToTable("flights");
        builder.HasKey(f => f.Id);
        builder.Property(f => f.Id).ValueGeneratedNever();

        builder.Property(f => f.IsFlight).HasDefaultValue(true).ValueGeneratedNever();
        builder.Ignore(f => f.IsAdHoc);
        builder.Ignore(f => f.HasFlightResources);
        builder.Property(f => f.CreatedAtUtc).IsRequired();
        builder.Property(f => f.AdHocCreationFingerprint).HasMaxLength(64);
        builder.Property(f => f.RowVersion).IsRowVersion();
        builder.Property(f => f.ApprovalStatus);
        builder.Property(f => f.ApprovalNumber).HasMaxLength(20);
        builder.Property(f => f.ApprovedByDisplayName).HasMaxLength(Flight.MaxApproverDisplayNameLength);
        builder.Ignore(f => f.IsApprovalLocked);

        // Retain historical values in place. New writes only populate the three components.
        builder.Property<string?>("LegacyFlightNumber").HasColumnName("FlightNumber").HasMaxLength(12);
        builder.OwnsOne(f => f.FlightNumber, n =>
        {
            n.Ignore(p => p.Value);
            n.Property(p => p.CustomerCode).HasColumnName("CustomerCode").HasMaxLength(4).IsUnicode(false);
            n.Property(p => p.ArrivalFlightNumber).HasColumnName("ArrivalFlightNumber").HasMaxLength(12).IsUnicode(false);
            n.Property(p => p.DepartureFlightNumber).HasColumnName("DepartureFlightNumber").HasMaxLength(12).IsUnicode(false);
        });

        builder.OwnsOne(f => f.Schedule, s =>
        {
            s.Property(p => p.Sta).HasColumnName("ScheduledArrivalUtc");
            s.Property(p => p.Std).HasColumnName("ScheduledDepartureUtc");
            s.Property(p => p.LocalDate).HasColumnName("ScheduledLocalDate");
        });

        builder.Navigation(f => f.Schedule).IsRequired();

        builder.OwnsOne(f => f.Customer, c =>
        {
            c.Property(p => p.CustomerId).HasColumnName("CustomerId").IsRequired();
            c.Property(p => p.IataCode).HasColumnName("CustomerIataCode").HasMaxLength(3);
            c.Property(p => p.Name).HasColumnName("CustomerName").HasMaxLength(200).IsRequired();
        });

        builder.OwnsOne(f => f.Station, s =>
        {
            s.Property(p => p.StationId).HasColumnName("StationId").IsRequired();
            s.Property(p => p.IataCode).HasColumnName("StationIataCode").HasMaxLength(3).IsRequired();
            s.Property(p => p.Name).HasColumnName("StationName").HasMaxLength(150).IsRequired();
        });

        builder.OwnsOne(f => f.OperationType, o =>
        {
            o.Property(p => p.OperationTypeId).HasColumnName("OperationTypeId").IsRequired();
            o.Property(p => p.Name).HasColumnName("OperationTypeName").HasMaxLength(100).IsRequired();
        });

        builder.OwnsOne(f => f.AircraftType, a =>
        {
            a.Property(p => p.AircraftTypeId).HasColumnName("AircraftTypeId");
            a.Property(p => p.Manufacturer).HasColumnName("AircraftManufacturer").HasMaxLength(100);
            a.Property(p => p.Model).HasColumnName("AircraftModel").HasMaxLength(50);
        });

        builder.HasMany(f => f.PlannedServices).WithOne().HasForeignKey(s => s.FlightId).OnDelete(DeleteBehavior.Cascade);
        builder.HasMany(f => f.AssignedEmployees).WithOne().HasForeignKey(e => e.FlightId).OnDelete(DeleteBehavior.Cascade);
        builder.HasMany(f => f.ArrivalSubmissions).WithOne().HasForeignKey(a => a.FlightId).OnDelete(DeleteBehavior.Cascade);
        builder.HasMany(f => f.DepartureSubmissions).WithOne().HasForeignKey(d => d.FlightId).OnDelete(DeleteBehavior.Cascade);
        builder.HasMany(f => f.CancellationSubmissions).WithOne().HasForeignKey(c => c.FlightId).OnDelete(DeleteBehavior.Cascade);
        builder.HasMany(f => f.ServiceRecords).WithOne().HasForeignKey(s => s.FlightId).OnDelete(DeleteBehavior.Cascade);
        builder.Navigation(f => f.ServiceRecords).HasField("_services");
        builder.HasMany(f => f.TaskRecords).WithOne().HasForeignKey(t => t.FlightId).OnDelete(DeleteBehavior.Cascade);
        builder.Navigation(f => f.TaskRecords).HasField("_tasks");
        builder.HasMany(f => f.ReturnToRamps).WithOne().HasForeignKey(r => r.FlightId).OnDelete(DeleteBehavior.Cascade);
        builder.HasMany(f => f.Tools).WithOne().HasForeignKey(item => item.FlightId).OnDelete(DeleteBehavior.Cascade);
        builder.HasMany(f => f.Materials).WithOne().HasForeignKey(item => item.FlightId).OnDelete(DeleteBehavior.Cascade);
        builder.HasMany(f => f.GeneralSupports).WithOne().HasForeignKey(item => item.FlightId).OnDelete(DeleteBehavior.Cascade);
        builder.Property(f => f.LastReturnToRampSequence).IsRequired();
        builder.Ignore(f => f.Services);
        builder.Ignore(f => f.Tasks);

        builder.Ignore(f => f.IsPerLanding);
        builder.Ignore(f => f.DomainEvents);
    }
}

public sealed class FlightAssignedEmployeeConfiguration : IEntityTypeConfiguration<FlightAssignedEmployee>
{
    public void Configure(EntityTypeBuilder<FlightAssignedEmployee> builder)
    {
        builder.ToTable("flight_assigned_employees");
        builder.HasKey(e => e.Id);
        builder.Property(e => e.Id).ValueGeneratedNever();
        builder.Property(e => e.FlightId).IsRequired();

        builder.OwnsOne(e => e.Employee, s =>
        {
            s.Property(x => x.StaffMemberId).HasColumnName("StaffMemberId").IsRequired();
            s.Property(x => x.FullName).HasColumnName("StaffFullName").HasMaxLength(200).IsRequired();
            s.Property(x => x.EmployeeId).HasColumnName("StaffEmployeeId").HasMaxLength(50).IsRequired();
        });

        builder.HasIndex(e => e.FlightId);
    }
}

public sealed class PlannedServiceConfiguration : IEntityTypeConfiguration<PlannedService>
{
    public void Configure(EntityTypeBuilder<PlannedService> builder)
    {
        builder.ToTable("flight_planned_services");
        builder.HasKey(s => s.Id);
        builder.Property(s => s.Id).ValueGeneratedNever();
        builder.Property(s => s.FlightId).IsRequired();
        builder.OwnsOne(s => s.Service, service =>
        {
            service.Property(s => s.ServiceId).HasColumnName("ServiceId").IsRequired();
            service.Property(s => s.Name).HasColumnName("ServiceName").HasMaxLength(200).IsRequired();
        });
        builder.HasIndex(s => s.FlightId);
        builder.Ignore(s => s.IsAircraftPerLanding);
    }
}
