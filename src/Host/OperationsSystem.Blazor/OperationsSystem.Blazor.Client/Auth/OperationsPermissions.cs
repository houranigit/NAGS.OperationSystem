namespace OperationsSystem.Blazor.Client.Auth;

/// <summary>
/// Client-side mirror of the Operations module permission names (the backend stays authoritative).
/// Used only to gate UI; the API enforces these on every request.
/// </summary>
public static class OperationsPermissions
{
    public const string DashboardAnalyticsView = "operations.dashboard.view-analytics";
    public const string DashboardExport = "operations.dashboard.export";
    public const string FlightsView = "operations.flights.view";
    public const string FlightsViewStation = "operations.flights.view-station";
    public const string FlightsSchedule = "operations.flights.schedule";
    public const string FlightsUpdate = "operations.flights.update";
    public const string FlightsDelete = "operations.flights.delete";
    public const string FlightsAssign = "operations.flights.assign";
    public const string FlightsOperate = "operations.flights.operate";
    public const string FlightsApprove = "operations.flights.approve";
    public const string FlightsExport = "operations.flights.export";
}
