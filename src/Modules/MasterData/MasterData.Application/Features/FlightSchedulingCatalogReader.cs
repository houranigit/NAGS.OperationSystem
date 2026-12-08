using BuildingBlocks.Application.Abstractions;
using MasterData.Application.Features.AircraftTypes;
using MasterData.Application.Features.Customers;
using MasterData.Application.Features.OperationTypes;
using MasterData.Application.Features.Services;
using MasterData.Application.Features.Stations;
using MasterData.Contracts.Readers;
using MasterData.Domain.Authorization;
using MediatR;

namespace MasterData.Application.Features;

public sealed class FlightSchedulingCatalogReader(IUserContext user, IPermissionRegistry permissions, ISender sender)
    : IFlightSchedulingCatalogReader
{
    public bool CanReadOptions => user.IsAuthenticated &&
        (CanRead(MasterDataPermissions.Reference.ViewOptions) ||
         CanRead(MasterDataPermissions.Stations.View) &&
         CanRead(MasterDataPermissions.Customers.View) &&
         CanRead(MasterDataPermissions.Services.View) &&
         CanRead(MasterDataPermissions.OperationTypes.View));

    public async Task<FlightSchedulingCatalog?> ReadAsync(CancellationToken cancellationToken)
    {
        if (!CanReadOptions)
            return null;

        var stations = await sender.Send(new GetActiveStationOptionsQuery(), cancellationToken);
        if (stations.IsFailure)
            return null;

        var customers = await sender.Send(new GetActiveCustomerOptionsQuery(), cancellationToken);
        if (customers.IsFailure)
            return null;

        var services = await sender.Send(new GetActiveServiceOptionsQuery(), cancellationToken);
        if (services.IsFailure)
            return null;

        var types = await sender.Send(new GetActiveOperationTypeOptionsQuery(), cancellationToken);
        if (types.IsFailure)
            return null;

        IReadOnlyList<FlightSchedulingAircraftType> aircraftTypes = [];
        if (CanRead(MasterDataPermissions.Reference.ViewOptions) || CanRead(MasterDataPermissions.AircraftTypes.View))
        {
            var aircraft = await sender.Send(new GetActiveAircraftTypeOptionsQuery(), cancellationToken);
            if (aircraft.IsFailure)
                return null;

            aircraftTypes = aircraft.Value.Select(type => new FlightSchedulingAircraftType(type.Id, type.Manufacturer.ToString(), type.Model)).ToArray();
        }

        return new FlightSchedulingCatalog(
            stations.Value.Select(station => new FlightSchedulingStation(station.Id, station.IataCode, station.Name, station.TimeZoneId)).ToArray(),
            customers.Value.Select(customer => new FlightSchedulingCustomer(customer.Id, customer.IataCode, customer.Name)).ToArray(),
            services.Value.Select(service => new FlightSchedulingOption(service.Id, service.Name)).ToArray(),
            types.Value.Select(type => new FlightSchedulingOption(type.Id, type.Name)).ToArray(),
            aircraftTypes);
    }

    private bool CanRead(string permission) => user.UserType is { } userType && user.HasPermission(permission) &&
        permissions.IsCompatibleWith(permission, userType);
}
