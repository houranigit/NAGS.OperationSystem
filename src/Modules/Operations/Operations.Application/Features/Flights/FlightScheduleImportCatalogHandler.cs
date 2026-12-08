using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Domain.Results;
using MasterData.Contracts.Readers;
using Operations.Application.Authorization;
using Operations.Domain.Authorization;

namespace Operations.Application.Features.Flights;

public sealed class FlightScheduleImportCatalogHandler(
    IUserContext user,
    IOperationsScope scope,
    IFlightSchedulingCatalogReader masterData)
    : IQueryHandler<CheckFlightScheduleImportAccessQuery, bool>,
      IQueryHandler<GetFlightScheduleImportCatalogQuery, FlightScheduleImportCatalog>
{
    public async Task<Result<bool>> Handle(CheckFlightScheduleImportAccessQuery request, CancellationToken cancellationToken)
    {
        var access = await CheckAccessAsync(user, scope, masterData, cancellationToken);
        return access.IsFailure ? access.Error : true;
    }

    public async Task<Result<FlightScheduleImportCatalog>> Handle(
        GetFlightScheduleImportCatalogQuery request,
        CancellationToken cancellationToken)
    {
        var catalog = await ReadCatalogAsync(user, scope, masterData, cancellationToken);
        if (catalog.IsFailure)
            return catalog.Error;

        return new FlightScheduleImportCatalog(
            Options(catalog.Value.Stations.Select(station => new FlightScheduleImportOption(station.Id, station.IataCode))),
            Options(catalog.Value.Customers.Select(customer => new FlightScheduleImportOption(customer.Id, customer.Name))),
            Options(catalog.Value.Services.Select(service => new FlightScheduleImportOption(service.Id, service.Name))),
            Options(catalog.Value.OperationTypes.Select(type => new FlightScheduleImportOption(type.Id, type.Name))),
            Options(catalog.Value.AircraftTypes.Select(type => new FlightScheduleImportOption(type.Id, $"{type.Manufacturer} {type.Model}"))));
    }

    internal static async Task<Result<FlightSchedulingCatalog>> ReadCatalogAsync(
        IUserContext user,
        IOperationsScope scope,
        IFlightSchedulingCatalogReader masterData,
        CancellationToken cancellationToken)
    {
        var access = await CheckAccessAsync(user, scope, masterData, cancellationToken);
        if (access.IsFailure)
            return access.Error;

        var catalog = await masterData.ReadAsync(cancellationToken);
        if (catalog is null)
            return ReferenceAccessDenied();

        return catalog with
        {
            Stations = catalog.Stations.Where(station => access.Value.EnsureStation(station.Id).IsSuccess).ToArray()
        };
    }

    private static async Task<Result<OperationsScopeContext>> CheckAccessAsync(
        IUserContext user,
        IOperationsScope scope,
        IFlightSchedulingCatalogReader masterData,
        CancellationToken cancellationToken)
    {
        if (!user.HasPermission(OperationsPermissions.Flights.Schedule))
            return Error.Forbidden("You do not have permission to schedule flights.", "Operations.FlightImport.ScheduleForbidden");
        if (!masterData.CanReadOptions)
            return ReferenceAccessDenied();

        return await scope.ResolveForWriteAsync(cancellationToken);
    }

    private static Error ReferenceAccessDenied() => Error.Forbidden(
        "You do not have access to the reference options required to import a flight schedule.",
        "Operations.FlightImport.OptionsForbidden");

    private static IReadOnlyList<FlightScheduleImportOption> Options(IEnumerable<FlightScheduleImportOption> source)
    {
        var options = source.OrderBy(option => option.Label, StringComparer.OrdinalIgnoreCase).ThenBy(option => option.Id).ToArray();
        var counts = options.CountBy(option => option.Label, StringComparer.OrdinalIgnoreCase)
            .ToDictionary(StringComparer.OrdinalIgnoreCase);
        var assignedLabels = counts.Keys.ToHashSet(StringComparer.OrdinalIgnoreCase);

        for (var index = 0; index < options.Length; index++)
        {
            var option = options[index];
            if (counts[option.Label] == 1)
                continue;

            var suffix = $" [{option.Id:D}]";
            var label = option.Label + suffix;
            while (!assignedLabels.Add(label))
                label += suffix;
            options[index] = option with { Label = label };
        }

        return options;
    }
}
