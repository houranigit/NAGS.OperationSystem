namespace OperationsSystem.Blazor.Client.Api;

// --- Countries -------------------------------------------------------------

public sealed record CountryListItem(
    Guid Id,
    string Name,
    string IsoCode,
    bool IsActive);

public sealed record CountryDetail(
    Guid Id,
    string Name,
    string IsoCode,
    bool IsActive,
    DateTimeOffset CreatedAtUtc,
    DateTimeOffset? UpdatedAtUtc,
    string RowVersion);

public sealed record CountryOption(Guid Id, string Name, string IsoCode);

public sealed record CreateCountryRequest(string Name, string IsoCode);
public sealed record UpdateCountryRequest(string Name, string IsoCode);

// --- ManpowerTypes ---------------------------------------------------------

public sealed record ManpowerTypeListItem(
    Guid Id,
    string Name,
    string? Description,
    bool IsActive);

public sealed record ManpowerTypeDetail(
    Guid Id,
    string Name,
    string? Description,
    bool IsActive,
    DateTimeOffset CreatedAtUtc,
    DateTimeOffset? UpdatedAtUtc,
    string RowVersion,
    string? LegacySystemId = null);

public sealed record ManpowerTypeOption(Guid Id, string Name);
public sealed record ServiceAllowance(Guid ServiceId, string Name, bool IsActive, bool IsAllowed);

public sealed record CreateManpowerTypeRequest(string Name, string? Description, string? LegacySystemId = null);
public sealed record UpdateManpowerTypeRequest(string Name, string? Description, string? LegacySystemId = null);

// --- Licenses --------------------------------------------------------------

public sealed record LicenseListItem(
    Guid Id,
    string Code,
    string Name,
    string? Description,
    bool IsActive);

public sealed record LicenseDetail(
    Guid Id,
    string Code,
    string Name,
    string? Description,
    bool IsActive,
    DateTimeOffset CreatedAtUtc,
    DateTimeOffset? UpdatedAtUtc,
    string RowVersion);

public sealed record LicenseOption(Guid Id, string Code, string Name);

public sealed record CreateLicenseRequest(string Code, string Name, string? Description);
public sealed record UpdateLicenseRequest(string Name, string? Description);

// --- Services --------------------------------------------------------------

public sealed record ServiceListItem(Guid Id, string Name, string? Description, bool IsActive, bool IsSystem);
public sealed record ServiceDetail(Guid Id, string Name, string? Description, bool IsActive, bool IsSystem, DateTimeOffset CreatedAtUtc, DateTimeOffset? UpdatedAtUtc, string RowVersion, string? LegacySystemId = null);
public sealed record ServiceOption(Guid Id, string Name, bool IsAircraftPerLanding);
public sealed record ManpowerTypeAllowance(Guid ManpowerTypeId, string Name, bool IsActive, bool IsAllowed);
public sealed record CreateServiceRequest(string Name, string? Description, string? LegacySystemId = null);
public sealed record UpdateServiceRequest(string Name, string? Description, string? LegacySystemId = null);
public sealed record UpdateServiceAllowancesRequest(IReadOnlyList<Guid> ServiceIds);
public sealed record UpdateManpowerTypeAllowancesRequest(IReadOnlyList<Guid> ManpowerTypeIds);

// --- OperationTypes --------------------------------------------------------

public sealed record OperationTypeListItem(Guid Id, string Name, string? Description, bool IsActive, bool IsSystem);
public sealed record OperationTypeDetail(Guid Id, string Name, string? Description, bool IsActive, bool IsSystem, DateTimeOffset CreatedAtUtc, DateTimeOffset? UpdatedAtUtc, string RowVersion, string? LegacySystemId = null);
public sealed record OperationTypeOption(Guid Id, string Name);
public sealed record CreateOperationTypeRequest(string Name, string? Description, string? LegacySystemId = null);
public sealed record UpdateOperationTypeRequest(string Name, string? Description, string? LegacySystemId = null);

// --- AircraftTypes ---------------------------------------------------------

public enum AircraftManufacturer
{
    Boeing,
    Airbus,
    Embraer,
    ATR,
    Bombardier,
    Other
}

public sealed record AircraftTypeListItem(Guid Id, AircraftManufacturer Manufacturer, string Model, string? Notes, bool IsActive);
public sealed record AircraftTypeDetail(Guid Id, AircraftManufacturer Manufacturer, string Model, string? Notes, bool IsActive, DateTimeOffset CreatedAtUtc, DateTimeOffset? UpdatedAtUtc, string RowVersion, string? LegacySystemId = null);
public sealed record AircraftTypeOption(Guid Id, AircraftManufacturer Manufacturer, string Model);
public sealed record CreateAircraftTypeRequest(AircraftManufacturer Manufacturer, string Model, string? Notes, string? LegacySystemId = null);
public sealed record UpdateAircraftTypeRequest(AircraftManufacturer Manufacturer, string Model, string? Notes, string? LegacySystemId = null);

// --- Tools ----------------------------------------------------------------

public enum ResourceCalculationType
{
    Quantity = 0,
    Duration = 1
}

public sealed record ToolListItem(
    Guid Id,
    string Name,
    string? Description,
    bool IsActive,
    int EquipmentCount,
    ResourceCalculationType CalculationType);
public sealed record ToolEquipmentModel(Guid Id, string FactoryId, string SerialId, DateOnly? CalibrationDate);
public sealed record ToolDetail(
    Guid Id,
    string Name,
    string? Description,
    bool IsActive,
    DateTimeOffset CreatedAtUtc,
    DateTimeOffset? UpdatedAtUtc,
    string RowVersion,
    IReadOnlyList<ToolEquipmentModel> Equipments,
    ResourceCalculationType CalculationType,
    string? LegacySystemId = null);
public sealed record ToolOption(Guid Id, string Name, ResourceCalculationType CalculationType);
public sealed record ToolEquipmentRequest(Guid? Id, string FactoryId, string SerialId, DateOnly? CalibrationDate);
public sealed record CreateToolRequest(
    string Name,
    string? Description,
    IReadOnlyList<ToolEquipmentRequest> Equipments,
    ResourceCalculationType CalculationType,
    string? LegacySystemId = null);
public sealed record UpdateToolRequest(
    string Name,
    string? Description,
    IReadOnlyList<ToolEquipmentRequest> Equipments,
    ResourceCalculationType CalculationType,
    string? LegacySystemId = null);

// --- Materials -------------------------------------------------------------

public sealed record MaterialListItem(
    Guid Id,
    string Name,
    string? Description,
    bool IsActive,
    ResourceCalculationType CalculationType);
public sealed record MaterialDetail(
    Guid Id,
    string Name,
    string? Description,
    bool IsActive,
    DateTimeOffset CreatedAtUtc,
    DateTimeOffset? UpdatedAtUtc,
    string RowVersion,
    ResourceCalculationType CalculationType,
    string? LegacySystemId = null);
public sealed record MaterialOption(Guid Id, string Name, ResourceCalculationType CalculationType);
public sealed record CreateMaterialRequest(
    string Name,
    string? Description,
    ResourceCalculationType CalculationType,
    string? LegacySystemId = null);
public sealed record UpdateMaterialRequest(
    string Name,
    string? Description,
    ResourceCalculationType CalculationType,
    string? LegacySystemId = null);

// --- GeneralSupports -------------------------------------------------------

public sealed record GeneralSupportListItem(
    Guid Id,
    string Name,
    string? Description,
    bool IsActive,
    ResourceCalculationType CalculationType);
public sealed record GeneralSupportDetail(
    Guid Id,
    string Name,
    string? Description,
    bool IsActive,
    DateTimeOffset CreatedAtUtc,
    DateTimeOffset? UpdatedAtUtc,
    string RowVersion,
    ResourceCalculationType CalculationType,
    string? LegacySystemId = null);
public sealed record GeneralSupportOption(Guid Id, string Name, ResourceCalculationType CalculationType);
public sealed record CreateGeneralSupportRequest(
    string Name,
    string? Description,
    ResourceCalculationType CalculationType,
    string? LegacySystemId = null);
public sealed record UpdateGeneralSupportRequest(
    string Name,
    string? Description,
    ResourceCalculationType CalculationType,
    string? LegacySystemId = null);

// --- Stations --------------------------------------------------------------

public sealed record StationListItem(
    Guid Id,
    string IataCode,
    string? IcaoCode,
    string Name,
    string? City,
    Guid CountryId,
    string CountryName,
    bool IsActive);

public sealed record StationDetail(
    Guid Id,
    string IataCode,
    string? IcaoCode,
    string Name,
    string? City,
    Guid CountryId,
    string CountryName,
    bool IsActive,
    DateTimeOffset CreatedAtUtc,
    DateTimeOffset? UpdatedAtUtc,
    string RowVersion,
    string TimeZoneId,
    string? LegacySystemId = null,
    GeoCoordinatesModel? GeoCoordinates = null,
    StationFlightReport? FlightReport = null);

public sealed record StationFlightReport(
    bool Enabled,
    TimeOnly StartTime,
    int IntervalHours,
    IReadOnlyList<StationFlightReportRecipient> Recipients,
    IReadOnlyList<string> Statuses);

public sealed record StationFlightReportRecipient(string Name, string Email);

public sealed record GeoCoordinatesModel(decimal Latitude, decimal Longitude);

public sealed record StationOption(Guid Id, string IataCode, string Name, string TimeZoneId);

public sealed record StationTimeZoneOption(string Id, string DisplayName);

public sealed record NewStationStaffRequest(
    string FullName,
    string EmployeeId,
    string Email,
    Guid ManpowerTypeId,
    EmploymentContractRequest? EmploymentContract,
    IReadOnlyList<DayOfWeek>? WorkingDays,
    IReadOnlyList<StaffLicenseRequest>? Licenses,
    Guid? PortalAccessRoleId);

public sealed record CreateStationRequest(
    string IataCode,
    string? IcaoCode,
    string Name,
    string? City,
    Guid CountryId,
    IReadOnlyList<NewStationStaffRequest>? Staff,
    string TimeZoneId,
    string? LegacySystemId = null,
    GeoCoordinatesModel? GeoCoordinates = null,
    StationFlightReport? FlightReport = null);
public sealed record UpdateStationRequest(string IataCode, string? IcaoCode, string Name, string? City, Guid CountryId,
    string TimeZoneId, string? LegacySystemId = null, GeoCoordinatesModel? GeoCoordinates = null,
    StationFlightReport? FlightReport = null);

// --- Customers -------------------------------------------------------------

public sealed record CustomerListItem(
    Guid Id,
    string? IataCode,
    string? IcaoCode,
    string Name,
    Guid CountryId,
    string CountryName,
    string? LogoFileReference,
    bool IsActive,
    bool IsSystem,
    int ContactCount);

public sealed record AddressModel(string? Line1, string? Line2, string? City, string? Region, string? PostalCode);

public sealed record CustomerContactModel(
    Guid Id,
    string Name,
    string? JobTitle,
    string Email,
    string? PendingLoginEmail,
    string? LoginEmailChangeFailureReason,
    string? Phone,
    Guid? LinkedUserId,
    string PortalState,
    string? PortalFailureReason,
    bool IsActive,
    DateTimeOffset CreatedAtUtc,
    DateTimeOffset? UpdatedAtUtc);

public sealed record CustomerDetail(
    Guid Id,
    string? IataCode,
    string? IcaoCode,
    string Name,
    Guid CountryId,
    string CountryName,
    string? OfficialEmail,
    string? OfficialPhone,
    string? LogoFileReference,
    AddressModel Address,
    bool IsActive,
    bool IsSystem,
    DateTimeOffset CreatedAtUtc,
    DateTimeOffset? UpdatedAtUtc,
    string RowVersion,
    IReadOnlyList<CustomerContactModel> Contacts,
    string? LegacySystemId = null);

public sealed record CustomerOption(Guid Id, string? IataCode, string Name);

public sealed record AddressRequest(string? Line1, string? Line2, string? City, string? Region, string? PostalCode);
public sealed record CustomerContactRequest(Guid? Id, string Name, string? JobTitle, string Email, string? Phone, Guid? PortalAccessRoleId);

public sealed record CreateCustomerRequest(
    string? IataCode,
    string? IcaoCode,
    string Name,
    Guid CountryId,
    string? OfficialEmail,
    string? OfficialPhone,
    AddressRequest Address,
    IReadOnlyList<CustomerContactRequest> Contacts,
    string? LegacySystemId = null);

public sealed record UpdateCustomerRequest(
    string? IataCode,
    string? IcaoCode,
    string Name,
    Guid CountryId,
    string? OfficialEmail,
    string? OfficialPhone,
    AddressRequest Address,
    string? LegacySystemId = null);

public sealed record AddCustomerContactRequest(string Name, string? JobTitle, string Email, string? Phone, Guid? PortalAccessRoleId);
public sealed record UpdateCustomerContactRequest(string Name, string? JobTitle, string Email, string? Phone);

// --- StaffMembers ----------------------------------------------------------

public sealed record StaffMemberListItem(
    Guid Id,
    string FullName,
    string EmployeeId,
    string Email,
    Guid StationId,
    string StationCode,
    Guid ManpowerTypeId,
    string ManpowerTypeName,
    bool IsActive);

public sealed record StaffMemberOption(
    Guid Id,
    string FullName,
    string EmployeeId,
    Guid StationId,
    string StationCode,
    string ManpowerTypeName);

public sealed record StaffAllocationOverview(
    IReadOnlyList<StaffAllocationStation> Stations,
    IReadOnlyList<StaffAllocationMember> StaffMembers);

public sealed record StaffAllocationStation(
    Guid Id,
    string IataCode,
    string Name,
    string? City);

public sealed record StaffAllocationMember(
    Guid Id,
    string FullName,
    string EmployeeId,
    Guid StationId,
    Guid ManpowerTypeId,
    string ManpowerTypeName,
    string RowVersion,
    IReadOnlyList<StaffAllocationLicense> Licenses);

public sealed record StaffAllocationLicense(
    Guid LicenseId,
    string Code,
    string Name,
    string LicenseNumber);

public sealed record ReassignStaffMemberStationRequest(Guid StationId);

public sealed record EmploymentContractModel(DateOnly StartDate, DateOnly? EndDate);

public sealed record StaffMemberLicenseModel(Guid Id, Guid LicenseId, string LicenseCode, string LicenseName, string LicenseNumber);

public sealed record StaffMemberDetail(
    Guid Id,
    string FullName,
    string EmployeeId,
    string Email,
    string? PendingLoginEmail,
    string? LoginEmailChangeFailureReason,
    Guid StationId,
    string StationCode,
    string StationName,
    Guid ManpowerTypeId,
    string ManpowerTypeName,
    EmploymentContractModel? EmploymentContract,
    IReadOnlyList<DayOfWeek>? WorkingDays,
    Guid? LinkedUserId,
    string PortalState,
    string? PortalFailureReason,
    bool IsActive,
    DateTimeOffset CreatedAtUtc,
    DateTimeOffset? UpdatedAtUtc,
    string RowVersion,
    IReadOnlyList<StaffMemberLicenseModel> Licenses,
    string? LegacySystemId = null);

public sealed record EmploymentContractRequest(DateOnly StartDate, DateOnly? EndDate);
public sealed record StaffLicenseRequest(Guid? Id, Guid LicenseId, string LicenseNumber);

public sealed record CreateStaffMemberRequest(
    string FullName,
    string EmployeeId,
    string Email,
    Guid StationId,
    Guid ManpowerTypeId,
    EmploymentContractRequest? EmploymentContract,
    IReadOnlyList<DayOfWeek>? WorkingDays,
    IReadOnlyList<StaffLicenseRequest> Licenses,
    Guid? PortalAccessRoleId,
    string? LegacySystemId = null);

public sealed record UpdateStaffMemberRequest(
    string FullName,
    string EmployeeId,
    string Email,
    Guid StationId,
    Guid ManpowerTypeId,
    EmploymentContractRequest? EmploymentContract,
    IReadOnlyList<DayOfWeek>? WorkingDays,
    IReadOnlyList<StaffLicenseRequest> Licenses,
    string? LegacySystemId = null);

// --- Portal access ---------------------------------------------------------

/// <summary>Requests an invited portal account for a StaffMember/CustomerContact using a compatible role.</summary>
public sealed record GrantPortalAccessRequest(Guid RoleId);

// --- ATA Chapters ----------------------------------------------------------

public sealed record AtaChapterCategoryModel(Guid Id, string Name, bool IsActive,
    DateTimeOffset CreatedAtUtc, DateTimeOffset? UpdatedAtUtc, string RowVersion);
public sealed record AtaChapterModel(Guid Id, Guid CategoryId, string CategoryName, string Code, string Title,
    bool IsActive, bool CategoryIsActive, DateTimeOffset CreatedAtUtc, DateTimeOffset? UpdatedAtUtc, string RowVersion)
{
    public string Label => $"{Code}. {Title}";
}
public sealed record SaveAtaChapterCategoryRequest(string Name);
public sealed record SaveAtaChapterRequest(Guid CategoryId, string Code, string Title);
