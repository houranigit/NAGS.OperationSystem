using Microsoft.AspNetCore.Components;
using OperationsSystem.Blazor.Client.Api;
using OperationsSystem.Blazor.Client.Auth;
using OperationsSystem.Blazor.Client.Localization;
using OperationsSystem.Blazor.Client.Shared;
using Radzen;

namespace OperationsSystem.Blazor.Client.Features.Users.Components;

public partial class ChangeUserAccessDialog : IAsyncDisposable
{
    private readonly DialogValidation validation = new();
    private readonly AccessChangeModel model = new();
    private readonly CancellationTokenSource disposeCts = new();
    private IReadOnlyList<RoleOption> roles = [];
    private IReadOnlyList<StationAccessOption> staffOptions = [];
    private StationAccessStatus? stationAccessStatus;
    private bool isCheckingStationAccess;
    private bool stationStatusLoadFailed;
    private IReadOnlyList<UserTypeOption> targetTypeOptions = [];
    private CancellationTokenSource? roleLoadCts;
    private string targetUserType = string.Empty;
    private string? loadErrorMessage;
    private string? errorMessage;
    private bool isLoadingRoles;
    private bool isConfirming;
    private bool isSubmitting;
    private bool isStale;
    private bool accountTypeWasChanged;
    private int roleLoadGeneration;

    [Inject] private IdentityApiClient Identity { get; set; } = null!;
    [Inject] private DialogService DialogService { get; set; } = null!;
    [Inject] private AuthSession Auth { get; set; } = null!;

    [Parameter, EditorRequired] public Guid UserId { get; set; }
    [Parameter, EditorRequired] public string DisplayName { get; set; } = string.Empty;
    [Parameter, EditorRequired] public Guid CurrentRoleId { get; set; }
    [Parameter, EditorRequired] public string CurrentRoleName { get; set; } = string.Empty;
    [Parameter, EditorRequired] public string CurrentUserType { get; set; } = string.Empty;
    [Parameter, EditorRequired] public string RowVersion { get; set; } = string.Empty;

    public enum Outcome { Reload }

    private bool CanChangeAccountType => Auth.IsSystemAdministrator
        && Auth.HasPermission(IdentityPermissions.UsersChangeAccountType);
    private bool CanCheckStationAccess => CanChangeAccountType
        && CurrentUserType is UserTypes.SystemAdministrator or UserTypes.StationStaff;
    private bool CanSelectAccountType => targetTypeOptions.Count > 1;
    private bool NeedsStaffMember => UserAccessChangePolicy.RequiresStaffMember(CurrentUserType, targetUserType);
    private bool ShowStationAccessStatus =>
        isCheckingStationAccess || stationStatusLoadFailed || stationAccessStatus?.Status == "Pending";
    private string StationAccessProgressMessage => stationStatusLoadFailed
        ? UiStrings.Users.StationAccessStatusUnavailable
        : stationAccessStatus?.Status == "Pending" ? UiStrings.Users.StationAccessPending : UiStrings.Common.Loading;

    private StationAccessOption? SelectedStaffMember =>
        staffOptions.FirstOrDefault(staff => staff.StaffMemberId == model.StaffMemberId);
    private bool IsBusy => isConfirming || isSubmitting;

    private RoleOption? SelectedRole =>
        model.RoleId is { } id
            ? roles.FirstOrDefault(role => role.Id == id)
            : null;

    private bool HasPendingChange =>
        SelectedRole is not null
        && UserAccessChangePolicy.RequiresConfirmation(
            CurrentUserType,
            CurrentRoleId,
            targetUserType,
            model.RoleId,
            CanChangeAccountType,
            Auth.CanGrantStaffPortalAccess,
            SelectedStaffMember?.StaffMemberId);

    private bool CanSubmit =>
        !IsBusy
        && !isLoadingRoles
        && !isStale
        && !ShowStationAccessStatus
        && loadErrorMessage is null
        && HasPendingChange;

    private UserAccessChangeKind ChangeKind =>
        UserAccessChangePolicy.Classify(CurrentUserType, targetUserType);

    private string CurrentUserTypeLabel => UserTypeLabel(CurrentUserType);
    private string TargetUserTypeLabel => UserTypeLabel(targetUserType);
    private string ReviewArrowClass =>
        UiText.IsArabic ? "cua-review-arrow cua-review-arrow--rtl" : "cua-review-arrow";

    private string AccountTypeRestrictionMessage =>
        CurrentUserType == UserTypes.CustomerContact
            ? UiStrings.Users.LinkedAccountTypeImmutable
            : UiStrings.Users.ChangeAccountTypePermissionRequired;

    protected override async Task OnInitializedAsync()
    {
        targetUserType = CurrentUserType;
        targetTypeOptions = UserAccessChangePolicy
            .AllowedTargetTypes(
                CurrentUserType,
                CanChangeAccountType,
                Auth.CanGrantStaffPortalAccess)
            .Select(type => new UserTypeOption(type, UserTypeLabel(type)))
            .ToArray();

        if (CanCheckStationAccess)
            await CheckStationAccessAsync();

        if (!ShowStationAccessStatus && !isStale && !disposeCts.IsCancellationRequested)
            await LoadOptionsAsync(selectCurrentRole: true);
    }

    private async Task OnTargetTypeChangedAsync(string? userType)
    {
        if (IsBusy
            || string.IsNullOrWhiteSpace(userType)
            || string.Equals(targetUserType, userType, StringComparison.Ordinal)
            || !targetTypeOptions.Any(option => string.Equals(option.Value, userType, StringComparison.Ordinal)))
        {
            return;
        }

        targetUserType = userType;
        accountTypeWasChanged = true;
        model.RoleId = null;
        errorMessage = null;
        await LoadOptionsAsync(selectCurrentRole: false);
    }

    private Task RetryOptionsAsync()
    {
        if (IsBusy)
            return Task.CompletedTask;

        errorMessage = null;
        return LoadOptionsAsync(
            selectCurrentRole:
                !accountTypeWasChanged
                && string.Equals(targetUserType, CurrentUserType, StringComparison.Ordinal));
    }

    private async Task LoadOptionsAsync(bool selectCurrentRole)
    {
        roleLoadCts?.Cancel();
        roleLoadCts?.Dispose();

        var requestCts = CancellationTokenSource.CreateLinkedTokenSource(disposeCts.Token);
        roleLoadCts = requestCts;
        var generation = ++roleLoadGeneration;

        isLoadingRoles = true;
        loadErrorMessage = null;
        roles = [];
        staffOptions = [];
        model.RoleId = null;
        model.StaffMemberId = null;

        try
        {
            var roleRequest = Identity.GetRoleOptionsAsync(targetUserType, assignableOnly: true, requestCts.Token);
            var staffRequest = NeedsStaffMember
                ? Identity.GetStationAccessOptionsAsync(UserId, requestCts.Token)
                : Task.FromResult<IReadOnlyList<StationAccessOption>>([]);
            await Task.WhenAll(roleRequest, staffRequest);
            var loaded = await roleRequest;

            if (!UserAccessChangePolicy.ShouldAcceptRoleLoadResult(
                    generation,
                    roleLoadGeneration,
                    requestCts.IsCancellationRequested))
            {
                return;
            }

            roles = loaded
                .Where(role => string.Equals(
                    role.CompatibleUserType,
                    targetUserType,
                    StringComparison.Ordinal))
                .ToArray();
            staffOptions = await staffRequest;

            if (selectCurrentRole && roles.Any(role => role.Id == CurrentRoleId))
                model.RoleId = CurrentRoleId;
        }
        catch (OperationCanceledException) when (requestCts.IsCancellationRequested)
        {
            // A newer account-type selection or dialog disposal superseded this request.
        }
        catch (ApiException ex)
        {
            // Some transports surface an aborted request as their API error rather than
            // OperationCanceledException. Superseded requests must never escape the event handler
            // or overwrite the latest selection's state.
            if (UserAccessChangePolicy.ShouldAcceptRoleLoadResult(
                    generation,
                    roleLoadGeneration,
                    requestCts.IsCancellationRequested))
            {
                loadErrorMessage = ex.ToDisplayMessage(UiStrings.Errors.LoadFailed);
            }
        }
        finally
        {
            if (UserAccessChangePolicy.ShouldAcceptRoleLoadResult(
                    generation,
                    roleLoadGeneration,
                    requestCts.IsCancellationRequested))
            {
                isLoadingRoles = false;
            }
        }
    }

    private async Task SubmitAsync()
    {
        errorMessage = null;

        // The form event can be raised more than once before a confirmation dialog completes.
        // Enter the confirmation phase synchronously so only one prompt/mutation can exist.
        if (!UserAccessChangePolicy.CanStartConfirmation(isConfirming, isSubmitting)
            || !CanSubmit)
            return;

        if (SelectedRole is not { } selectedRole)
        {
            validation.ClearField(nameof(model.RoleId));
            validation.Add(nameof(model.RoleId), UiStrings.Users.RoleRequired);
            return;
        }

        if (!HasPendingChange)
            return;

        var selectedStaff = SelectedStaffMember;
        var confirmation = ChangeKind switch
        {
            UserAccessChangeKind.DemotionToStationStaff => string.Format(
                UiStrings.Users.ConfirmStaffAccessChange, DisplayName, TargetUserTypeLabel, selectedRole.Name, selectedStaff?.Label),
            UserAccessChangeKind.ElevationFromStationStaff => string.Format(
                UiStrings.Users.ConfirmStaffPromotion, DisplayName, TargetUserTypeLabel, selectedRole.Name),
            _ => string.Format(
                UiStrings.Users.ConfirmAccessChange, DisplayName, TargetUserTypeLabel, selectedRole.Name)
        };

        isConfirming = true;
        bool confirmed;
        try
        {
            confirmed = await DialogService.Confirm(
                confirmation,
                UiStrings.Users.ChangeAccessTitle,
                new ConfirmOptions
                {
                    OkButtonText = UiStrings.Users.ChangeAccess,
                    CancelButtonText = UiStrings.Common.Cancel
                }) ?? false;
        }
        finally
        {
            if (!disposeCts.IsCancellationRequested)
                isConfirming = false;
        }

        if (!confirmed || disposeCts.IsCancellationRequested)
            return;

        isSubmitting = true;
        try
        {
            if (ChangeKind is UserAccessChangeKind.DemotionToStationStaff or UserAccessChangeKind.ElevationFromStationStaff)
            {
                stationAccessStatus = await Identity.ChangeStationAccessAsync(
                    UserId,
                    new StationAccessRequest(selectedRole.Id, selectedStaff?.StaffMemberId, selectedStaff?.RowVersion),
                    RowVersion,
                    disposeCts.Token);
                isSubmitting = false;
                await CheckStationAccessAsync();
            }
            else
            {
                await Identity.ChangeUserAccessAsync(
                    UserId,
                    new AssignRoleRequest(selectedRole.Id),
                    RowVersion,
                    disposeCts.Token);
                DialogService.Close(true);
            }
        }
        catch (OperationCanceledException) when (disposeCts.IsCancellationRequested)
        {
            // Closing the dialog cancels the in-flight mutation.
        }
        catch (ApiException ex)
        {
            var recovery = UserAccessChangePolicy.RecoveryForProblemCode(ex.ProblemCode);
            if (ex.ProblemCode == "Identity.User.StationAccessPending" && CanCheckStationAccess)
            {
                stationAccessStatus = null;
                isSubmitting = false;
                await CheckStationAccessAsync();
            }
            else if (recovery == UserAccessRecoveryAction.CloseAndReloadUser)
            {
                isStale = true;
                errorMessage = UiStrings.Users.AccessChangedConcurrently;
            }
            else
            {
                errorMessage = AccessChangeError(ex);
                if (recovery == UserAccessRecoveryAction.ReloadRoles)
                {
                    model.RoleId = null;
                    await LoadOptionsAsync(selectCurrentRole: false);
                }
            }
        }
        finally
        {
            if (!disposeCts.IsCancellationRequested)
                isSubmitting = false;
        }
    }

    private async Task CheckStationAccessAsync()
    {
        if (isCheckingStationAccess)
            return;

        isCheckingStationAccess = true;
        stationStatusLoadFailed = false;
        var trackedOperationId = stationAccessStatus?.OperationId;
        var cancellationToken = disposeCts.Token;
        try
        {
            const int statusAttempts = 16;
            for (var attempt = 0; attempt < statusAttempts; attempt++)
            {
                var status = await Identity.GetStationAccessStatusAsync(UserId, trackedOperationId, cancellationToken);
                cancellationToken.ThrowIfCancellationRequested();
                if (trackedOperationId is not null && status.OperationId != trackedOperationId)
                {
                    isStale = true;
                    errorMessage = UiStrings.Users.AccessChangedConcurrently;
                    stationAccessStatus = null;
                    break;
                }

                stationAccessStatus = status;
                if (status.Status == "Completed" && trackedOperationId is not null)
                {
                    DialogService.Close(true);
                    return;
                }

                if (status.Status == "Failed")
                {
                    errorMessage = StationAccessFailure(status.ErrorCode);
                    isStale = trackedOperationId is not null;
                    break;
                }

                if (status.Status != "Pending")
                    break;

                trackedOperationId = status.OperationId;
                StateHasChanged();
                if (attempt < statusAttempts - 1)
                    await Task.Delay(TimeSpan.FromSeconds(2), cancellationToken);
            }
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            // Closing the dialog stops checking progress.
        }
        catch (ApiException ex)
        {
            if (!cancellationToken.IsCancellationRequested)
            {
                if (ex.IsNotFound || ex.IsForbidden || ex.IsUnauthorized)
                {
                    isStale = true;
                    stationAccessStatus = null;
                    errorMessage = ex.IsNotFound
                        ? UiStrings.Users.AccessChangedConcurrently
                        : UiStrings.Users.AccessChangeForbidden;
                }
                else
                {
                    stationStatusLoadFailed = true;
                }
            }
        }
        finally
        {
            if (!cancellationToken.IsCancellationRequested)
                isCheckingStationAccess = false;
        }
    }

    private async Task RetryStationAccessStatusAsync()
    {
        await CheckStationAccessAsync();
        if (!ShowStationAccessStatus && !isStale && !disposeCts.IsCancellationRequested && roles.Count == 0)
            await LoadOptionsAsync(selectCurrentRole: true);
    }

    private void Close() => DialogService.Close(isStale ? Outcome.Reload : null);

    internal static string StationAccessFailure(string? errorCode) => errorCode switch
    {
        "Identity.User.LastAdmin" => UiStrings.Users.LastAdministratorRequired,
        "Identity.User.StaffSelectionStale" or
        "Identity.User.StaffMemberUnavailable" or
        "Identity.User.StaffMemberAlreadyLinked" or
        "Identity.User.StaffConversionPending" => UiStrings.Users.StationStaffSelectionStale,
        "Identity.User.StaffLinkChanged" => UiStrings.Users.AccessChangedConcurrently,
        "Identity.User.StationStaffUnavailableAfterConversion" => UiStrings.Users.StationAccessSuspended,
        _ => UiStrings.Users.StationAccessFailed
    };

    internal static string AccessChangeError(ApiException exception) =>
        exception.ProblemCode switch
        {
            "Identity.User.CannotAssignRoleSelf" => UiStrings.Users.CannotChangeOwnAccess,
            "Identity.User.AssignRoleForbidden" => UiStrings.Users.AccessChangeForbidden,
            "Identity.User.ChangeAccountTypeForbidden" => UiStrings.Users.ChangeAccountTypeForbidden,
            "Identity.User.StationAccessForbidden" => UiStrings.Users.AccessChangeForbidden,
            "Identity.User.StationAccessPending" => UiStrings.Users.StationAccessPending,
            "Identity.User.StationStaffSelectionRequired" or
            "Identity.User.StationStaffAlreadyLinked" => UiStrings.Users.StationStaffSelectionStale,
            "Identity.User.AccountTypeTransitionNotAllowed" => UiStrings.Users.AccountTypeTransitionNotAllowed,
            "Identity.User.IncompatibleRole" => UiStrings.Users.AccountTypeTransitionNotAllowed,
            "Identity.User.LastAdmin" => UiStrings.Users.LastAdministratorRequired,
            "Identity.User.PermissionDelegationForbidden" => UiStrings.Users.PermissionDelegationForbidden,
            "Identity.User.ManagedRoleForbidden" => UiStrings.Users.ManagedRoleForbidden,
            "Identity.User.RoleNotFound" => UiStrings.Users.SelectedRoleUnavailable,
            "Identity.User.CurrentRoleNotFound" => UiStrings.Users.AccessChangedConcurrently,
            "Identity.User.CurrentRoleIncompatible" => UiStrings.Users.AccessChangedConcurrently,
            "Identity.User.CurrentRoleInvalid" => UiStrings.Users.AccessChangedConcurrently,
            "Identity.User.SelectedRoleInvalid" => UiStrings.Users.SelectedRoleUnavailable,
            "Identity.Role.UnknownPermission" => UiStrings.Users.SelectedRoleUnavailable,
            "Identity.Role.IncompatiblePermission" => UiStrings.Users.SelectedRoleUnavailable,
            "Identity.Role.ViewerPagePermissionRequired" => UiStrings.Users.SelectedRoleUnavailable,
            "Identity.User.Deactivated" => UiStrings.Users.DeactivatedAccessImmutable,
            "Identity.User.LoginEmailReleased" => UiStrings.Users.DeactivatedAccessImmutable,
            "Identity.User.ExternalReferenceNotAllowed" => UiStrings.Users.AccountTypeTransitionNotAllowed,
            "Identity.User.ExternalReferenceRequired" => UiStrings.Users.AccountTypeTransitionNotAllowed,
            "General.ConcurrencyConflict" => UiStrings.Users.AccessChangedConcurrently,
            "General.PreconditionRequired" => UiStrings.Users.AccessChangedConcurrently,
            _ => exception.ToDisplayMessage(UiStrings.Common.SomethingWentWrong)
        };

    private static string UserTypeLabel(string userType) => userType switch
    {
        UserTypes.SystemAdministrator => UiStrings.Users.TypeSystemAdministrator,
        UserTypes.ViewerOnly => UiStrings.Users.TypeViewerOnly,
        UserTypes.StationStaff => UiStrings.Users.TypeStationStaff,
        UserTypes.CustomerContact => UiStrings.Users.TypeCustomerContact,
        _ => userType
    };

    public ValueTask DisposeAsync()
    {
        roleLoadGeneration++;
        disposeCts.Cancel();
        roleLoadCts?.Cancel();
        roleLoadCts?.Dispose();
        disposeCts.Dispose();
        return ValueTask.CompletedTask;
    }

    private sealed class AccessChangeModel
    {
        public Guid? RoleId { get; set; }
        public Guid? StaffMemberId { get; set; }
    }

    private sealed record UserTypeOption(string Value, string Label);
}
