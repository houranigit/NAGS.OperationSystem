using MasterData.Domain.AircraftTypes;
using MasterData.Application.Contracts;
using MasterData.Contracts;
using MasterData.Contracts.Resources;

namespace MasterData.Api.Endpoints;

// Countries
public sealed record CreateCountryRequest(string Name, string IsoCode);
public sealed record UpdateCountryRequest(string Name, string IsoCode);

// ManpowerTypes
public sealed record CreateManpowerTypeRequest(string Name, string? Description, string? LegacySystemId = null);
public sealed record UpdateManpowerTypeRequest(string Name, string? Description, string? LegacySystemId = null);
public sealed record UpdateServiceAllowancesRequest(IReadOnlyList<Guid>? ServiceIds);

// Licenses
public sealed record CreateLicenseRequest(string Code, string Name, string? Description);
public sealed record UpdateLicenseRequest(string Name, string? Description);

// Services
public sealed record CreateServiceRequest(string Name, string? Description, string? LegacySystemId = null);
public sealed record UpdateServiceRequest(string Name, string? Description, string? LegacySystemId = null);
public sealed record UpdateManpowerTypeAllowancesRequest(IReadOnlyList<Guid>? ManpowerTypeIds);

// OperationTypes
public sealed record CreateOperationTypeRequest(string Name, string? Description, string? LegacySystemId = null);
public sealed record UpdateOperationTypeRequest(string Name, string? Description, string? LegacySystemId = null);

// AircraftTypes
public sealed record CreateAircraftTypeRequest(AircraftManufacturer Manufacturer, string Model, string? Notes, string? LegacySystemId = null);
public sealed record UpdateAircraftTypeRequest(AircraftManufacturer Manufacturer, string Model, string? Notes, string? LegacySystemId = null);

// Tools
public sealed record ToolEquipmentRequest(Guid? Id, string FactoryId, string SerialId, DateOnly? CalibrationDate);
public sealed record CreateToolRequest(
    string Name,
    string? Description,
    IReadOnlyList<ToolEquipmentRequest>? Equipments,
    ResourceCalculationType? CalculationType = null,
    string? LegacySystemId = null);
public sealed record UpdateToolRequest(
    string Name,
    string? Description,
    IReadOnlyList<ToolEquipmentRequest>? Equipments,
    ResourceCalculationType? CalculationType = null,
    string? LegacySystemId = null);

// Materials
public sealed record CreateMaterialRequest(
    string Name,
    string? Description,
    ResourceCalculationType? CalculationType = null,
    string? LegacySystemId = null);
public sealed record UpdateMaterialRequest(
    string Name,
    string? Description,
    ResourceCalculationType? CalculationType = null,
    string? LegacySystemId = null);

// GeneralSupports
public sealed record CreateGeneralSupportRequest(
    string Name,
    string? Description,
    ResourceCalculationType? CalculationType = null,
    string? LegacySystemId = null);
public sealed record UpdateGeneralSupportRequest(
    string Name,
    string? Description,
    ResourceCalculationType? CalculationType = null,
    string? LegacySystemId = null);

// Stations
public sealed record CreateStationRequest(
    string IataCode,
    string? IcaoCode,
    string Name,
    string? City,
    Guid CountryId,
    IReadOnlyList<NewStationStaffRequest>? Staff,
    string TimeZoneId,
    string? LegacySystemId = null,
    GeoCoordinatesInput? GeoCoordinates = null,
    StationFlightReportSettings? FlightReport = null);
public sealed record UpdateStationRequest(string IataCode, string? IcaoCode, string Name, string? City, Guid CountryId, string TimeZoneId,
    string? LegacySystemId = null, GeoCoordinatesInput? GeoCoordinates = null, StationFlightReportSettings? FlightReport = null);

public sealed record NewStationStaffRequest(
    string FullName,
    string EmployeeId,
    string Email,
    Guid ManpowerTypeId,
    EmploymentContractRequest? EmploymentContract,
    IReadOnlyList<DayOfWeek>? WorkingDays,
    IReadOnlyList<StaffLicenseRequest>? Licenses,
    Guid? PortalAccessRoleId);

// Customers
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
    IReadOnlyList<CustomerContactRequest>? Contacts,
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

// Portal access
public sealed record GrantPortalAccessRequest(Guid RoleId);

// StaffMembers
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
    IReadOnlyList<StaffLicenseRequest>? Licenses,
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
    IReadOnlyList<StaffLicenseRequest>? Licenses,
    string? LegacySystemId = null);

public sealed record ReassignStaffMemberStationRequest(Guid StationId);

// ATA chapters
public sealed record CreateAtaChapterCategoryRequest(string Name);
public sealed record UpdateAtaChapterCategoryRequest(string Name);
public sealed record CreateAtaChapterRequest(Guid CategoryId, string Code, string Title);
public sealed record UpdateAtaChapterRequest(Guid CategoryId, string Code, string Title);
