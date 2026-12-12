using MasterData.Contracts.Seeding;
using Operations.Application.Authorization;
using Operations.Domain.Flights;

namespace Operations.Application.Features.Flights;

/// <summary>Regular-flight discovery and roster metadata. Work permissions are independent of assignment.</summary>
internal static class FlightSearchPolicy
{
    internal static IQueryable<Flight> ApplyRegularVisibility(IQueryable<Flight> flights, Guid stationId, DateTimeOffset asOfUtc) =>
        MobileFlightQuery.ApplyStationVisibility(flights, stationId, asOfUtc).Where(flight =>
            flight.IsFlight && flight.OperationType!.OperationTypeId != WellKnownMasterDataIds.AdHocOperationType &&
            !flight.PlannedServices.Any(item => item.Service.ServiceId == WellKnownMasterDataIds.AircraftPerLandingService));

    internal static IQueryable<Flight> ApplyPortalScope(IQueryable<Flight> flights, OperationsScopeContext portal, DateTimeOffset asOfUtc)
    {
        var existing = FlightListQuery.ApplyPortalVisibility(flights, portal);
        if (portal.HasGlobalReadAccess || portal.CanViewStationWide || portal.StationId is not { } stationId || portal.StaffMemberId is null)
            return existing;

        var existingIds = existing.Select(flight => flight.Id);
        var searchIds = ApplyRegularVisibility(flights, stationId, asOfUtc).Select(flight => flight.Id);
        return flights.Where(flight => existingIds.Contains(flight.Id) || searchIds.Contains(flight.Id));
    }

    internal static bool IsUnassignedRegular(Flight flight, Guid staffId) => flight.IsFlight && !flight.IsPerLanding && !flight.IsAdHoc &&
        !flight.AssignedEmployees.Any(item => item.Employee.StaffMemberId == staffId);
}
