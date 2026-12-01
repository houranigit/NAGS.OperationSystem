namespace Operations.Domain.Authorization;

public static class OperationsPermissions
{
    public static class Dashboard
    {
        public const string ViewAnalytics = "operations.dashboard.view-analytics";
        public const string Export = "operations.dashboard.export";
    }

    public static class Flights
    {
        public const string View = "operations.flights.view";
        public const string Export = "operations.flights.export";
        public const string ViewStation = "operations.flights.view-station";
        public const string Schedule = "operations.flights.schedule";
        public const string Update = "operations.flights.update";
        public const string Delete = "operations.flights.delete";
        public const string Assign = "operations.flights.assign";
        public const string Invite = "operations.flights.invite";
        public const string Operate = "operations.flights.operate";
        public const string Approve = "operations.flights.approve";
    }
}
