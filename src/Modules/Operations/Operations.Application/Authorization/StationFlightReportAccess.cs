using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Contracts.Authorization;
using MasterData.Contracts.Readers;
using Operations.Domain.Authorization;

namespace Operations.Application.Authorization;

public sealed class StationFlightReportAccess(IUserContext user) : IStationFlightReportAccess
{
    // MasterData checks station permissions and the caller's station scope separately.
    public bool CanManage => user.IsAuthenticated &&
        user.HasPermission(OperationsPermissions.Flights.View) &&
        user.HasPermission(OperationsPermissions.Flights.Export) &&
        (user.UserType == UserType.SystemAdministrator ||
            user.UserType == UserType.StationStaff && user.HasPermission(OperationsPermissions.Flights.ViewStation));
}
