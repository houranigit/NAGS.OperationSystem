namespace OperationsSystem.Blazor.Client.Localization;

/// <summary>
/// Centralized user-facing strings resolved from embedded EN/AR .resx resources.
/// </summary>
public static class UiStrings
{
    public static class App
    {
        public static string Name => UiText.Get("App.Name", "Operations System");
        public static string Portal => UiText.Get("App.Portal", "");
        public static string Version => UiText.Get("App.Version", "v2.0.15");
    }

    public static class Common
    {
        public static string Loading => UiText.Get("Common.Loading", "Loading...");
        public static string Save => UiText.Get("Common.Save", "Save");
        public static string Cancel => UiText.Get("Common.Cancel", "Cancel");
        public static string Create => UiText.Get("Common.Create", "Create");
        public static string Delete => UiText.Get("Common.Delete", "Delete");
        public static string Edit => UiText.Get("Common.Edit", "Edit");
        public static string Close => UiText.Get("Common.Close", "Close");
        public static string Confirm => UiText.Get("Common.Confirm", "Confirm");
        public static string Search => UiText.Get("Common.Search", "Search");
        public static string Actions => UiText.Get("Common.Actions", "Actions");
        public static string MoreActions => UiText.Get("Common.MoreActions", "More actions");
        public static string Open => UiText.Get("Common.Open", "Open");
        public static string Manage => UiText.Get("Common.Manage", "Manage");
        public static string Back => UiText.Get("Common.Back", "Back");
        public static string Yes => UiText.Get("Common.Yes", "Yes");
        public static string No => UiText.Get("Common.No", "No");
        public static string NoData => UiText.Get("Common.NoData", "No data to display.");
        public static string ItemsPerPage => UiText.Get("Common.ItemsPerPage", "Rows per page");
        public static string RecordTotal(int count) => string.Format(
            count == 1 ? UiText.Get("Common.RecordTotalOne", "{0:N0} record") : UiText.Get("Common.RecordTotalMany", "{0:N0} records"),
            count);
        public static string SomethingWentWrong => UiText.Get("Common.SomethingWentWrong", "Something went wrong. Please try again.");
        public static string SignOut => UiText.Get("Common.SignOut", "Sign out");
        public static string Refresh => UiText.Get("Common.Refresh", "Refresh");
        public static string Details => UiText.Get("Common.Details", "Details");
        public static string Overview => UiText.Get("Common.Overview", "Overview");
        public static string Name => UiText.Get("Common.Name", "Name");
        public static string ViewAll => UiText.Get("Common.ViewAll", "View all");
        public static string Copy => UiText.Get("Common.Copy", "Copy");
        public static string Copied => UiText.Get("Common.Copied", "Copied to clipboard");
        public static string JustNow => UiText.Get("Common.JustNow", "Just now");
        public static string MinutesAgo => UiText.Get("Common.MinutesAgo", "{0}m ago");
        public static string HoursAgo => UiText.Get("Common.HoursAgo", "{0}h ago");
        public static string DaysAgo => UiText.Get("Common.DaysAgo", "{0}d ago");
        public static string None => UiText.Get("Common.None", "-");
        public static string Clear => UiText.Get("Common.Clear", "Clear");
    }

    public static class Flights
    {
        public static string FlightsPage => UiText.Get("Flights.FlightsPage", "Flights");
        public static string WorkOrdersPage => UiText.Get("Flights.WorkOrdersPage", "Work Orders");
        public static string SearchFlights => UiText.Get("Flights.SearchFlights", "Search flights");
        public static string SearchWorkOrders => UiText.Get("Flights.SearchWorkOrders", "Search work orders");
        public static string NonFlight => UiText.Get("Flights.NonFlight", "Non-flight");
        public static string StationLocalTime => UiText.Get("Flights.StationLocalTime", "Station local time");
        public static string CreateWorkOrder => UiText.Get("Flights.CreateWorkOrder", "Create Work Order");
        public static string OpenWorkOrder => UiText.Get("Flights.OpenWorkOrder", "Open Work Order");
        public static string WorkOrderLoadFailed => UiText.Get("Flights.WorkOrderLoadFailed", "Could not load this work order. Try again.");
        public static string WorkOrderUnavailable => UiText.Get("Flights.WorkOrderUnavailable", "A work order is unavailable for this flight.");
        public static string Pages => UiText.Get("Flights.Pages", "Result pages");
        public static string PreviousPage => UiText.Get("Flights.PreviousPage", "Previous");
        public static string NextPage => UiText.Get("Flights.NextPage", "Next");
        public static string PageOf(int page, int count) =>
            string.Format(UiText.Get("Flights.PageOf", "Page {0} of {1}"), page, count);
        public static string Select => UiText.Get("Flights.Select", "Select");
        public static string SelectPage => UiText.Get("Flights.SelectPage", "Select all on this page");
        public static string SelectionCount(int count) => string.Format(UiText.Get("Flights.SelectionCount", "{0} selected"), count);
        public static string DeleteSelection => UiText.Get("Flights.DeleteSelection", "Delete selected flights?");
        public static string DeleteSelectionWarning => UiText.Get("Flights.DeleteSelectionWarning", "This will permanently delete the selected flights and their work records and attachments. This cannot be undone.");
        public static string SelectionDeleted => UiText.Get("Flights.SelectionDeleted", "Selected flights deleted");
        public static string DeleteFlight => UiText.Get("Flights.DeleteFlight", "Delete flight");
        public static string ConfirmDeleteFlight(string flightNumber, string station, string arrival) => string.Format(
            UiText.Get("Flights.ConfirmDeleteFlight", "Permanently delete flight {0} at {1}? Scheduled arrival is {2} local time."),
            flightNumber, station, arrival);
        public static string FlightDeleted => UiText.Get("Flights.FlightDeleted", "Flight deleted");
        public static string DeleteFlightFailed => UiText.Get("Flights.DeleteFlightFailed", "Could not confirm deletion. Refresh the list before trying again.");
        public static string Export => UiText.Get("Flights.Export", "Export");
        public static string Exporting => UiText.Get("Flights.Exporting", "Exporting…");
        public static string ExcelWorkbook => UiText.Get("Flights.ExcelWorkbook", "Excel workbook (.xlsx)");
        public static string CsvFile => UiText.Get("Flights.CsvFile", "CSV file (.csv)");
        public static string PdfReport => UiText.Get("Flights.PdfReport", "PDF report (.pdf)");
        public static string ExportBilling => UiText.Get("Flights.ExportBilling", "Export Billing");
        public static string ExportReady => UiText.Get("Flights.ExportReady", "Export ready");
        public static string ExportReadyDetail => UiText.Get("Flights.ExportReadyDetail", "{0} has been downloaded.");
        public static string ExportFailed => UiText.Get("Flights.ExportFailed", "Export failed");
        public static string ExportFailedDetail => UiText.Get("Flights.ExportFailedDetail", "The export could not be generated. Please try again.");
        public static string UnlockToUpdate => UiText.Get("Flights.UnlockToUpdate", "Unlock to update…");
        public static string ScheduledService => UiText.Get("Flights.ScheduledService", "Scheduled service");
        public static string AddScheduledServices(int count) => count == 1
            ? UiText.Get("Flights.AddScheduledService", "Add scheduled service")
            : UiText.Get("Flights.AddScheduledServices", "Add scheduled services");
        public static string DismissScheduledServices => UiText.Get("Flights.DismissScheduledServices", "Dismiss scheduled services notice");
        public static string UploadSignature => UiText.Get("Flights.UploadSignature", "Upload PNG signature");
        public static string ReplaceSignature => UiText.Get("Flights.ReplaceSignature", "Replace PNG signature");
        public static string DiscardSignature => UiText.Get("Flights.DiscardSignature", "Discard new signature");
        public static string ReadingSignature => UiText.Get("Flights.ReadingSignature", "Reading signature…");
        public static string DropSignatureOrBrowse => UiText.Get("Flights.DropSignatureOrBrowse", "Drag and drop or browse files");
        public static string SignatureUploadLimit => UiText.Get("Flights.SignatureUploadLimit", "Up to 2 MB");
        public static string InvalidSignatureFile => UiText.Get("Flights.InvalidSignatureFile", "Choose one PNG signature of at most 2 MB.");
        public static string NoSignature => UiText.Get("Flights.NoSignature", "No signature recorded.");
        public static string Customer => UiText.Get("Flights.Customer", "Customer");
        public static string FlightType => UiText.Get("Flights.FlightType", "Flight type");
        public static string TypeAll => UiText.Get("Flights.TypeAll", "All");
        public static string TypeScheduled => UiText.Get("Flights.TypeScheduled", "Scheduled");
        public static string TypePerLanding => UiText.Get("Flights.TypePerLanding", "Per Landing");
        public static string TypeOnCall => UiText.Get("Flights.TypeOnCall", "On Call");
        public static string WorkOrderDownloadReady => UiText.Get("Flights.WorkOrderDownloadReady", "Work order ready");
        public static string WorkOrderDownloadReadyDetail => UiText.Get("Flights.WorkOrderDownloadReadyDetail", "The approved work order has been downloaded.");
        public static string WorkOrderDownloadFailed => UiText.Get("Flights.WorkOrderDownloadFailed", "Work order download failed");
        public static string WorkOrderDownloadFailedDetail => UiText.Get("Flights.WorkOrderDownloadFailedDetail", "The approved work order could not be generated. Please try again.");
        public static string PrintWorkOrder => UiText.Get("Flights.PrintWorkOrder", "Print Work Order");
        public static string WorkOrderNumberLabel => UiText.Get("Flights.WorkOrderNumberLabel", "Work Order #");
        public static string ViewWorkOrder => UiText.Get("Flights.ViewWorkOrder", "View Work Order");
        public static string DeleteWorkOrder => UiText.Get("Flights.DeleteWorkOrder", "Delete Work Order");
        public static string ViewCancellationOrder => UiText.Get("Flights.ViewCancellationOrder", "View Cancellation Order");
        public static string ApproveCancellationOrder => UiText.Get("Flights.ApproveCancellationOrder", "Approve Cancellation Order");
        public static string UnlockCancellationOrder => UiText.Get("Flights.UnlockCancellationOrder", "Unlock Cancellation Order");
        public static string DeleteCancellationOrder => UiText.Get("Flights.DeleteCancellationOrder", "Delete Cancellation Order");
        public static string TypeAdHoc => UiText.Get("Flights.TypeAdHoc", "Ad Hoc");
        public static string WorkOrderTitle => UiText.Get("Flights.WorkOrderTitle", "Work Order");
        public static string ApproveWorkOrderTitle => UiText.Get("Flights.ApproveWorkOrderTitle", "Approve Work Order");
        public static string UnlockWorkOrderTitle => UiText.Get("Flights.UnlockWorkOrderTitle", "Unlock Work Order");
        public static string WorkOrderStep(int step, int total) =>
            string.Format(UiText.Get("Flights.WorkOrderStep", "Step {0} of {1}"), step, total);
        public static string AwaitingAta => UiText.Get("Flights.AwaitingAta", "Awaiting ATA");
        public static string AutoClosed => UiText.Get("Flights.AutoClosed", "Auto Closed");
        public static string AutoClosedSummary => UiText.Get("Flights.AutoClosedSummary", "This flight was closed and approved automatically.");
        public static string StaNow => UiText.Get("Flights.StaNow", "STA now");
        public static string StaIn(string duration) => string.Format(UiText.Get("Flights.StaIn", "STA in {0}"), duration);
        public static string StaAgo(string duration) => string.Format(UiText.Get("Flights.StaAgo", "STA {0} ago"), duration);
        public static string StaOn(string date) => string.Format(UiText.Get("Flights.StaOn", "STA {0}"), date);
        public static string OnGroundFor(string duration) => string.Format(UiText.Get("Flights.OnGroundFor", "On ground {0}"), duration);
        public static string OnGroundSince(string date) => string.Format(UiText.Get("Flights.OnGroundSince", "On ground since {0}"), date);
        public static string RtrFor(string duration) => string.Format(UiText.Get("Flights.RtrFor", "RTR {0}"), duration);
        public static string RtrSince(string date) => string.Format(UiText.Get("Flights.RtrSince", "RTR since {0}"), date);
        public static string DuplicateReview => UiText.Get("Flights.DuplicateReview", "Duplicate Flight Review");
        public static string NoDuplicates => UiText.Get("Flights.NoDuplicates", "No possible duplicate flights found.");
        public static string Finding => UiText.Get("Flights.Finding", "Finding");
        public static string Findings => UiText.Get("Flights.Findings", "Findings");
        public static string FindingNumber(int number) => string.Format(UiText.Get("Flights.FindingNumber", "Finding {0:N0}"), number);
        public static string SearchFindings => UiText.Get("Flights.SearchFindings", "Search flight number, customer or ID");
        public static string Match => UiText.Get("Flights.Match", "Match");
        public static string ExactSta => UiText.Get("Flights.ExactSta", "Exact STA");
        public static string NearbySta => UiText.Get("Flights.NearbySta", "±30 min");
        public static string ArrivalGap(string number) => string.Format(UiText.Get("Flights.ArrivalGap", "{0} min apart"), number);
        public static string ReviewWork => UiText.Get("Flights.ReviewWork", "Work");
        public static string HasWork => UiText.Get("Flights.HasWork", "Work recorded");
        public static string NoWork => UiText.Get("Flights.NoWork", "No work");
        public static string ReviewTimes => UiText.Get("Flights.ReviewTimes", "Local times");
        public static string PossibleDuplicate => UiText.Get("Flights.PossibleDuplicate", "Possible duplicate");
        public static string ProceedAnyway => UiText.Get("Flights.ProceedAnyway", "Proceed anyway");
        public static string TotalCount(int count) => string.Format(
            count == 1 ? UiText.Get("Flights.TotalOne", "{0:N0} flight") : UiText.Get("Flights.TotalMany", "{0:N0} flights"),
            count);
    }

    public static class FlightScheduleImport
    {
        public static string Title => UiText.Get("FlightScheduleImport.Title", "Import schedule");
        public static string MenuLabel => UiText.Get("FlightScheduleImport.MenuLabel", "More scheduling options");
        public static string Description => UiText.Get("FlightScheduleImport.Description", "Schedule flights for multiple customers and stations in one Excel workbook.");
        public static string TemplateHeading => UiText.Get("FlightScheduleImport.TemplateHeading", "Prepare the workbook");
        public static string TemplateDescription => UiText.Get("FlightScheduleImport.TemplateDescription", "Use the system template and enter station-local times in 24-hour format. Choose one service per Scheduled Services column. Copy the column to the right for each additional service.");
        public static string DownloadTemplate => UiText.Get("FlightScheduleImport.DownloadTemplate", "Download template");
        public static string Downloading => UiText.Get("FlightScheduleImport.Downloading", "Downloading…");
        public static string DownloadFailed => UiText.Get("FlightScheduleImport.DownloadFailed", "The template could not be downloaded. Try again.");
        public static string CompletedWorkbook => UiText.Get("FlightScheduleImport.CompletedWorkbook", "Completed workbook");
        public static string DropWorkbook => UiText.Get("FlightScheduleImport.DropWorkbook", "Drag and drop your workbook here");
        public static string ChooseWorkbook => UiText.Get("FlightScheduleImport.ChooseWorkbook", "Choose workbook");
        public static string ReplaceWorkbook => UiText.Get("FlightScheduleImport.ReplaceWorkbook", "Replace workbook");
        public static string FileHint => UiText.Get("FlightScheduleImport.FileHint", "Excel workbook (.xlsx) · Up to 5 MiB and 5,000 flights");
        public static string InvalidWorkbook => UiText.Get("FlightScheduleImport.InvalidWorkbook", "Choose one nonempty .xlsx workbook up to 5 MiB.");
        public static string ImportFlights => UiText.Get("FlightScheduleImport.ImportFlights", "Import flights");
        public static string Importing => UiText.Get("FlightScheduleImport.Importing", "Importing…");
        public static string ImportFailed => UiText.Get("FlightScheduleImport.ImportFailed", "The import could not be confirmed. Check the Flights list before trying again.");
        public static string ArrivalWarning => UiText.Get("FlightScheduleImport.ArrivalWarning", "Review arrivals within 30 minutes of another flight. Proceeding imports all eligible rows, including those with a warning.");
        public static string ErrorsHeading => UiText.Get("FlightScheduleImport.ErrorsHeading", "Review the workbook");
        public static string ErrorsDescription(string fileName) => string.Format(UiText.Get("FlightScheduleImport.ErrorsDescription", "Correct these issues in {0}, then upload the workbook again."), fileName);
        public static string Workbook => UiText.Get("FlightScheduleImport.Workbook", "Workbook");
        public static string Row(int row) => string.Format(UiText.Get("FlightScheduleImport.Row", "Row {0:N0}"), row);
        public static string RowColumn(int row, string column) => string.Format(UiText.Get("FlightScheduleImport.RowColumn", "Row {0:N0} · {1}"), row, column);
        public static string IssueRange(int start, int end, int total) => string.Format(UiText.Get("FlightScheduleImport.IssueRange", "Issues {0:N0}–{1:N0} of {2:N0}"), start, end, total);
        public static string Previous => UiText.Get("FlightScheduleImport.Previous", "Previous");
        public static string Next => UiText.Get("FlightScheduleImport.Next", "Next");
        public static string SuccessTitle => UiText.Get("FlightScheduleImport.SuccessTitle", "Schedule imported");
        public static string SuccessDetail(string flightCount) => string.Format(UiText.Get("FlightScheduleImport.SuccessDetail", "Scheduled {0}."), flightCount);
    }

    public static class FlightSchedulePreview
    {
        public static string View => UiText.Get("FlightSchedulePreview.View", "View");
        public static string Title => UiText.Get("FlightSchedulePreview.Title", "Flight schedule preview");
        public static string Description => UiText.Get("FlightSchedulePreview.Description", "Review the workbook before scheduling these flights.");
        public static string GridLabel => UiText.Get("FlightSchedulePreview.GridLabel", "Flight schedule preview rows");
        public static string Loading => UiText.Get("FlightSchedulePreview.Loading", "Checking workbook rows…");
        public static string LoadFailed => UiText.Get("FlightSchedulePreview.LoadFailed", "The workbook preview could not be opened. Check the file and try again.");
        public static string NoRows => UiText.Get("FlightSchedulePreview.NoRows", "Add at least one flight row to the workbook and upload it again.");
        public static string ExcelRow => UiText.Get("FlightSchedulePreview.ExcelRow", "Excel row");
        public static string AircraftType => UiText.Get("FlightSchedulePreview.AircraftType", "Aircraft type");
        public static string ArrivalDate => UiText.Get("FlightSchedulePreview.ArrivalDate", "Arrival date");
        public static string ArrivalTime => UiText.Get("FlightSchedulePreview.ArrivalTime", "Arrival time");
        public static string DepartureDate => UiText.Get("FlightSchedulePreview.DepartureDate", "Departure date");
        public static string DepartureTime => UiText.Get("FlightSchedulePreview.DepartureTime", "Departure time");
        public static string ScheduledServices => UiText.Get("FlightSchedulePreview.ScheduledServices", "Scheduled services");
        public static string ServiceSeparator => UiText.IsArabic ? "، " : ", ";
        public static string Ready => UiText.Get("FlightSchedulePreview.Ready", "Ready");
        public static string Imported => UiText.Get("FlightSchedulePreview.Imported", "Imported");
        public static string ImportReadyFlights => UiText.Get("FlightSchedulePreview.ImportReadyFlights", "Import ready flights");
        public static string NeedsCorrection => UiText.Get("FlightSchedulePreview.NeedsCorrection", "Needs correction");
        public static string TotalRows(int count) => string.Format(UiText.Get("FlightSchedulePreview.TotalRows", "Rows reviewed · {0:N0}"), count);
        public static string WarningRows(int count) => string.Format(UiText.Get("FlightSchedulePreview.WarningRows", "{0:N0} to review"), count);
        public static string ReadyRows(int count) => string.Format(UiText.Get("FlightSchedulePreview.ReadyRows", "{0:N0} ready"), count);
        public static string ImportedRows(int count) => string.Format(UiText.Get("FlightSchedulePreview.ImportedRows", "{0:N0} imported"), count);
        public static string FailedRows(int count) => string.Format(UiText.Get("FlightSchedulePreview.FailedRows", "{0:N0} to correct"), count);
        public static string PageSummary => UiText.Get("FlightSchedulePreview.PageSummary", "Page {0:N0} of {1:N0}");
        public static string Corrections => UiText.Get("FlightSchedulePreview.Corrections", "Fix the downloaded workbook and upload it on its own to import the remaining flights.");
        public static string DownloadFailedRows => UiText.Get("FlightSchedulePreview.DownloadFailedRows", "Download failed rows");
        public static string DownloadFailed => UiText.Get("FlightSchedulePreview.DownloadFailed", "The failed rows could not be downloaded. Try again.");
        public static string Back => UiText.Get("FlightSchedulePreview.Back", "Back");
    }

    public static class ReturnsToRamp
    {
        public static string Step(int sequence) => string.Format(UiText.Get("ReturnsToRamp.Step", "RTR #{0}"), sequence);
        public static string Title(int sequence) => string.Format(UiText.Get("ReturnsToRamp.Title", "Return to Ramp #{0}"), sequence);
        public static string Details => UiText.Get("ReturnsToRamp.Details", "RTR Details");
        public static string Add => UiText.Get("ReturnsToRamp.Add", "Add RTR");
        public static string OpenBlocksAdd => UiText.Get("ReturnsToRamp.OpenBlocksAdd", "Close the open return to ramp before adding another.");
        public static string CompleteDepartureBeforeAdd => UiText.Get("ReturnsToRamp.CompleteDepartureBeforeAdd", "Complete the flight departure details before adding an RTR.");
        public static string CompleteDepartureBeforeSave => UiText.Get("ReturnsToRamp.CompleteDepartureBeforeSave", "Complete the flight departure details before saving the RTR.");
        public static string ArrivalAfterFlightDeparture => UiText.Get("ReturnsToRamp.ArrivalAfterFlightDeparture", "The first RTR must arrive after the flight’s actual departure.");
        public static string ClosePrevious(int sequence) => string.Format(UiText.Get("ReturnsToRamp.ClosePrevious", "Close RTR #{0} before recording this arrival."), sequence);
        public static string ArrivalAfterPreviousDeparture(int sequence) => string.Format(UiText.Get("ReturnsToRamp.ArrivalAfterPreviousDeparture", "Arrival must be after the departure of RTR #{0}."), sequence);
        public static string DepartureBeforeNextArrival(int sequence) => string.Format(UiText.Get("ReturnsToRamp.DepartureBeforeNextArrival", "Departure must be before the arrival of RTR #{0}."), sequence);
        public static string FlightDepartureBeforeFirstArrival => UiText.Get("ReturnsToRamp.FlightDepartureBeforeFirstArrival", "Actual flight departure must be before the first RTR arrival.");
        public static string AddUnavailable => UiText.Get("ReturnsToRamp.AddUnavailable", "Add RTR is unavailable for this work order.");
        public static string Open => UiText.Get("ReturnsToRamp.Open", "Open");
        public static string Closed => UiText.Get("ReturnsToRamp.Closed", "Closed");
        public static string Draft => UiText.Get("ReturnsToRamp.Draft", "Draft");
        public static string Returned => UiText.Get("ReturnsToRamp.Returned", "Returned");
        public static string DepartedAt => UiText.Get("ReturnsToRamp.DepartedAt", "Departure");
        public static string AwaitingDeparture => UiText.Get("ReturnsToRamp.AwaitingDeparture", "Awaiting departure");
        public static string ReceivedBy => UiText.Get("ReturnsToRamp.ReceivedBy", "Received by");
        public static string HandledBy => UiText.Get("ReturnsToRamp.HandledBy", "Handled by");
        public static string CustomerSignature => UiText.Get("ReturnsToRamp.CustomerSignature", "Customer signature");
        public static string SignatureOnFile => UiText.Get("ReturnsToRamp.SignatureOnFile", "On file");
        public static string SignatureAttached => UiText.Get("ReturnsToRamp.SignatureAttached", "Attached");
        public static string SignatureNotRecorded => UiText.Get("ReturnsToRamp.SignatureNotRecorded", "Not recorded");
        public static string ArrivalRemarks => UiText.Get("ReturnsToRamp.ArrivalRemarks", "Arrival remarks");
        public static string DepartureRemarks => UiText.Get("ReturnsToRamp.DepartureRemarks", "Departure remarks");
    }

    public static class Notifications
    {
        public static string Title => UiText.Get("Notifications.Title", "Notifications");
        public static string Description => UiText.Get("Notifications.Description", "Invitations, reminders, and flight updates sent to your account.");
        public static string BellLabel => UiText.Get("Notifications.BellLabel", "Open notifications");
        public static string Recent => UiText.Get("Notifications.Recent", "Recent notifications");
        public static string MarkAllRead => UiText.Get("Notifications.MarkAllRead", "Mark all as read");
        public static string MarkRead => UiText.Get("Notifications.MarkRead", "Mark as read");
        public static string ViewAll => UiText.Get("Notifications.ViewAll", "View all notifications");
        public static string All => UiText.Get("Notifications.All", "All");
        public static string Unread => UiText.Get("Notifications.Unread", "Unread");
        public static string EmptyTitle => UiText.Get("Notifications.EmptyTitle", "You're all caught up");
        public static string EmptyDescription => UiText.Get("Notifications.EmptyDescription", "New notifications in this category will appear here.");
        public static string UnreadEmptyTitle => UiText.Get("Notifications.UnreadEmptyTitle", "No unread notifications");
        public static string UnreadEmptyDescription => UiText.Get("Notifications.UnreadEmptyDescription", "You've reviewed every notification in your inbox.");
        public static string LoadFailed => UiText.Get("Notifications.LoadFailed", "We couldn't load your notifications.");
        public static string LiveUnavailable => UiText.Get("Notifications.LiveUnavailable", "Recent notifications may be delayed. Refresh to try again.");
        public static string Archive => UiText.Get("Notifications.Archive", "Archive");
        public static string ArchiveAll => UiText.Get("Notifications.ArchiveAll", "Archive all");
        public static string ArchiveAllTitle => UiText.Get("Notifications.ArchiveAllTitle", "Archive all notifications?");
        public static string ArchiveAllConfirm => UiText.Get("Notifications.ArchiveAllConfirm", "This archives notifications in all tabs. Archived notifications remain in history.");
        public static string ActionFailed => UiText.Get("Notifications.ActionFailed", "The notification could not be updated. Please try again.");
        public static string OpenFlight => UiText.Get("Notifications.OpenFlight", "Open flight");
        public static string Categories => UiText.Get("Notifications.Categories", "Notification categories");
        public static string Invitations => UiText.Get("Notifications.Invitations", "Invitations");
        public static string Reminders => UiText.Get("Notifications.Reminders", "Reminders");
        public static string FlightUpdates => UiText.Get("Notifications.FlightUpdates", "Flight updates");
        public static string ScheduleUpdated => UiText.Get("Notifications.ScheduleUpdated", "Schedule changed");
        public static string FlightAssignment => UiText.Get("Notifications.FlightAssignment", "Flight assignment");
        public static string Previous => UiText.Get("Notifications.Previous", "Previous");
        public static string Next => UiText.Get("Notifications.Next", "Next");
        public static string NewCount => UiText.Get("Notifications.NewCount", "{0} new");
        public static string CachedDescription => UiText.Get("Notifications.CachedDescription", "Showing saved notifications. Read status will sync when connected.");
        public static string PageSummary => UiText.Get("Notifications.PageSummary", "Page {0} of {1}");
        public static string UnreadCount => UiText.Get("Notifications.UnreadCount", "{0} unread");
        public static string EmailPreferences => UiText.Get("Notifications.EmailPreferences", "Email");
        public static string WorkOrderEmailPreference => UiText.Get("Notifications.WorkOrderEmailPreference", "Email me submitted work orders");
        public static string WorkOrderEmailPreferenceHint => UiText.Get("Notifications.WorkOrderEmailPreferenceHint", "After each flight work submission or change you save, the latest Work Order PDF is emailed to {0}.");
        public static string EmailPreferenceLoadFailed => UiText.Get("Notifications.EmailPreferenceLoadFailed", "Could not load your current email preference. Refresh to try again.");
        public static string EmailPreferenceRefresh => UiText.Get("Notifications.EmailPreferenceRefresh", "Refresh setting");
        public static string EmailPreferenceSaveUnconfirmed => UiText.Get("Notifications.EmailPreferenceSaveUnconfirmed", "Could not confirm this change. The last confirmed setting is shown. Refresh to check the saved setting.");
    }

    public static AuthStrings Auth => new(UiText.CurrentLanguage);

    // Interactive Server sessions can render in different languages in the same process.
    public readonly struct AuthStrings(string language)
    {
        private string Get(string key, string fallback) => UiText.Get(key, fallback, language);

        public string AppName => Get("App.Name", "Operations System");
        public string SignInTitle => Get("Auth.SignInTitle", "Sign in");
        public string SignInSubtitle => Get("Auth.SignInSubtitle", "Use your portal account to continue.");
        public string Email => Get("Auth.Email", "Email");
        public string Password => Get("Auth.Password", "Password");
        public string ShowPassword => Get("Auth.ShowPassword", "Show password");
        public string HidePassword => Get("Auth.HidePassword", "Hide password");
        public string SignInButton => Get("Auth.SignInButton", "Sign in");
        public string CredentialsRequired => Get("Auth.CredentialsRequired", "Email and password are required.");
        public string InvalidCredentials => Get("Auth.InvalidCredentials", "The email or password is incorrect.");
        public string AccountLocked => Get("Auth.AccountLocked", "The account is temporarily locked. Please try again later.");
        public string SignInRateLimited => Get("Auth.SignInRateLimited", "Too many sign-in requests. Please wait a moment and try again.");
        public string SignInRetryAfter(int seconds) => string.Format(Get("Auth.SignInRetryAfter", "Too many sign-in requests. Try again in {0} seconds."), seconds);
        public string SignInConnection => Get("Auth.SignInConnection", "We couldn't reach the sign-in service. Check your connection and try again.");
        public string SignInTimeout => Get("Auth.SignInTimeout", "Sign-in timed out. Please try again.");
        public string SignInUnavailable => Get("Auth.SignInUnavailable", "Sign-in is temporarily unavailable. Please try again later.");
        public string SignInFailed => Get("Auth.SignInFailed", "We couldn't complete sign-in. Please contact your administrator.");
        public string SupportReference(string id) => string.Format(Get("Auth.SupportReference", "Support reference {0}"), id);
        public string MfaTitle => Get("Auth.MfaTitle", "Verification required");
        public string MfaSubtitle => Get("Auth.MfaSubtitle", "Enter an authenticator code or a recovery code to finish signing in.");
        public string MfaCode => Get("Auth.MfaCode", "Authenticator or recovery code");
        public string MfaCodeRequired => Get("Auth.MfaCodeRequired", "Enter the verification code.");
        public string VerifyMfaButton => Get("Auth.VerifyMfaButton", "Verify and sign in");
        public string BackToPassword => Get("Auth.BackToPassword", "Use a different account");
        public string InvalidMfaCode => Get("Auth.InvalidMfaCode", "The verification code is not valid.");
        public string ForgotPasswordLink => Get("Auth.ForgotPasswordLink", "Forgot password?");
        public string ForgotPasswordTitle => Get("Auth.ForgotPasswordTitle", "Reset your password");
        public string ForgotPasswordSubtitle => Get("Auth.ForgotPasswordSubtitle", "Enter your email and we will send reset instructions if the account exists.");
        public string ForgotPasswordButton => Get("Auth.ForgotPasswordButton", "Send reset link");
        public string ForgotPasswordSuccess => Get("Auth.ForgotPasswordSuccess", "If that account exists, a reset link has been sent.");
        public string EmailRequired => Get("Auth.EmailRequired", "Email is required.");
        public string ResetPasswordTitle => Get("Auth.ResetPasswordTitle", "Choose a new password");
        public string ResetPasswordSubtitle => Get("Auth.ResetPasswordSubtitle", "Use the reset link from your email to set a new password.");
        public string ResetPasswordButton => Get("Auth.ResetPasswordButton", "Reset password");
        public string ResetPasswordSuccess => Get("Auth.ResetPasswordSuccess", "Your password has been reset. You can sign in now.");
        public string ResetPasswordInvalidLink => Get("Auth.ResetPasswordInvalidLink", "The reset link is invalid or has expired.");
        public string ConfirmEmailChangeTitle => Get("Auth.ConfirmEmailChangeTitle", "Confirm email change");
        public string ConfirmEmailChangeSubtitle => Get("Auth.ConfirmEmailChangeSubtitle", "Confirm the new sign-in email for your portal account.");
        public string ConfirmEmailChangeButton => Get("Auth.ConfirmEmailChangeButton", "Confirm email");
        public string ConfirmEmailChangeSuccess => Get("Auth.ConfirmEmailChangeSuccess", "Your email address has been confirmed. You can sign in with the new address.");
        public string ConfirmEmailChangeInvalidLink => Get("Auth.ConfirmEmailChangeInvalidLink", "The email confirmation link is invalid or has expired.");
        public string ActivateTitle => Get("Auth.ActivateTitle", "Activate your account");
        public string ActivateSubtitle => Get("Auth.ActivateSubtitle", "Set a password to finish setting up your account.");
        public string ActivationToken => Get("Auth.ActivationToken", "Activation code");
        public string ActivationTokenRequired => Get("Auth.ActivationTokenRequired", "Activation code is required.");
        public string NewPassword => Get("Auth.NewPassword", "New password");
        public string ConfirmPassword => Get("Auth.ConfirmPassword", "Confirm password");
        public string ActivateButton => Get("Auth.ActivateButton", "Activate account");
        public string ActivationSuccess => Get("Auth.ActivationSuccess", "Your account is active. You can sign in now.");
        public string PasswordsDoNotMatch => Get("Auth.PasswordsDoNotMatch", "The passwords do not match.");
        public string PasswordTooShort => Get("Auth.PasswordTooShort", "Use at least 8 characters.");
        public string GoToSignIn => Get("Auth.GoToSignIn", "Go to sign in");
        public string BrandHeadline => Get("Auth.BrandHeadline", "Operations, under control.");
        public string BrandSubtext => Get("Auth.BrandSubtext", "Manage your people, roles, and access in one secure portal.");
        public string BrandPointAccess => Get("Auth.BrandPointAccess", "Granular role-based access control");
        public string BrandPointSessions => Get("Auth.BrandPointSessions", "Live session and device management");
        public string Copyright => Get("Auth.Copyright", "(c) 2026 Operations System. All rights reserved.");
    }

    public static class Nav
    {
        public static string Dashboard => UiText.Get("Nav.Dashboard", "Dashboard");
        public static string Home => UiText.Get("Nav.Home", "Home");
        public static string Breadcrumb => UiText.Get("Nav.Breadcrumb", "Breadcrumb");
        public static string Operations => UiText.Get("Nav.Operations", "Operations");
        public static string Users => UiText.Get("Nav.Users", "Users");
        public static string Roles => UiText.Get("Nav.Roles", "Roles");
        public static string Audit => UiText.Get("Nav.Audit", "Audit log");
        public static string Account => UiText.Get("Nav.Account", "Account");
        public static string Overview => UiText.Get("Nav.Overview", "Overview");
        public static string Administration => UiText.Get("Nav.Administration", "Administration");
        public static string MasterData => UiText.Get("Nav.MasterData", "Master data");
        public static string Countries => UiText.Get("Nav.Countries", "Countries");
        public static string ManpowerTypes => UiText.Get("Nav.ManpowerTypes", "Manpower types");
        public static string Licenses => UiText.Get("Nav.Licenses", "Licenses");
        public static string Services => UiText.Get("Nav.Services", "Services");
        public static string OperationTypes => UiText.Get("Nav.OperationTypes", "Operation types");
        public static string AircraftTypes => UiText.Get("Nav.AircraftTypes", "Aircraft types");
        public static string Tools => UiText.Get("Nav.Tools", "Tools");
        public static string Materials => UiText.Get("Nav.Materials", "Materials");
        public static string GeneralSupports => UiText.Get("Nav.GeneralSupports", "General supports");
        public static string Stations => UiText.Get("Nav.Stations", "Stations");
        public static string Customers => UiText.Get("Nav.Customers", "Customers");
        public static string StaffMembers => UiText.Get("Nav.StaffMembers", "Staff members");
        public static string UserManual => UiText.Get("Nav.UserManual", "User manual");
        public static string DownloadUserManual =>
            UiText.Get("Nav.DownloadUserManual", "Download manual");
        public static string Menu => UiText.Get("Nav.Menu", "Menu");
        public static string ToggleMenu => UiText.Get("Nav.ToggleMenu", "Toggle navigation");
        public static string Language => UiText.Get("Nav.Language", "Language");
    }

    public static class Audit
    {
        public static string Title => UiText.Get("Audit.Title", "Audit log");
        public static string Description => UiText.Get("Audit.Description", "Permanent, append-only history of business and security changes.");
        public static string When => UiText.Get("Audit.When", "When");
        public static string Actor => UiText.Get("Audit.Actor", "Actor");
        public static string System => UiText.Get("Audit.System", "System");
        public static string Module => UiText.Get("Audit.Module", "Module");
        public static string Entity => UiText.Get("Audit.Entity", "Entity");
        public static string Action => UiText.Get("Audit.Action", "Action");
        public static string Empty => UiText.Get("Audit.Empty", "No audit activity recorded yet.");
        public static string Changes => UiText.Get("Audit.Changes", "Field changes");
        public static string Field => UiText.Get("Audit.Field", "Field");
        public static string Before => UiText.Get("Audit.Before", "Before");
        public static string After => UiText.Get("Audit.After", "After");
        public static string NoChanges => UiText.Get("Audit.NoChanges", "No field-level changes were recorded for this entry.");
        public static string ActivityTitle => UiText.Get("Audit.ActivityTitle", "Recent activity");
        public static string HistoryTitle => UiText.Get("Audit.HistoryTitle", "History");
        public static string HistoryDescription => UiText.Get("Audit.HistoryDescription", "Changes made to this user account.");
        public static string ActivityDescription => UiText.Get("Audit.ActivityDescription", "Actions performed by this user across the system.");
        public static string HistoryEmpty => UiText.Get("Audit.HistoryEmpty", "No changes have been recorded for this user account yet.");
        public static string ActivityEmpty => UiText.Get("Audit.ActivityEmpty", "No actions have been recorded for this user yet.");
        public static string ViewDetails => UiText.Get("Audit.ViewDetails", "View");
        public static string DetailsTitle => UiText.Get("Audit.DetailsTitle", "Audit details");
        public static string CorrelationId => UiText.Get("Audit.CorrelationId", "Correlation ID");
        public static string Metadata => UiText.Get("Audit.Metadata", "Additional details");
    }

    public static class OperationsDashboard
    {
        public static string NavLabel => UiText.Get("OperationsDashboard.NavLabel", "Operations dashboard");
        public static string Title => UiText.Get("OperationsDashboard.Title", "Operations dashboard");
        public static string ExecutiveOverview => UiText.Get("OperationsDashboard.ExecutiveOverview", "Executive overview");
        public static string Description => UiText.Get("OperationsDashboard.Description", "Monitor flight activity, service delivery, and performance across your operational scope.");
        public static string RealtimeDescription => UiText.Get("OperationsDashboard.RealtimeDescription", "Operational changes appear here as they happen.");
        public static string LastUpdated => UiText.Get("OperationsDashboard.LastUpdated", "Last updated");
        public static string LiveConnected => UiText.Get("OperationsDashboard.LiveConnected", "Live connection");
        public static string LiveConnecting => UiText.Get("OperationsDashboard.LiveConnecting", "Connecting live");
        public static string TimeZoneReporting(string timeZoneId) => string.Format(
            UiText.Get("OperationsDashboard.TimeZoneReporting", "All times are shown in {0}"), timeZoneId);
        public static string TotalFlights => UiText.Get("OperationsDashboard.TotalFlights", "Total flights");
        public static string Refresh => UiText.Get("OperationsDashboard.Refresh", "Refresh data");
        public static string UpdatingDashboard => UiText.Get("OperationsDashboard.UpdatingDashboard", "Updating dashboard...");
        public static string GlobalFilter => UiText.Get("OperationsDashboard.GlobalFilter", "Global filter");
        public static string PeriodShortcuts => UiText.Get("OperationsDashboard.PeriodShortcuts", "Period shortcuts");
        public static string Today => UiText.Get("OperationsDashboard.Today", "Today");
        public static string LastMonth => UiText.Get("OperationsDashboard.LastMonth", "Last month");
        public static string LastThreeMonths => UiText.Get("OperationsDashboard.LastThreeMonths", "Last 3 months");
        public static string Max => UiText.Get("OperationsDashboard.Max", "Max");
        public static string AllAvailableHistory => UiText.Get("OperationsDashboard.AllAvailableHistory", "All available history");
        public static string DateMode => UiText.Get("OperationsDashboard.DateMode", "Date range");
        public static string Day => UiText.Get("OperationsDashboard.Day", "Day");
        public static string Range => UiText.Get("OperationsDashboard.Range", "Range");
        public static string SelectDay => UiText.Get("OperationsDashboard.SelectDay", "Select a day to update the dashboard.");
        public static string Date => UiText.Get("OperationsDashboard.Date", "Date");
        public static string FromDate => UiText.Get("OperationsDashboard.FromDate", "From date");
        public static string ToDate => UiText.Get("OperationsDashboard.ToDate", "To date");
        public static string Stations => UiText.Get("OperationsDashboard.Stations", "Stations");
        public static string AllStations => UiText.Get("OperationsDashboard.AllStations", "All stations");
        public static string Customers => UiText.Get("OperationsDashboard.Customers", "Customers");
        public static string AllCustomers => UiText.Get("OperationsDashboard.AllCustomers", "All customers");
        public static string PerformedServices => UiText.Get("OperationsDashboard.PerformedServices", "Performed services");
        public static string AllServices => UiText.Get("OperationsDashboard.AllServices", "All performed services");
        public static string ItemsSelected => UiText.Get("OperationsDashboard.ItemsSelected", "items selected");
        public static string ClearFilters => UiText.Get("OperationsDashboard.ClearFilters", "Clear filters");
        public static string DataUnavailable => UiText.Get("OperationsDashboard.DataUnavailable", "Dashboard data is currently unavailable.");
        public static string StaleWarning => UiText.Get("OperationsDashboard.StaleWarning", "We couldn't refresh the latest data. The last successful results remain displayed.");
        public static string Retry => UiText.Get("OperationsDashboard.Retry", "Retry");
        public static string FlightStatus => UiText.Get("OperationsDashboard.FlightStatus", "Flight status");
        public static string FlightsWithPerformedServices => UiText.Get("OperationsDashboard.FlightsWithPerformedServices", "Flights with performed services");
        public static string FlightDistribution => UiText.Get("OperationsDashboard.FlightDistribution", "Flight distribution");
        public static string StationDistribution => UiText.Get("OperationsDashboard.StationDistribution", "Flights by station");
        public static string StationDistributionDescription => UiText.Get("OperationsDashboard.StationDistributionDescription", "Each station's share of the matching flights.");
        public static string LandingMode => UiText.Get("OperationsDashboard.LandingMode", "Per Landing vs On Call");
        public static string LandingModeDescription => UiText.Get("OperationsDashboard.LandingModeDescription", "Landing mode for flights assigned to aircraft services.");
        public static string DesignatedFlights => UiText.Get("OperationsDashboard.DesignatedFlights", "Designated flights");
        public static string PerLanding => UiText.Get("OperationsDashboard.PerLanding", "Per Landing");
        public static string OnCall => UiText.Get("OperationsDashboard.OnCall", "On Call");
        public static string NoLandingModeFlights => UiText.Get("OperationsDashboard.NoLandingModeFlights", "No Per Landing or On Call flights match these filters.");
        public static string OperationTypeDistribution => UiText.Get("OperationsDashboard.OperationTypeDistribution", "Flights by operation type");
        public static string OperationTypeDistributionDescription => UiText.Get("OperationsDashboard.OperationTypeDistributionDescription", "Operation mix with Ad Hoc flights listed first.");
        public static string TopFourCustomers => UiText.Get("OperationsDashboard.TopFourCustomers", "Top 4 customers");
        public static string TopFourCustomersDescription => UiText.Get("OperationsDashboard.TopFourCustomersDescription", "Flight count and share for the leading four customers; all others are grouped.");
        public static string TopFourServices => UiText.Get("OperationsDashboard.TopFourServices", "Top 4 services");
        public static string TopFourServicesDescription => UiText.Get("OperationsDashboard.TopFourServicesDescription", "Flight usage for the leading four performed services; all others are grouped.");
        public static string NoMatchingActivity => UiText.Get("OperationsDashboard.NoMatchingActivity", "No activity matches the selected dashboard filters.");
        public static string Other => UiText.Get("OperationsDashboard.Other", "Other");
        public static string TotalServiceUses => UiText.Get("OperationsDashboard.TotalServiceUses", "Total service uses");
        public static string FlightTrends => UiText.Get("OperationsDashboard.FlightTrends", "Flight trends");
        public static string FlightTrendsDescription => UiText.Get("OperationsDashboard.FlightTrendsDescription", "Flight volume automatically grouped by hour, day, or month for the selected range.");
        public static string ZoomHint => UiText.Get("OperationsDashboard.ZoomHint", "Scroll to zoom · drag to pan");
        public static string NoTrendData => UiText.Get("OperationsDashboard.NoTrendData", "No flight data is available for this view.");
        public static string FlightRegister => UiText.Get("OperationsDashboard.FlightRegister", "Flight register");
        public static string FlightsTable => UiText.Get("OperationsDashboard.FlightsTable", "Flights");
        public static string FlightsTableDescription => UiText.Get("OperationsDashboard.FlightsTableDescription", "View-only flight records matching the active dashboard filters.");
        public static string TableUnavailable => UiText.Get("OperationsDashboard.TableUnavailable", "Flight records are currently unavailable.");
        public static string Flights => UiText.Get("OperationsDashboard.Flights", "Flights");
        public static string NoFlights => UiText.Get("OperationsDashboard.NoFlights", "No flights match the selected filters.");
        public static string Export => UiText.Get("OperationsDashboard.Export", "Export");
        public static string Exporting => UiText.Get("OperationsDashboard.Exporting", "Exporting...");
        public static string FlightNumber => UiText.Get("OperationsDashboard.FlightNumber", "Flight number");
        public static string Customer => UiText.Get("OperationsDashboard.Customer", "Customer");
        public static string Station => UiText.Get("OperationsDashboard.Station", "Station");
        public static string OperationType => UiText.Get("OperationsDashboard.OperationType", "Operation type");
        public static string Services => UiText.Get("OperationsDashboard.Services", "Services");
        public static string NoPerformedServices => UiText.Get("OperationsDashboard.NoPerformedServices", "No performed services");
        public static string Status => UiText.Get("OperationsDashboard.Status", "Status");
        public static string PeriodFormat => UiText.Get("OperationsDashboard.PeriodFormat", "{0} – {1}");
        public static string ExportReady => UiText.Get("OperationsDashboard.ExportReady", "Export ready");
        public static string ExportReadyDescription => UiText.Get("OperationsDashboard.ExportReadyDescription", "Your dashboard flight export has been downloaded.");
        public static string ExportFailed => UiText.Get("OperationsDashboard.ExportFailed", "Export failed");
        public static string ExportFailedDescription => UiText.Get("OperationsDashboard.ExportFailedDescription", "The dashboard flight export could not be generated. Please try again.");
    }

    public static class Account
    {
        public static string Title => UiText.Get("Account.Title", "Account");
        public static string Profile => UiText.Get("Account.Profile", "Profile");
        public static string Role => UiText.Get("Account.Role", "Role");
        public static string Permissions => UiText.Get("Account.Permissions", "Permissions");
        public static string DisplayName => UiText.Get("Account.DisplayName", "Display name");
        public static string ProfileUpdated => UiText.Get("Account.ProfileUpdated", "Your profile has been updated.");
        public static string ChangePassword => UiText.Get("Account.ChangePassword", "Change password");
        public static string CurrentPassword => UiText.Get("Account.CurrentPassword", "Current password");
        public static string PasswordChanged => UiText.Get("Account.PasswordChanged", "Your password has been changed. Please sign in again.");
        public static string Sessions => UiText.Get("Account.Sessions", "Sessions");
        public static string SessionsDescription => UiText.Get("Account.SessionsDescription", "Devices currently signed in with your account.");
        public static string ThisDevice => UiText.Get("Account.ThisDevice", "This device");
        public static string SignOutOthers => UiText.Get("Account.SignOutOthers", "Sign out other sessions");
        public static string RevokeSession => UiText.Get("Account.RevokeSession", "Revoke");
        public static string MfaTitle => UiText.Get("Account.MfaTitle", "Multi-factor authentication");
        public static string MfaRequiredHint => UiText.Get("Account.MfaRequiredHint", "This account must enroll MFA to meet administrator security requirements.");
        public static string MfaOptionalHint => UiText.Get("Account.MfaOptionalHint", "Add an authenticator app to protect this account.");
        public static string MfaEnabledHint => UiText.Get("Account.MfaEnabledHint", "MFA is enabled. Sign-in now requires an authenticator or recovery code.");
        public static string StartMfa => UiText.Get("Account.StartMfa", "Start MFA setup");
        public static string ConfirmMfa => UiText.Get("Account.ConfirmMfa", "Confirm MFA");
        public static string MfaSecret => UiText.Get("Account.MfaSecret", "Secret");
        public static string MfaOtpAuthUri => UiText.Get("Account.MfaOtpAuthUri", "Authenticator URI");
        public static string MfaEnrollmentHint => UiText.Get("Account.MfaEnrollmentHint", "Scan the QR code with your authenticator app, or enter the setup key manually, then confirm with the current code.");
        public static string MfaScanTitle => UiText.Get("Account.MfaScanTitle", "Scan QR code");
        public static string MfaScanHint => UiText.Get("Account.MfaScanHint", "Use Google Authenticator, Microsoft Authenticator, 1Password, or another TOTP app.");
        public static string MfaManualTitle => UiText.Get("Account.MfaManualTitle", "Enter setup key manually");
        public static string MfaManualHint => UiText.Get("Account.MfaManualHint", "Use this key only if you cannot scan the QR code.");
        public static string MfaEnabled => UiText.Get("Account.MfaEnabled", "MFA enabled.");
        public static string TurnOffMfa => UiText.Get("Account.TurnOffMfa", "Turn off MFA");
        public static string ConfirmDisableMfa => UiText.Get("Account.ConfirmDisableMfa", "Turn off MFA for this account? Future sign-ins will only require the password.");
        public static string MfaDisabled => UiText.Get("Account.MfaDisabled", "MFA turned off.");
        public static string RecoveryCodesTitle => UiText.Get("Account.RecoveryCodesTitle", "Save these recovery codes");
        public static string RecoveryCodesHint => UiText.Get("Account.RecoveryCodesHint", "Each code can be used once if you lose access to your authenticator app.");
    }

    public static class Users
    {
        public static string Title => UiText.Get("Users.Title", "Users");
        public static string Description => UiText.Get("Users.Description", "Invite, edit, and manage portal accounts.");
        public static string Invite => UiText.Get("Users.Invite", "Invite user");
        public static string Empty => UiText.Get("Users.Empty", "No users match your filters.");
        public static string CountLabel => UiText.Get("Users.CountLabel", "users");
        public static string SearchPlaceholder => UiText.Get("Users.SearchPlaceholder", "Search by name or email");
        public static string DisplayName => UiText.Get("Users.DisplayName", "Name");
        public static string Email => UiText.Get("Users.Email", "Email");
        public static string Status => UiText.Get("Users.Status", "Status");
        public static string Role => UiText.Get("Users.Role", "Role");
        public static string LastLogin => UiText.Get("Users.LastLogin", "Last login");
        public static string Created => UiText.Get("Users.Created", "Created");
        public static string AllStatuses => UiText.Get("Users.AllStatuses", "All statuses");
        public static string AllRoles => UiText.Get("Users.AllRoles", "All roles");
        public static string FilterByStatus => UiText.Get("Users.FilterByStatus", "All statuses");
        public static string FilterByUserType => UiText.Get("Users.FilterByUserType", "All types");
        public static string FilterByRole => UiText.Get("Users.FilterByRole", "All roles");
        public static string UserType => UiText.Get("Users.UserType", "Account type");
        public static string TypeSystemAdministrator => UiText.Get("Users.TypeSystemAdministrator", "System administrator");
        public static string TypeViewerOnly => UiText.Get("Users.TypeViewerOnly", "Viewer Only");
        public static string TypeStationStaff => UiText.Get("Users.TypeStationStaff", "Station staff");
        public static string TypeCustomerContact => UiText.Get("Users.TypeCustomerContact", "Customer contact");
        public static string Lock => UiText.Get("Users.Lock", "Lock");
        public static string Unlock => UiText.Get("Users.Unlock", "Unlock");
        public static string Suspend => UiText.Get("Users.Suspend", "Suspend");
        public static string RestoreAccess => UiText.Get("Users.RestoreAccess", "Restore access");
        public static string ResetMfa => UiText.Get("Users.ResetMfa", "Reset MFA");
        public static string Deactivate => UiText.Get("Users.Deactivate", "Deactivate");
        public static string ResendInvitation => UiText.Get("Users.ResendInvitation", "Resend invitation");
        public static string AssignRole => UiText.Get("Users.AssignRole", "Assign role");
        public static string ChangeAccess => UiText.Get("Users.ChangeAccess", "Change access");
        public static string LockedOut => UiText.Get("Users.LockedOut", "Locked out");
        public static string Never => UiText.Get("Users.Never", "Never");
        public static string InviteTitle => UiText.Get("Users.InviteTitle", "Invite a user");
        public static string InviteIntro => UiText.Get("Users.InviteIntro", "Send an invitation so this person can set up their portal account.");
        public static string InviteAdminNote => UiText.Get("Users.InviteAdminNote", "Direct invitations support System Administrator and Viewer Only accounts. Station staff and customer contacts are invited from their own records.");
        public static string DisplayNameRequired => UiText.Get("Users.DisplayNameRequired", "A display name is required.");
        public static string RoleRequired => UiText.Get("Users.RoleRequired", "Select a role to continue.");
        public static string NoAdminRoles => UiText.Get("Users.NoAdminRoles", "No System Administrator role is available.");
        public static string NoCompatibleRoles => UiText.Get("Users.NoCompatibleRoles", "No compatible role is available for this account type.");
        public static string InviteSuccess => UiText.Get("Users.InviteSuccess", "Invitation sent.");
        public static string InvitationDeliveryLabel => UiText.Get("Users.InvitationDeliveryLabel", "Invitation delivery status");
        public static string EditTitle => UiText.Get("Users.EditTitle", "Edit user");
        public static string AssignRoleTitle => UiText.Get("Users.AssignRoleTitle", "Assign role");
        public static string ChangeAccessTitle => UiText.Get("Users.ChangeAccessTitle", "Change access");
        public static string ChangeAccessIntro => UiText.Get("Users.ChangeAccessIntro", "Review and change the account type or role for {0}.");
        public static string CurrentAccess => UiText.Get("Users.CurrentAccess", "Current access");
        public static string NewAccess => UiText.Get("Users.NewAccess", "New access");
        public static string SelectRole => UiText.Get("Users.SelectRole", "Select a role");
        public static string LoadingCompatibleRoles => UiText.Get("Users.LoadingCompatibleRoles", "Loading compatible roles...");
        public static string RolesLoadFailed => UiText.Get("Users.RolesLoadFailed", "Roles could not be loaded");
        public static string RetryLoadingRoles => UiText.Get("Users.RetryLoadingRoles", "Retry");
        public static string NoCompatibleRolesHint => UiText.Get("Users.NoCompatibleRolesHint", "Create a compatible role before changing this user's access.");
        public static string ChangeAccountTypePermissionRequired => UiText.Get("Users.ChangeAccountTypePermissionRequired", "Your role can assign roles but cannot change this account's type.");
        public static string LinkedAccountTypeImmutable => UiText.Get("Users.LinkedAccountTypeImmutable", "This account type is linked to its MasterData record and cannot be changed here.");
        public static string ElevationWarning => UiText.Get("Users.ElevationWarning", "This promotes the user to System Administrator. The selected role may grant write and administrative permissions.");
        public static string DemotionWarning => UiText.Get("Users.DemotionWarning", "This removes administrative access and makes the account globally read-only. The last sign-in-capable holder of the protected System Administrator role cannot be changed.");
        public static string AccessChangeSessionWarning => UiText.Get("Users.AccessChangeSessionWarning", "Active sessions will be revoked so the new access takes effect. The user must sign in again.");
        public static string ConfirmAccessChange => UiText.Get("Users.ConfirmAccessChange", "Change {0}'s access to {1} with the {2} role? Active sessions will be signed out.");
        public static string CannotChangeOwnAccess => UiText.Get("Users.CannotChangeOwnAccess", "You cannot change your own account access.");
        public static string AccessChangeForbidden => UiText.Get("Users.AccessChangeForbidden", "You do not have permission to change this user's access.");
        public static string ChangeAccountTypeForbidden => UiText.Get("Users.ChangeAccountTypeForbidden", "You can assign a role, but you do not have permission to change the account type.");
        public static string AccountTypeTransitionNotAllowed => UiText.Get("Users.AccountTypeTransitionNotAllowed", "This account type cannot be changed to the selected type.");
        public static string LastAdministratorRequired => UiText.Get("Users.LastAdministratorRequired", "At least one sign-in-capable holder of the protected System Administrator role must remain.");
        public static string PermissionDelegationForbidden => UiText.Get("Users.PermissionDelegationForbidden", "You cannot assign a role that grants permissions you do not hold.");
        public static string ManagedRoleForbidden => UiText.Get("Users.ManagedRoleForbidden", "You cannot change this user because their current role grants permissions you do not hold.");
        public static string SelectedRoleUnavailable => UiText.Get("Users.SelectedRoleUnavailable", "The selected role is no longer available. The role list was refreshed; choose again.");
        public static string DeactivatedAccessImmutable => UiText.Get("Users.DeactivatedAccessImmutable", "Access cannot be changed for a deactivated account.");
        public static string AccessChangedConcurrently => UiText.Get("Users.AccessChangedConcurrently", "Another administrator changed this user. Close the dialog, reload the user, and review the latest access.");
        public static string AccessChangedSuccess => UiText.Get("Users.AccessChangedSuccess", "User access changed. Any active sessions were signed out.");
        public static string Delete => UiText.Get("Users.Delete", "Delete user");
        public static string ConfirmDelete => UiText.Get("Users.ConfirmDelete", "Delete the account for {0}? This signs them out and releases their login email. Their activity history stays available.");
        public static string DeleteSuccess => UiText.Get("Users.DeleteSuccess", "User deleted.");
        public static string DeleteChangedConcurrently => UiText.Get("Users.DeleteChangedConcurrently", "This account changed before it could be deleted. Review the latest details and try again.");
        public static string CannotDeleteSelf => UiText.Get("Users.CannotDeleteSelf", "You cannot delete your own account.");
        public static string StaffMember => UiText.Get("Users.StaffMember", "Staff member");
        public static string StationStaffSelectionStale => UiText.Get("Users.StationStaffSelectionStale", "The selected staff member is no longer available. Choose again.");
        public static string SelectStaffMember => UiText.Get("Users.SelectStaffMember", "Select a staff member");
        public static string NoStaffMemberMatch => UiText.Get("Users.NoStaffMemberMatch", "No available staff member has this login email at an active station.");
        public static string StaffDemotionWarning => UiText.Get("Users.StaffDemotionWarning", "This removes administrative access. The user will have access within the selected staff member’s station, subject to their role.");
        public static string StaffPromotionWarning => UiText.Get("Users.StaffPromotionWarning", "This grants administrator access and removes the account link from the staff record.");
        public static string StationAccessSuspended => UiText.Get("Users.StationAccessSuspended", "The account type changed and access was suspended because the staff member or station became unavailable.");
        public static string ConfirmStaffAccessChange => UiText.Get("Users.ConfirmStaffAccessChange", "Change {0} to {1} with the {2} role and link the account to {3}? Active sessions will be signed out.");
        public static string ConfirmStaffPromotion => UiText.Get("Users.ConfirmStaffPromotion", "Change {0} to {1} with the {2} role and unlink their staff record? Active sessions will be signed out.");
        public static string LoadingAccessOptions => UiText.Get("Users.LoadingAccessOptions", "Loading access options…");
        public static string AccessOptionsLoadFailed => UiText.Get("Users.AccessOptionsLoadFailed", "Access options could not be loaded.");
        public static string StationAccessPending => UiText.Get("Users.StationAccessPending", "The staff link and account access are being updated. You can close this window and check progress from Change access.");
        public static string StationAccessStatusUnavailable => UiText.Get("Users.StationAccessStatusUnavailable", "The latest status could not be loaded. Check the status again before submitting another change.");
        public static string StationAccessFailed => UiText.Get("Users.StationAccessFailed", "The staff access change could not be completed. Review the account and staff record before trying again.");
        public static string CheckAccessChangeStatus => UiText.Get("Users.CheckAccessChangeStatus", "Check status");
        public static string ConfirmDeactivate => UiText.Get("Users.ConfirmDeactivate", "Deactivate this user? They will be signed out of all sessions.");
        public static string ConfirmLock => UiText.Get("Users.ConfirmLock", "Lock this user out of signing in?");
        public static string ConfirmSuspend => UiText.Get("Users.ConfirmSuspend", "Suspend this user? They will lose access until restored.");
        public static string ConfirmRestoreAccess => UiText.Get("Users.ConfirmRestoreAccess", "Restore access for this user?");
        public static string ConfirmResetMfa => UiText.Get("Users.ConfirmResetMfa", "Reset MFA for this user? Active sessions will be revoked and they must enroll again.");
        public static string StatActiveSessions => UiText.Get("Users.StatActiveSessions", "Active sessions");
        public static string UserId => UiText.Get("Users.UserId", "User ID");
        public static string CopyId => UiText.Get("Users.CopyId", "Copy user ID");
        public static string CopyEmail => UiText.Get("Users.CopyEmail", "Copy email");
        public static string AccountStatus => UiText.Get("Users.AccountStatus", "Account status");
        public static string Permissions => UiText.Get("Users.Permissions", "Permissions");
        public static string Security => UiText.Get("Users.Security", "Security");
        public static string MemberSince => UiText.Get("Users.MemberSince", "Member since");
        public static string LastUpdated => UiText.Get("Users.LastUpdated", "Last updated");
        public static string LockStatus => UiText.Get("Users.LockStatus", "Lock status");
        public static string NotLocked => UiText.Get("Users.NotLocked", "Not locked");
        public static string LockedUntil => UiText.Get("Users.LockedUntil", "Locked until {0}");
        public static string LockedIndefinitely => UiText.Get("Users.LockedIndefinitely", "Locked indefinitely - manual unlock required");
        public static string AccessScope => UiText.Get("Users.AccessScope", "Access scope");
        public static string RecentDevice => UiText.Get("Users.RecentDevice", "Recent device");
        public static string Mfa => UiText.Get("Users.Mfa", "MFA");
        public static string MfaEnabled => UiText.Get("Users.MfaEnabled", "Enabled");
        public static string MfaRequired => UiText.Get("Users.MfaRequired", "Required");
        public static string MfaNotEnabled => UiText.Get("Users.MfaNotEnabled", "Not enabled");
        public static string StatusActiveDesc => UiText.Get("Users.StatusActiveDesc", "This account is active and can access all assigned resources.");
        public static string StatusInvitedDesc => UiText.Get("Users.StatusInvitedDesc", "This account has been invited and is awaiting activation.");
        public static string StatusSuspendedDesc => UiText.Get("Users.StatusSuspendedDesc", "This account is suspended and cannot sign in until access is restored.");
        public static string StatusDeactivatedDesc => UiText.Get("Users.StatusDeactivatedDesc", "This account is deactivated and cannot sign in.");
        public static string StatusLockedDesc => UiText.Get("Users.StatusLockedDesc", "This account is temporarily locked out of signing in.");
        public static string ScopeFullAccess => UiText.Get("Users.ScopeFullAccess", "Full system access");
        public static string ScopeGlobalRead => UiText.Get("Users.ScopeGlobalRead", "Global read-only access");
        public static string ScopeStation => UiText.Get("Users.ScopeStation", "Station-scoped access");
        public static string ScopeCustomer => UiText.Get("Users.ScopeCustomer", "Customer-scoped access");
    }

    public static class Roles
    {
        public static string Title => UiText.Get("Roles.Title", "Roles");
        public static string Description => UiText.Get("Roles.Description", "Define roles and the permissions they grant.");
        public static string Create => UiText.Get("Roles.Create", "New role");
        public static string Empty => UiText.Get("Roles.Empty", "No roles match your search.");
        public static string CountLabel => UiText.Get("Roles.CountLabel", "roles");
        public static string SearchPlaceholder => UiText.Get("Roles.SearchPlaceholder", "Search roles");
        public static string Name => UiText.Get("Roles.Name", "Name");
        public static string RoleDescription => UiText.Get("Roles.RoleDescription", "Description");
        public static string CompatibleUserType => UiText.Get("Roles.CompatibleUserType", "Account type");
        public static string System => UiText.Get("Roles.System", "System");
        public static string PermissionCount => UiText.Get("Roles.PermissionCount", "Permissions");
        public static string UserCount => UiText.Get("Roles.UserCount", "Users");
        public static string RoleType => UiText.Get("Roles.RoleType", "Type");
        public static string Custom => UiText.Get("Roles.Custom", "Custom");
        public static string NoDescription => UiText.Get("Roles.NoDescription", "No description");
        public static string CreateTitle => UiText.Get("Roles.CreateTitle", "Create role");
        public static string EditTitle => UiText.Get("Roles.EditTitle", "Edit role");
        public static string FormIntro => UiText.Get("Roles.FormIntro", "Name the role and choose which account type it applies to.");
        public static string Permissions => UiText.Get("Roles.Permissions", "Permissions");
        public static string PermissionsDescription => UiText.Get("Roles.PermissionsDescription", "Select the permissions this role grants.");
        public static string PermissionsSaved => UiText.Get("Roles.PermissionsSaved", "Permissions updated.");
        public static string ReferenceOptionsHint => UiText.Get("Roles.ReferenceOptionsHint", "Flight forms need reference lookups (dropdown options). Add the \"view-options\" permission under Reference so users of this role can load those forms.");
        public static string SystemRoleLocked => UiText.Get("Roles.SystemRoleLocked", "System roles cannot be edited or deleted.");
        public static string ConfirmDelete => UiText.Get("Roles.ConfirmDelete", "Delete this role? Users must not be assigned to it.");
        public static string Created => UiText.Get("Roles.Created", "Role created.");
        public static string Updated => UiText.Get("Roles.Updated", "Role updated.");
        public static string Deleted => UiText.Get("Roles.Deleted", "Role deleted.");
        public static string EditPermissions => UiText.Get("Roles.EditPermissions", "Edit permissions");
        public static string StepDetails => UiText.Get("Roles.StepDetails", "Role details");
        public static string StepPermissions => UiText.Get("Roles.StepPermissions", "Permissions");
        public static string RoleEditorSteps => UiText.Get("Roles.RoleEditorSteps", "Role editor steps");
        public static string RoleDetails => UiText.Get("Roles.RoleDetails", "Role details");
        public static string Previous => UiText.Get("Roles.Previous", "Back");
        public static string Next => UiText.Get("Roles.Next", "Next");
        public static string SaveChanges => UiText.Get("Roles.SaveChanges", "Save changes");
        public static string LoadingRoleEditor => UiText.Get("Roles.LoadingRoleEditor", "Loading role editor");
        public static string LoadingRoleEditorHint => UiText.Get("Roles.LoadingRoleEditorHint", "Preparing the role profile and compatible permission catalog.");
        public static string LoadingPermissions => UiText.Get("Roles.LoadingPermissions", "Loading permissions...");
        public static string PermissionsLoadFailed => UiText.Get("Roles.PermissionsLoadFailed", "The permission catalog could not be loaded.");
        public static string NameRequired => UiText.Get("Roles.NameRequired", "Enter a role name to continue.");
        public static string NameTooLong => UiText.Get("Roles.NameTooLong", "Role name must be 100 characters or fewer.");
        public static string DescriptionTooLong => UiText.Get("Roles.DescriptionTooLong", "Description must be 500 characters or fewer.");
        public static string AccountTypeHint => UiText.Get("Roles.AccountTypeHint", "The account type controls which permissions are compatible with this role.");
        public static string DetailsReadOnly => UiText.Get("Roles.DetailsReadOnly", "Role details are read-only");
        public static string DetailsReadOnlyHint => UiText.Get("Roles.DetailsReadOnlyHint", "Your account can manage this role's permissions but cannot rename or describe it.");
        public static string ConfigurePermissions => UiText.Get("Roles.ConfigurePermissions", "Configure access");
        public static string ConfigurePermissionsHint => UiText.Get("Roles.ConfigurePermissionsHint", "Choose the features and actions available to {0} accounts.");
        public static string OwnRolePermissionsLocked => UiText.Get("Roles.OwnRolePermissionsLocked", "Your own role is protected");
        public static string OwnRolePermissionsLockedHint => UiText.Get("Roles.OwnRolePermissionsLockedHint", "To prevent accidental lockout, another administrator must change this role's permissions.");
        public static string PermissionsReadOnly => UiText.Get("Roles.PermissionsReadOnly", "Permissions are read-only");
        public static string PermissionsReadOnlyHint => UiText.Get("Roles.PermissionsReadOnlyHint", "The manage permissions capability is required to change this access grant.");
        public static string PermissionChangeSecurityTitle => UiText.Get("Roles.PermissionChangeSecurityTitle", "Active access is refreshed securely");
        public static string PermissionChangeSecurityHint => UiText.Get("Roles.PermissionChangeSecurityHint", "Saving permission changes signs out active users assigned to this role so the new access takes effect immediately.");
        public static string DependentPermission => UiText.Get("Roles.DependentPermission", "Recommended supporting permission");
        public static string RoleOptionsHint => UiText.Get("Roles.RoleOptionsHint", "Role assignment and portal-access pickers also need View under Identity & access > Roles. Add it so administrators can load eligible roles.");
        public static string PermissionAccess => UiText.Get("Roles.PermissionAccess", "Permission access");
        public static string PermissionSelectionSummary => UiText.Get("Roles.PermissionSelectionSummary", "{0} of {1} permissions selected");
        public static string SearchPermissions => UiText.Get("Roles.SearchPermissions", "Search permissions or actions");
        public static string ExpandAll => UiText.Get("Roles.ExpandAll", "Expand all");
        public static string CollapseAll => UiText.Get("Roles.CollapseAll", "Collapse all");
        public static string SelectAll => UiText.Get("Roles.SelectAll", "Select all");
        public static string ClearAll => UiText.Get("Roles.ClearAll", "Clear all");
        public static string NoCompatiblePermissions => UiText.Get("Roles.NoCompatiblePermissions", "No compatible permissions");
        public static string NoCompatiblePermissionsHint => UiText.Get("Roles.NoCompatiblePermissionsHint", "There are no permissions available for this account type.");
        public static string NoPermissionResults => UiText.Get("Roles.NoPermissionResults", "No permissions found");
        public static string NoPermissionResultsHint => UiText.Get("Roles.NoPermissionResultsHint", "Try a different feature, resource, or action name.");
        public static string ResourceCount => UiText.Get("Roles.ResourceCount", "{0} feature groups");
        public static string SelectGroup => UiText.Get("Roles.SelectGroup", "Select all permissions in {0}");
        public static string ClearGroup => UiText.Get("Roles.ClearGroup", "Clear all permissions in {0}");
        public static string ModuleIdentity => UiText.Get("Roles.ModuleIdentity", "Identity & access");
        public static string ModuleOperations => UiText.Get("Roles.ModuleOperations", "Operations");
        public static string ModuleMasterData => UiText.Get("Roles.ModuleMasterData", "Master data");
        public static string ModuleAudit => UiText.Get("Roles.ModuleAudit", "Audit & compliance");
        public static string ModuleNotifications => UiText.Get("Roles.ModuleNotifications", "Notifications");
        public static string ActionResetMfa => UiText.Get("Roles.ActionResetMfa", "Reset MFA");
        public static string ActionViewOptions => UiText.Get("Roles.ActionViewOptions", "View form options");
        public static string ActionViewStation => UiText.Get("Roles.ActionViewStation", "View station flights");
        public static string ActionViewOthers => UiText.Get("Roles.ActionViewOthers", "View others' records");
        public static string ActionManageOthers => UiText.Get("Roles.ActionManageOthers", "Manage others' records");
        public static string ActionDeleteOthers => UiText.Get("Roles.ActionDeleteOthers", "Delete others' records");
        public static string ActionAssignRole => UiText.Get("Roles.ActionAssignRole", "Assign roles");
        public static string ActionManagePermissions => UiText.Get("Roles.ActionManagePermissions", "Manage permissions");
        public static string ActionGrantAccess => UiText.Get("Roles.ActionGrantAccess", "Grant portal access");
        public static string ActionRestoreAccess => UiText.Get("Roles.ActionRestoreAccess", "Restore access");
        public static string ResourceLabel(string resource, string fallback) =>
            UiText.Get($"Roles.Resource.{resource}", fallback);
        public static string ActionLabel(string action, string fallback) =>
            UiText.Get($"Roles.Action.{action}", fallback);
    }

    public static class Sessions
    {
        public static string Title => UiText.Get("Sessions.Title", "Sessions");
        public static string Created => UiText.Get("Sessions.Created", "Signed in");
        public static string Expires => UiText.Get("Sessions.Expires", "Expires");
        public static string Device => UiText.Get("Sessions.Device", "Device");
        public static string IpAddress => UiText.Get("Sessions.IpAddress", "IP address");
        public static string State => UiText.Get("Sessions.State", "State");
        public static string Active => UiText.Get("Sessions.Active", "Active");
        public static string Revoked => UiText.Get("Sessions.Revoked", "Revoked");
        public static string RevokeAll => UiText.Get("Sessions.RevokeAll", "Revoke all sessions");
        public static string Empty => UiText.Get("Sessions.Empty", "No sessions found.");
        public static string EmptyHint => UiText.Get("Sessions.EmptyHint", "Active devices for this user will appear here once they sign in.");
        public static string Current => UiText.Get("Sessions.Current", "Current");
        public static string Expired => UiText.Get("Sessions.Expired", "Expired");
        public static string Browser => UiText.Get("Sessions.Browser", "Browser");
        public static string LastActivity => UiText.Get("Sessions.LastActivity", "Signed in");
        public static string CurrentSession => UiText.Get("Sessions.CurrentSession", "Current session");
        public static string OtherSessions => UiText.Get("Sessions.OtherSessions", "Other sessions");
        public static string UnknownDevice => UiText.Get("Sessions.UnknownDevice", "Unknown device");
        public static string CurrentDeviceBadge => UiText.Get("Sessions.CurrentDeviceBadge", "Current device");
    }

    public static class Countries
    {
        public static string Title => UiText.Get("Countries.Title", "Countries");
        public static string Description => UiText.Get("Countries.Description", "Maintain the ISO country list used across the system.");
        public static string Create => UiText.Get("Countries.Create", "New country");
        public static string Empty => UiText.Get("Countries.Empty", "No countries match your filters.");
        public static string CountLabel => UiText.Get("Countries.CountLabel", "countries");
        public static string SearchPlaceholder => UiText.Get("Countries.SearchPlaceholder", "Search by name or code");
        public static string Name => UiText.Get("Countries.Name", "Name");
        public static string IsoCode => UiText.Get("Countries.IsoCode", "ISO code");
        public static string Status => UiText.Get("Countries.Status", "Status");
        public static string Active => UiText.Get("Countries.Active", "Active");
        public static string Inactive => UiText.Get("Countries.Inactive", "Inactive");
        public static string AllStatuses => UiText.Get("Countries.AllStatuses", "All statuses");
        public static string Activate => UiText.Get("Countries.Activate", "Activate");
        public static string Deactivate => UiText.Get("Countries.Deactivate", "Deactivate");
        public static string Created => UiText.Get("Countries.Created", "Created");
        public static string Updated => UiText.Get("Countries.Updated", "Updated");
        public static string CreateTitle => UiText.Get("Countries.CreateTitle", "Create country");
        public static string EditTitle => UiText.Get("Countries.EditTitle", "Edit country");
        public static string FormIntro => UiText.Get("Countries.FormIntro", "Maintain the country name and its ISO code.");
        public static string NameRequired => UiText.Get("Countries.NameRequired", "A country name is required.");
        public static string IsoCodeRequired => UiText.Get("Countries.IsoCodeRequired", "A 2-letter ISO code is required.");
        public static string SavedCreate => UiText.Get("Countries.SavedCreate", "Country created.");
        public static string SavedUpdate => UiText.Get("Countries.SavedUpdate", "Country updated.");
        public static string Activated => UiText.Get("Countries.Activated", "Country activated.");
        public static string Deactivated => UiText.Get("Countries.Deactivated", "Country deactivated.");
        public static string ConfirmDeactivate => UiText.Get("Countries.ConfirmDeactivate", "Deactivate this country? It will no longer be selectable.");
    }

    public static class ManpowerTypes
    {
        public static string Title => UiText.Get("ManpowerTypes.Title", "Manpower types");
        public static string Description => UiText.Get("ManpowerTypes.Description", "Classify staff members by the work they perform.");
        public static string Create => UiText.Get("ManpowerTypes.Create", "New manpower type");
        public static string Empty => UiText.Get("ManpowerTypes.Empty", "No manpower types match your filters.");
        public static string CountLabel => UiText.Get("ManpowerTypes.CountLabel", "manpower types");
        public static string SearchPlaceholder => UiText.Get("ManpowerTypes.SearchPlaceholder", "Search by name");
        public static string Name => UiText.Get("ManpowerTypes.Name", "Name");
        public static string ManpowerDescription => UiText.Get("ManpowerTypes.ManpowerDescription", "Description");
        public static string NoDescription => UiText.Get("ManpowerTypes.NoDescription", "No description");
        public static string Status => UiText.Get("ManpowerTypes.Status", "Status");
        public static string Active => UiText.Get("ManpowerTypes.Active", "Active");
        public static string Inactive => UiText.Get("ManpowerTypes.Inactive", "Inactive");
        public static string AllStatuses => UiText.Get("ManpowerTypes.AllStatuses", "All statuses");
        public static string Activate => UiText.Get("ManpowerTypes.Activate", "Activate");
        public static string Deactivate => UiText.Get("ManpowerTypes.Deactivate", "Deactivate");
        public static string Created => UiText.Get("ManpowerTypes.Created", "Created");
        public static string Updated => UiText.Get("ManpowerTypes.Updated", "Updated");
        public static string CreateTitle => UiText.Get("ManpowerTypes.CreateTitle", "Create manpower type");
        public static string EditTitle => UiText.Get("ManpowerTypes.EditTitle", "Edit manpower type");
        public static string FormIntro => UiText.Get("ManpowerTypes.FormIntro", "Name the manpower type and optionally describe it.");
        public static string NameRequired => UiText.Get("ManpowerTypes.NameRequired", "A name is required.");
        public static string SavedCreate => UiText.Get("ManpowerTypes.SavedCreate", "Manpower type created.");
        public static string SavedUpdate => UiText.Get("ManpowerTypes.SavedUpdate", "Manpower type updated.");
        public static string Activated => UiText.Get("ManpowerTypes.Activated", "Manpower type activated.");
        public static string Deactivated => UiText.Get("ManpowerTypes.Deactivated", "Manpower type deactivated.");
        public static string ConfirmDeactivate => UiText.Get("ManpowerTypes.ConfirmDeactivate", "Deactivate this manpower type? It will no longer be selectable.");
    }

    public static class Licenses
    {
        public static string Title => UiText.Get("Licenses.Title", "Licenses");
        public static string Description => UiText.Get("Licenses.Description", "Manage the licenses and certifications staff can hold.");
        public static string Create => UiText.Get("Licenses.Create", "New license");
        public static string Empty => UiText.Get("Licenses.Empty", "No licenses match your filters.");
        public static string CountLabel => UiText.Get("Licenses.CountLabel", "licenses");
        public static string SearchPlaceholder => UiText.Get("Licenses.SearchPlaceholder", "Search by code or name");
        public static string Code => UiText.Get("Licenses.Code", "Code");
        public static string Name => UiText.Get("Licenses.Name", "Name");
        public static string LicenseDescription => UiText.Get("Licenses.LicenseDescription", "Description");
        public static string NoDescription => UiText.Get("Licenses.NoDescription", "No description");
        public static string Status => UiText.Get("Licenses.Status", "Status");
        public static string Active => UiText.Get("Licenses.Active", "Active");
        public static string Inactive => UiText.Get("Licenses.Inactive", "Inactive");
        public static string AllStatuses => UiText.Get("Licenses.AllStatuses", "All statuses");
        public static string Activate => UiText.Get("Licenses.Activate", "Activate");
        public static string Deactivate => UiText.Get("Licenses.Deactivate", "Deactivate");
        public static string Created => UiText.Get("Licenses.Created", "Created");
        public static string Updated => UiText.Get("Licenses.Updated", "Updated");
        public static string CreateTitle => UiText.Get("Licenses.CreateTitle", "Create license");
        public static string EditTitle => UiText.Get("Licenses.EditTitle", "Edit license");
        public static string FormIntro => UiText.Get("Licenses.FormIntro", "Define the license code, name and an optional description.");
        public static string CodeRequired => UiText.Get("Licenses.CodeRequired", "A license code is required (2-10 letters or digits).");
        public static string NameRequired => UiText.Get("Licenses.NameRequired", "A license name is required.");
        public static string CodeImmutable => UiText.Get("Licenses.CodeImmutable", "The code cannot be changed after creation.");
        public static string SavedCreate => UiText.Get("Licenses.SavedCreate", "License created.");
        public static string SavedUpdate => UiText.Get("Licenses.SavedUpdate", "License updated.");
        public static string Activated => UiText.Get("Licenses.Activated", "License activated.");
        public static string Deactivated => UiText.Get("Licenses.Deactivated", "License deactivated.");
        public static string ConfirmDeactivate => UiText.Get("Licenses.ConfirmDeactivate", "Deactivate this license? It will no longer be selectable.");
    }

    public static class Stations
    {
        public static string Title => UiText.Get("Stations.Title", "Stations");
        public static string Description => UiText.Get("Stations.Description", "Manage the airport stations the operation works at.");
        public static string Create => UiText.Get("Stations.Create", "New station");
        public static string Empty => UiText.Get("Stations.Empty", "No stations match your filters.");
        public static string CountLabel => UiText.Get("Stations.CountLabel", "stations");
        public static string SearchPlaceholder => UiText.Get("Stations.SearchPlaceholder", "Filter stations");
        public static string IataCode => UiText.Get("Stations.IataCode", "IATA");
        public static string IcaoCode => UiText.Get("Stations.IcaoCode", "ICAO");
        public static string Name => UiText.Get("Stations.Name", "Name");
        public static string City => UiText.Get("Stations.City", "City");
        public static string TimeZone => UiText.Get("Stations.TimeZone", "Time zone");
        public static string Latitude => UiText.Get("Stations.Latitude", "Latitude");
        public static string Longitude => UiText.Get("Stations.Longitude", "Longitude");
        public static string Coordinates => UiText.Get("Stations.Coordinates", "Coordinates");
        public static string SelectTimeZone => UiText.Get("Stations.SelectTimeZone", "Select time zone");
        public static string TimeZoneRequired => UiText.Get("Stations.TimeZoneRequired", "Select a time zone.");
        public static string CoordinatesInvalid => UiText.Get("Stations.CoordinatesInvalid", "Enter both latitude (-90 to 90) and longitude (-180 to 180), or leave both empty.");
        public static string Country => UiText.Get("Stations.Country", "Country");
        public static string NoIcao => UiText.Get("Stations.NoIcao", "\u2014");
        public static string Status => UiText.Get("Stations.Status", "Status");
        public static string Active => UiText.Get("Stations.Active", "Active");
        public static string Inactive => UiText.Get("Stations.Inactive", "Inactive");
        public static string AllStatuses => UiText.Get("Stations.AllStatuses", "All statuses");
        public static string Activate => UiText.Get("Stations.Activate", "Activate");
        public static string Deactivate => UiText.Get("Stations.Deactivate", "Deactivate");
        public static string Created => UiText.Get("Stations.Created", "Created");
        public static string Updated => UiText.Get("Stations.Updated", "Updated");
        public static string CreateTitle => UiText.Get("Stations.CreateTitle", "Create station");
        public static string EditTitle => UiText.Get("Stations.EditTitle", "Edit station");
        public static string FormIntro => UiText.Get("Stations.FormIntro", "Set the airport codes, name, city and country for this station.");
        public static string IataRequired => UiText.Get("Stations.IataRequired", "A 3-letter IATA code is required.");
        public static string IcaoInvalid => UiText.Get("Stations.IcaoInvalid", "ICAO code must be exactly four letters.");
        public static string NameRequired => UiText.Get("Stations.NameRequired", "A station name is required.");
        public static string CityRequired => UiText.Get("Stations.CityRequired", "A city is required.");
        public static string CountryRequired => UiText.Get("Stations.CountryRequired", "An active country is required.");
        public static string SavedCreate => UiText.Get("Stations.SavedCreate", "Station created.");
        public static string SavedUpdate => UiText.Get("Stations.SavedUpdate", "Station updated.");
        public static string Activated => UiText.Get("Stations.Activated", "Station activated.");
        public static string Deactivated => UiText.Get("Stations.Deactivated", "Station deactivated.");
        public static string ConfirmDeactivate => UiText.Get("Stations.ConfirmDeactivate", "Deactivate this station? Linked staff lose portal access.");
        public static string StaffMembers => UiText.Get("Stations.StaffMembers", "Staff members");
        public static string StepDetails => UiText.Get("Stations.StepDetails", "Station details");
        public static string StepReport => UiText.Get("Stations.StepReport", "Flight report");
        public static string ReportEnabled => UiText.Get("Stations.ReportEnabled", "Email a PDF report of this station’s flights");
        public static string ReportOff => UiText.Get("Stations.ReportOff", "Email reporting is off.");
        public static string ReportOffHint => UiText.Get("Stations.ReportOffHint", "Turn on reporting to set the schedule, recipients and flight statuses. Turning it off keeps the last saved settings.");
        public static string ReportSchedule => UiText.Get("Stations.ReportSchedule", "Schedule");
        public static string ReportStartTime => UiText.Get("Stations.ReportStartTime", "First send time");
        public static string ReportInterval => UiText.Get("Stations.ReportInterval", "Repeat every (hours)");
        public static string ReportTimeHint(string zone) => string.Format(UiText.Get("Stations.ReportTimeHint", "The first send uses {0} time. The interval stays fixed even when clocks change."), zone);
        public static string ReportRecipients => UiText.Get("Stations.ReportRecipients", "Recipients");
        public static string AddRecipient => UiText.Get("Stations.AddRecipient", "Add recipient");
        public static string RemoveRecipient => UiText.Get("Stations.RemoveRecipient", "Remove recipient");
        public static string ReportStatuses => UiText.Get("Stations.ReportStatuses", "Flight statuses");
        public static string ReportWindowHint => UiText.Get("Stations.ReportWindowHint", "Scheduled covers arrivals due in the next interval. Departed, Auto Closed and Canceled cover the previous interval. Other selected statuses include all matching flights.");
        public static string ReportScheduleRequired => UiText.Get("Stations.ReportScheduleRequired", "Select a start time and an interval of 1 to 8,760 whole hours.");
        public static string ReportRecipientRequired => UiText.Get("Stations.ReportRecipientRequired", "Add at least one recipient and enter a name and valid email for each recipient.");
        public static string ReportDuplicateEmail => UiText.Get("Stations.ReportDuplicateEmail", "Enter each recipient email only once.");
        public static string ReportStatusRequired => UiText.Get("Stations.ReportStatusRequired", "Select at least one flight status.");
        public static string StepStaff => UiText.Get("Stations.StepStaff", "Add staff (optional)");
        public static string StepReview => UiText.Get("Stations.StepReview", "Review & create");
        public static string SelectCountry => UiText.Get("Stations.SelectCountry", "Select country");
        public static string CodesHelpTitle => UiText.Get("Stations.CodesHelpTitle", "Not sure about the codes?");
        public static string CodesHelpText => UiText.Get("Stations.CodesHelpText", "You can confirm IATA and ICAO codes from the official airport code references.");
        public static string StaffStepIntro => UiText.Get("Stations.StaffStepIntro", "Add staff who will be associated with this station.");
        public static string AddAnotherStaff => UiText.Get("Stations.AddAnotherStaff", "Add another staff member");
        public static string StaffLaterHint => UiText.Get("Stations.StaffLaterHint", "You can add staff members later from the staff members section.");
        public static string ReviewTitle => UiText.Get("Stations.ReviewTitle", "Review your station");
        public static string ReviewIntro => UiText.Get("Stations.ReviewIntro", "Please review the information below before creating the station.");
        public static string StationInformation => UiText.Get("Stations.StationInformation", "Station information");
        public static string StaffAssignments => UiText.Get("Stations.StaffAssignments", "Staff assignments");
        public static string ReviewNote => UiText.Get("Stations.ReviewNote", "You can review and edit any step before creating the station.");
        public static string Next => UiText.Get("Stations.Next", "Next");
        public static string Previous => UiText.Get("Stations.Previous", "Back");
        public static string AddStaff => UiText.Get("Stations.AddStaff", "Add staff member");
        public static string RemoveStaff => UiText.Get("Stations.RemoveStaff", "Remove");
        public static string StaffName => UiText.Get("Stations.StaffName", "Full name");
        public static string StaffEmail => UiText.Get("Stations.StaffEmail", "Email");
        public static string ManpowerType => UiText.Get("Stations.ManpowerType", "Manpower type");
        public static string GrantPortal => UiText.Get("Stations.GrantPortal", "Grant portal access");
        public static string PortalRole => UiText.Get("Stations.PortalRole", "Portal role");
        public static string NoStaffYet => UiText.Get("Stations.NoStaffYet", "No staff added. You can add staff now or later from the station page.");
        public static string ReviewStaffCount => UiText.Get("Stations.ReviewStaffCount", "{0} staff member(s) will be created with this station.");
        public static string StaffIncomplete => UiText.Get("Stations.StaffIncomplete", "Each staff row needs a name, email, and manpower type.");
        public static string StaffRoleRequired => UiText.Get("Stations.StaffRoleRequired", "Select a portal role or turn off portal access for this staff member.");
        public static string StaffMembersEmpty => UiText.Get("Stations.StaffMembersEmpty", "No staff members are assigned to this station yet.");
        public static string AddStaffMember => UiText.Get("Stations.AddStaffMember", "Add staff member");
        public static string StatStaff => UiText.Get("Stations.StatStaff", "Staff members");
        public static string StatActiveStaff => UiText.Get("Stations.StatActiveStaff", "Active staff");
        public static string StaffCountFormat => UiText.Get("Stations.StaffCountFormat", "{0} staff");
    }

    public static class Customers
    {
        public static string Title => UiText.Get("Customers.Title", "Customers");
        public static string Description => UiText.Get("Customers.Description", "Manage the airline customers the operation serves.");
        public static string Create => UiText.Get("Customers.Create", "New customer");
        public static string Empty => UiText.Get("Customers.Empty", "No customers match your filters.");
        public static string CountLabel => UiText.Get("Customers.CountLabel", "customers");
        public static string SearchPlaceholder => UiText.Get("Customers.SearchPlaceholder", "Search by code or name");
        public static string IataCode => UiText.Get("Customers.IataCode", "IATA");
        public static string IcaoCode => UiText.Get("Customers.IcaoCode", "ICAO");
        public static string Name => UiText.Get("Customers.Name", "Name");
        public static string Country => UiText.Get("Customers.Country", "Country");
        public static string NoIcao => UiText.Get("Customers.NoIcao", "-");
        public static string OfficialEmail => UiText.Get("Customers.OfficialEmail", "Official email");
        public static string OfficialPhone => UiText.Get("Customers.OfficialPhone", "Official phone");
        public static string Status => UiText.Get("Customers.Status", "Status");
        public static string Active => UiText.Get("Customers.Active", "Active");
        public static string Inactive => UiText.Get("Customers.Inactive", "Inactive");
        public static string AllStatuses => UiText.Get("Customers.AllStatuses", "All statuses");
        public static string Activate => UiText.Get("Customers.Activate", "Activate");
        public static string Deactivate => UiText.Get("Customers.Deactivate", "Deactivate");
        public static string Created => UiText.Get("Customers.Created", "Created");
        public static string Updated => UiText.Get("Customers.Updated", "Updated");
        public static string CreateTitle => UiText.Get("Customers.CreateTitle", "Create customer");
        public static string EditTitle => UiText.Get("Customers.EditTitle", "Edit customer");
        public static string StepDetails => UiText.Get("Customers.StepDetails", "Customer details");
        public static string StepAddress => UiText.Get("Customers.StepAddress", "Address");
        public static string StepContacts => UiText.Get("Customers.StepContacts", "Contacts");
        public static string StepReview => UiText.Get("Customers.StepReview", "Review & create");
        public static string Next => UiText.Get("Customers.Next", "Next");
        public static string Previous => UiText.Get("Customers.Previous", "Back");
        public static string ReviewSummary => UiText.Get("Customers.ReviewSummary", "{0} - {1}. {2} contact(s).");
        public static string FormIntro => UiText.Get("Customers.FormIntro", "Capture the airline codes, official contact details, address and contacts.");
        public static string EditFormIntro => UiText.Get("Customers.EditFormIntro", "Update the airline codes, official contact details, and address.");
        public static string IataRequired => UiText.Get("Customers.IataRequired", "A 2-character IATA code is required.");
        public static string IcaoInvalid => UiText.Get("Customers.IcaoInvalid", "ICAO code must be exactly three letters.");
        public static string NameRequired => UiText.Get("Customers.NameRequired", "A customer name is required.");
        public static string CountryRequired => UiText.Get("Customers.CountryRequired", "An active country is required.");
        public static string SavedCreate => UiText.Get("Customers.SavedCreate", "Customer created.");
        public static string SavedUpdate => UiText.Get("Customers.SavedUpdate", "Customer updated.");
        public static string Activated => UiText.Get("Customers.Activated", "Customer activated.");
        public static string Deactivated => UiText.Get("Customers.Deactivated", "Customer deactivated.");
        public static string ConfirmDeactivate => UiText.Get("Customers.ConfirmDeactivate", "Deactivate this customer? Linked contacts lose portal access.");
        public static string Address => UiText.Get("Customers.Address", "Official address");
        public static string AddressLine1 => UiText.Get("Customers.AddressLine1", "Address line 1");
        public static string AddressLine2 => UiText.Get("Customers.AddressLine2", "Address line 2");
        public static string City => UiText.Get("Customers.City", "City");
        public static string Region => UiText.Get("Customers.Region", "State / region");
        public static string PostalCode => UiText.Get("Customers.PostalCode", "Postal code");
        public static string AddressLine1Required => UiText.Get("Customers.AddressLine1Required", "Address line 1 is required.");
        public static string AddressCityRequired => UiText.Get("Customers.AddressCityRequired", "Address city is required.");
        public static string ContactsCount => UiText.Get("Customers.ContactsCount", "contacts");
        public static string Contacts => UiText.Get("Customers.Contacts", "Contacts");
        public static string ContactsEmpty => UiText.Get("Customers.ContactsEmpty", "No contacts have been added yet.");
        public static string AddContact => UiText.Get("Customers.AddContact", "Add contact");
        public static string EditContact => UiText.Get("Customers.EditContact", "Edit contact");
        public static string ContactName => UiText.Get("Customers.ContactName", "Name");
        public static string ContactJobTitle => UiText.Get("Customers.ContactJobTitle", "Job title");
        public static string ContactEmail => UiText.Get("Customers.ContactEmail", "Email");
        public static string ContactPhone => UiText.Get("Customers.ContactPhone", "Phone");
        public static string ContactNameRequired => UiText.Get("Customers.ContactNameRequired", "A contact name is required.");
        public static string ContactEmailRequired => UiText.Get("Customers.ContactEmailRequired", "A valid contact email is required.");
        public static string ContactEmailDuplicate => UiText.Get("Customers.ContactEmailDuplicate", "Contact emails must be unique within the customer.");
        public static string ContactRemove => UiText.Get("Customers.ContactRemove", "Remove");
        public static string ContactRemoved => UiText.Get("Customers.ContactRemoved", "(will be removed)");
        public static string ContactAdded => UiText.Get("Customers.ContactAdded", "Contact added.");
        public static string ContactUpdated => UiText.Get("Customers.ContactUpdated", "Contact updated.");
        public static string ContactRemovedSuccess => UiText.Get("Customers.ContactRemovedSuccess", "Contact removed.");
        public static string ConfirmRemoveContact => UiText.Get("Customers.ConfirmRemoveContact", "Remove this contact? Linked portal access will be deactivated.");
        public static string PortalLinked => UiText.Get("Customers.PortalLinked", "Portal access");
        public static string OpenLinkedAccount => UiText.Get("Customers.OpenLinkedAccount", "Open linked account");
        public static string TabAddress => UiText.Get("Customers.TabAddress", "Address");
        public static string StatContacts => UiText.Get("Customers.StatContacts", "Contacts");
        public static string StatPortalAccounts => UiText.Get("Customers.StatPortalAccounts", "Portal accounts");
        public static string ContactsCountFormat => UiText.Get("Customers.ContactsCountFormat", "{0} contacts");
    }

    public static class StaffMembers
    {
        public static string Title => UiText.Get("StaffMembers.Title", "Staff members");
        public static string Description => UiText.Get("StaffMembers.Description", "Manage station staff, their manpower type, schedule and licenses.");
        public static string Create => UiText.Get("StaffMembers.Create", "New staff member");
        public static string Empty => UiText.Get("StaffMembers.Empty", "No staff members match your filters.");
        public static string CountLabel => UiText.Get("StaffMembers.CountLabel", "staff members");
        public static string SearchPlaceholder => UiText.Get("StaffMembers.SearchPlaceholder", "Search by name or email");
        public static string FullName => UiText.Get("StaffMembers.FullName", "Full name");
        public static string EmployeeId => UiText.Get("StaffMembers.EmployeeId", "Employee ID");
        public static string EmployeeIdRequired => UiText.Get("StaffMembers.EmployeeIdRequired", "An employee ID is required.");
        public static string EmployeeIdHintTitle => UiText.Get("StaffMembers.EmployeeIdHintTitle", "Use the official employee identifier");
        public static string EmployeeIdHint => UiText.Get("StaffMembers.EmployeeIdHint", "Employee IDs are mandatory and must be unique across all staff members.");
        public static string Email => UiText.Get("StaffMembers.Email", "Email");
        public static string Assignment => UiText.Get("StaffMembers.Assignment", "Station assignment");
        public static string SelectStation => UiText.Get("StaffMembers.SelectStation", "Select station");
        public static string SelectManpowerType => UiText.Get("StaffMembers.SelectManpowerType", "Select manpower type");
        public static string StepProfile => UiText.Get("StaffMembers.StepProfile", "Profile & assignment");
        public static string StepEmployment => UiText.Get("StaffMembers.StepEmployment", "Employment & access");
        public static string StepReview => UiText.Get("StaffMembers.StepReview", "Review & create");
        public static string Previous => UiText.Get("StaffMembers.Previous", "Back");
        public static string Next => UiText.Get("StaffMembers.Next", "Next");
        public static string ReviewTitle => UiText.Get("StaffMembers.ReviewTitle", "Review staff member");
        public static string ReviewIntro => UiText.Get("StaffMembers.ReviewIntro", "Confirm the information below before creating this staff member.");
        public static string ReviewNote => UiText.Get("StaffMembers.ReviewNote", "You can return to any step and make changes before creating the staff member.");
        public static string FixErrors => UiText.Get("StaffMembers.FixErrors", "Please fix the following errors before continuing");
        public static string Station => UiText.Get("StaffMembers.Station", "Station");
        public static string ManpowerType => UiText.Get("StaffMembers.ManpowerType", "Manpower type");
        public static string Status => UiText.Get("StaffMembers.Status", "Status");
        public static string Active => UiText.Get("StaffMembers.Active", "Active");
        public static string Inactive => UiText.Get("StaffMembers.Inactive", "Inactive");
        public static string AllStatuses => UiText.Get("StaffMembers.AllStatuses", "All statuses");
        public static string Activate => UiText.Get("StaffMembers.Activate", "Activate");
        public static string Deactivate => UiText.Get("StaffMembers.Deactivate", "Deactivate");
        public static string Created => UiText.Get("StaffMembers.Created", "Created");
        public static string Updated => UiText.Get("StaffMembers.Updated", "Updated");
        public static string None => UiText.Get("StaffMembers.None", "-");
        public static string CreateTitle => UiText.Get("StaffMembers.CreateTitle", "Create staff member");
        public static string EditTitle => UiText.Get("StaffMembers.EditTitle", "Edit staff member");
        public static string BasicInformation => UiText.Get("StaffMembers.BasicInformation", "Basic information");
        public static string FormIntro => UiText.Get("StaffMembers.FormIntro", "Update staff member information, schedule and licenses.");
        public static string ScheduleHint => UiText.Get("StaffMembers.ScheduleHint", "Select the days this staff member works.");
        public static string NameRequired => UiText.Get("StaffMembers.NameRequired", "A full name is required.");
        public static string EmailRequired => UiText.Get("StaffMembers.EmailRequired", "A valid email is required.");
        public static string StationRequired => UiText.Get("StaffMembers.StationRequired", "An active station is required.");
        public static string ManpowerTypeRequired => UiText.Get("StaffMembers.ManpowerTypeRequired", "An active manpower type is required.");
        public static string SavedCreate => UiText.Get("StaffMembers.SavedCreate", "Staff member created.");
        public static string SavedUpdate => UiText.Get("StaffMembers.SavedUpdate", "Staff member updated.");
        public static string Activated => UiText.Get("StaffMembers.Activated", "Staff member activated.");
        public static string Deactivated => UiText.Get("StaffMembers.Deactivated", "Staff member deactivated.");
        public static string ConfirmDeactivate => UiText.Get("StaffMembers.ConfirmDeactivate", "Deactivate this staff member? A linked portal account loses access.");
        public static string EmploymentContract => UiText.Get("StaffMembers.EmploymentContract", "Employment contract");
        public static string StartDate => UiText.Get("StaffMembers.StartDate", "Start date");
        public static string EndDate => UiText.Get("StaffMembers.EndDate", "End date");
        public static string EndBeforeStart => UiText.Get("StaffMembers.EndBeforeStart", "The end date cannot precede the start date.");
        public static string WorkingSchedule => UiText.Get("StaffMembers.WorkingSchedule", "Working schedule");
        public static string NoSchedule => UiText.Get("StaffMembers.NoSchedule", "No working schedule set.");
        public static string NoContract => UiText.Get("StaffMembers.NoContract", "No employment contract.");
        public static string Licenses => UiText.Get("StaffMembers.Licenses", "Licenses");
        public static string LicensesEmpty => UiText.Get("StaffMembers.LicensesEmpty", "No licenses assigned.");
        public static string AddLicense => UiText.Get("StaffMembers.AddLicense", "Add license");
        public static string License => UiText.Get("StaffMembers.License", "License");
        public static string LicenseNumber => UiText.Get("StaffMembers.LicenseNumber", "License number");
        public static string LicenseRequired => UiText.Get("StaffMembers.LicenseRequired", "Select a license for each assignment.");
        public static string LicenseNumberRequired => UiText.Get("StaffMembers.LicenseNumberRequired", "A license number is required for each assignment.");
        public static string LicenseDuplicate => UiText.Get("StaffMembers.LicenseDuplicate", "A staff member cannot hold the same license twice.");
        public static string PortalLinked => UiText.Get("StaffMembers.PortalLinked", "Portal access");
        public static string EditMember => UiText.Get("StaffMembers.EditMember", "Edit member");
        public static string TabOverview => UiText.Get("StaffMembers.TabOverview", "Overview");
        public static string TabLicenses => UiText.Get("StaffMembers.TabLicenses", "Licenses");
        public static string TabSchedule => UiText.Get("StaffMembers.TabSchedule", "Schedule");
        public static string TabPortalAccess => UiText.Get("StaffMembers.TabPortalAccess", "Portal access");
        public static string TabActivity => UiText.Get("StaffMembers.TabActivity", "Activity");
        public static string PersonalInformation => UiText.Get("StaffMembers.PersonalInformation", "Personal information");
        public static string EmploymentDetails => UiText.Get("StaffMembers.EmploymentDetails", "Employment details");
        public static string RecentActivity => UiText.Get("StaffMembers.RecentActivity", "Recent activity");
        public static string StatLicenses => UiText.Get("StaffMembers.StatLicenses", "Licenses");
        public static string StatWorkingDays => UiText.Get("StaffMembers.StatWorkingDays", "Working days");
        public static string StatPortalAccount => UiText.Get("StaffMembers.StatPortalAccount", "Portal account");
        public static string PortalLinkedShort => UiText.Get("StaffMembers.PortalLinkedShort", "Linked");
        public static string PortalNotLinkedShort => UiText.Get("StaffMembers.PortalNotLinkedShort", "Not created");
        public static string LicenseCountSingular => UiText.Get("StaffMembers.LicenseCountSingular", "{0} license");
        public static string LicenseCountPlural => UiText.Get("StaffMembers.LicenseCountPlural", "{0} licenses");
        public static string WorkingDaysCount => UiText.Get("StaffMembers.WorkingDaysCount", "Working days: {0}");
        public static string ActivityEmpty => UiText.Get("StaffMembers.ActivityEmpty", "No activity recorded yet");
        public static string ActivityEmptyHint => UiText.Get("StaffMembers.ActivityEmptyHint", "Audit history for this staff member will appear here as actions are taken.");
        public static string PortalAccessManageTitle => UiText.Get("StaffMembers.PortalAccessManageTitle", "Account management");
        public static string PortalAccessManageHint => UiText.Get("StaffMembers.PortalAccessManageHint", "Open the linked Identity account to manage MFA, sessions, status, and role assignments.");
        public static string OpenLinkedAccount => UiText.Get("StaffMembers.OpenLinkedAccount", "Open linked account");
        public static string PortalAccessLinkedTitle => UiText.Get("StaffMembers.PortalAccessLinkedTitle", "Portal account linked");
        public static string PortalAccessLinkedHint => UiText.Get("StaffMembers.PortalAccessLinkedHint", "This staff member can sign in to the portal with their linked account.");
        public static string PortalAccessUnlinkedTitle => UiText.Get("StaffMembers.PortalAccessUnlinkedTitle", "No portal account");
        public static string PortalAccessUnlinkedHint => UiText.Get("StaffMembers.PortalAccessUnlinkedHint", "Grant portal access to let this staff member sign in to the portal.");
        public static string PortalAccessUnavailableHint => UiText.Get("StaffMembers.PortalAccessUnavailableHint", "Portal access can be granted once the staff member is active.");
    }

    public static class Days
    {
        public static string Sunday => UiText.Get("Days.Sunday", "Sun");
        public static string Monday => UiText.Get("Days.Monday", "Mon");
        public static string Tuesday => UiText.Get("Days.Tuesday", "Tue");
        public static string Wednesday => UiText.Get("Days.Wednesday", "Wed");
        public static string Thursday => UiText.Get("Days.Thursday", "Thu");
        public static string Friday => UiText.Get("Days.Friday", "Fri");
        public static string Saturday => UiText.Get("Days.Saturday", "Sat");
    }

    public static class PortalAccess
    {
        public static string GrantTitle => UiText.Get("PortalAccess.GrantTitle", "Grant portal access");
        public static string GrantAction => UiText.Get("PortalAccess.GrantAction", "Grant portal access");
        public static string Role => UiText.Get("PortalAccess.Role", "Role");
        public static string RolePlaceholder => UiText.Get("PortalAccess.RolePlaceholder", "Select a compatible role");
        public static string RoleRequired => UiText.Get("PortalAccess.RoleRequired", "Select a role to continue.");
        public static string NoCompatibleRoles => UiText.Get("PortalAccess.NoCompatibleRoles", "No compatible role exists yet. Create one before granting access.");
        public static string Grant => UiText.Get("PortalAccess.Grant", "Send invitation");
        public static string Granted => UiText.Get("PortalAccess.Granted", "Portal access requested. An invitation will be sent shortly.");
        public static string HasAccess => UiText.Get("PortalAccess.HasAccess", "Portal account linked");
        public static string NoAccess => UiText.Get("PortalAccess.NoAccess", "No portal account");
        public static string Provisioning => UiText.Get("PortalAccess.Provisioning", "Provisioning");
        public static string Failed => UiText.Get("PortalAccess.Failed", "Provisioning failed");
        public static string Suspended => UiText.Get("PortalAccess.Suspended", "Suspended");
        public static string Explanation => UiText.Get("PortalAccess.Explanation", "An invited portal account will be created for this record using the selected role.");
        public static string GrantOnCreate => UiText.Get("PortalAccess.GrantOnCreate", "Grant portal access on creation");
        public static string GrantOnCreateHint => UiText.Get("PortalAccess.GrantOnCreateHint", "Send a portal invitation once this record is created.");
        public static string PendingLoginEmail => UiText.Get("PortalAccess.PendingLoginEmail", "Login email pending");
        public static string PendingLoginEmailShort => UiText.Get("PortalAccess.PendingLoginEmailShort", "Login verification pending");
        public static string PendingLoginEmailDetail => UiText.Get("PortalAccess.PendingLoginEmailDetail", "Waiting for {0} to confirm before the linked login email changes.");
        public static string LoginEmailChangeFailed => UiText.Get("PortalAccess.LoginEmailChangeFailed", "Login email change failed");
        public static string LoginEmailChangeFailedDetail => UiText.Get("PortalAccess.LoginEmailChangeFailedDetail", "Identity could not start verification: {0}");
    }

    public static class Errors
    {
        public static string Forbidden => UiText.Get("Errors.Forbidden", "You do not have permission to view this.");
        public static string NotFound => UiText.Get("Errors.NotFound", "The requested item was not found.");
        public static string LoadFailed => UiText.Get("Errors.LoadFailed", "We couldn't load this. Please try again.");
        public static string ReferenceLookupsForbidden => UiText.Get("Errors.ReferenceLookupsForbidden", "Your role does not include permission to load form lookups. Ask an administrator to add the \"View options\" reference permission to your role.");
    }
}
