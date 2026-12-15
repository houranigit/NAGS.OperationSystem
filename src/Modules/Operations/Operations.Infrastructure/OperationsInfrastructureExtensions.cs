using BuildingBlocks.Contracts.Authorization;
using BuildingBlocks.Infrastructure.Auditing;
using BuildingBlocks.Infrastructure.Messaging;
using MasterData.Contracts.Readers;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Operations.Application.Abstractions;
using Operations.Application.Authorization;
using Operations.Application.Common;
using Operations.Application.Features.Flights;
using Operations.Contracts.Readers;
using Operations.Infrastructure.BackgroundJobs;
using Operations.Infrastructure.Persistence;
using Operations.Infrastructure.Readers;
using Quartz;

namespace Operations.Infrastructure;

public static class OperationsInfrastructureExtensions
{
    public static IServiceCollection AddOperationsModule(this IServiceCollection services, IConfiguration configuration)
    {
        var connectionString = configuration.GetConnectionString("Operations")
            ?? configuration.GetConnectionString("Default")
            ?? throw new InvalidOperationException("No 'Operations' or 'Default' connection string configured.");

        services.AddDbContext<OperationsDbContext>((sp, options) =>
        {
            options.UseSqlServer(connectionString, sql =>
                sql.MigrationsHistoryTable("__EFMigrationsHistory", OperationsDbContext.Schema));

            if (sp.GetService<AuditSaveChangesInterceptor>() is { } auditInterceptor)
                options.AddInterceptors(auditInterceptor);
        });

        services.AddScoped<IOperationsDbContext>(sp => sp.GetRequiredService<OperationsDbContext>());
        services.AddScoped<IDuplicateFlightReader, DuplicateFlightReader>();
        services.AddScoped<IFlightScheduleImportStore, FlightScheduleImportStore>();
        services.AddScoped<IOperationsScope, OperationsScope>();
        services.AddScoped<IMobileFlightScope, MobileFlightScope>();
        services.AddScoped<PortalFlightScope>();
        services.AddScoped<FlightWorkOrderPrintSource>();
        services.AddScoped<IFlightWorkOrderEmailQueue, FlightWorkOrderEmailQueue>();
        services.AddScoped<IStationFlightReportAccess, StationFlightReportAccess>();
        services.AddScoped<StationFlightReportEmailQueue>();
        services.AddScoped<MasterDataResolver>();
        services.AddScoped<IFlightReminderEligibilityReader, FlightReminderEligibilityReader>();

        // The host runs Quartz when outbox dispatch is enabled.
        services.Configure<QuartzOptions>(options =>
        {
            options.AddJob<StationFlightReportJob>(job => job.WithIdentity(StationFlightReportJob.Key));
            options.AddTrigger(trigger => trigger.ForJob(StationFlightReportJob.Key)
                .WithIdentity("station-flight-reports-trigger")
                .WithCronSchedule("0 * * * * ?"));
        });

        services.Configure<FlightReminderOptions>(configuration.GetSection(FlightReminderOptions.SectionName));
        services.AddHostedService<FlightReminderBackgroundService>();
        if (configuration.GetValue(FlightAutoCloseBackgroundService.EnabledKey, true))
            services.AddHostedService<FlightAutoCloseBackgroundService>();

        services.TryAddSingleton(TimeProvider.System);

        services.AddSingleton<IPermissionCatalog, OperationsPermissionCatalog>();
        services.AddModuleOutbox<OperationsDbContext>();
        services.AddIntegrationEventHandler<FlightFileCleanupRequested, FlightFileCleanupRequestedHandler>();

        return services;
    }

    public static async Task MigrateOperationsAsync(this IServiceProvider services, CancellationToken cancellationToken = default)
    {
        await using var scope = services.CreateAsyncScope();
        var db = scope.ServiceProvider.GetRequiredService<OperationsDbContext>();
        await db.Database.MigrateAsync(cancellationToken);
    }
}
