using BuildingBlocks.Contracts.Authorization;
using Operations.Domain.Authorization;
using static BuildingBlocks.Contracts.Authorization.UserType;

namespace Operations.Application.Authorization;

public sealed class OperationsPermissionCatalog : IPermissionCatalog
{
    private static readonly UserType[] AdminAndStation = [SystemAdministrator, StationStaff];
    private static readonly UserType[] AdminStationViewer = [SystemAdministrator, StationStaff, ViewerOnly];

    public string Module => "operations";

    public IReadOnlyList<PermissionDescriptor> Permissions { get; } =
    [
        new(OperationsPermissions.Dashboard.ViewAnalytics, AdminStationViewer, GrantsPortalPage: true),
        new(OperationsPermissions.Dashboard.Export, AdminStationViewer),
        new(OperationsPermissions.Flights.View, AdminStationViewer, GrantsPortalPage: true),
        new(OperationsPermissions.Flights.Export, AdminStationViewer),
        new(OperationsPermissions.Flights.ViewStation, AdminAndStation),
        new(OperationsPermissions.Flights.Schedule, AdminAndStation),
        new(OperationsPermissions.Flights.Update, AdminAndStation),
        new(OperationsPermissions.Flights.Delete, AdminAndStation),
        new(OperationsPermissions.Flights.Assign, AdminAndStation),
        new(OperationsPermissions.Flights.Invite, AdminAndStation),
        new(OperationsPermissions.Flights.Operate, AdminAndStation),
        new(OperationsPermissions.Flights.Approve, AdminAndStation),
    ];
}
