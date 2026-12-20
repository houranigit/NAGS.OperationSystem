using OperationsSystem.Blazor.Client.Api;

namespace OperationsSystem.Blazor.Client.Features.Operations.Components;

public partial class PortalFlightWorkDialog
{
    private Guid? unlockedArrivalId;
    private Guid? unlockedDepartureId;
    private PortalActualWorkAdjustment arrivalAdjustment = new(arrival: true);
    private PortalActualWorkAdjustment departureAdjustment = new(arrival: false);

    private bool ArrivalFieldsLocked => arrivalSource is { } arrival && unlockedArrivalId != arrival.Id;
    private bool DepartureFieldsLocked => departureSource is { } departure && unlockedDepartureId != departure.Id;
    private bool CanEditArrivalFields => CanEditArrival && !ArrivalFieldsLocked && !saving;
    private IEnumerable<PortalResourceDraft> FlightResources => tools.Concat(materials).Concat(generalSupports);

    private void ActualTimeChanged(bool arrival)
    {
        if (flight is not { } data || (arrival ? !CanEditArrivalFields :
            !CanEditDeparture || DepartureFieldsLocked || saving || !DepartureFieldsAvailable))
            return;

        if (data.IsFlight)
        {
            var adjustment = arrival ? arrivalAdjustment : departureAdjustment;
            adjustment.Update(arrival ? arrivalTime : departureTime, services, tasks, Auth.User?.Id,
                data.CanSaveServices, data.CanSaveTasks, FlightResources, CanEditResources);
        }
        RefreshWorkValidation();
        RefreshValidation();
        if (data.IsFlight && !arrival && !validation.HasErrorsInStep(DepartureStep))
        {
            validation.Step = DepartureStep;
            PortalWorkDraft.ValidateDepartureStarts(services, tasks, validation, DepartureTimeField, ActualDeparture, FlightResources);
        }
    }

    private void RefreshWorkValidation()
    {
        if (validation.HasErrorsInStep(1))
        {
            validation.ClearStep(1);
            ReadServices(validation);
        }
        if (validation.HasErrorsInStep(2))
        {
            validation.ClearStep(2);
            ReadTasks(validation);
        }
        if (validation.HasErrorsInStep(ResourcesStep))
        {
            validation.ClearStep(ResourcesStep);
            ReadFlightResources(validation);
        }
    }

    private static bool IsStaffSubmitter(PortalStaffSnapshot? employee, Guid? staffId) =>
        staffId.HasValue && employee?.StaffMemberId == staffId;

    private string ActualsSubmitter(PortalStaffSnapshot? employee, string? creator)
    {
        if (IsStaffSubmitter(employee, flight?.CurrentStaffMemberId))
            return "You";

        return string.IsNullOrWhiteSpace(creator) ? employee?.FullName ?? "Unknown submitter" : creator;
    }

    private string ActualsTimestamp(DateTimeOffset stamp) => zone.Format(stamp, "MMM d, yyyy 'at' HH:mm");
}
