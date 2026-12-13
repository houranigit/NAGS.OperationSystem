using MasterData.Contracts;
using MasterData.Domain.LegacySystem;
using BuildingBlocks.Domain.Aggregates;
using BuildingBlocks.Domain.Auditing;
using BuildingBlocks.Domain.Results;

namespace MasterData.Domain.Stations;

/// <summary>
/// An airport station the operation works at. Identified by a unique 3-letter IATA code with an
/// optional unique 4-letter ICAO code. References an active <see cref="Countries.Country"/>.
/// Long-lived master data with an active/inactive lifecycle; never hard-deleted.
/// </summary>
public sealed class Station : AggregateRoot<Guid>, ILegacySystemIdentified, IAuditable
{
    private Station() { }

    string IAuditable.AuditEntityType => "Station";
    Guid IAuditable.AuditEntityId => Id;

    public string IataCode { get; private set; } = null!;
    public string? IcaoCode { get; private set; }
    public string Name { get; private set; } = null!;
    public string? City { get; private set; }
    public Guid CountryId { get; private set; }
    public GeoCoordinates? GeoCoordinates { get; private set; }
    public string TimeZoneId { get; private set; } = "Etc/UTC";
    public StationFlightReportSettings? FlightReport { get; private set; }
    public DateTimeOffset? FirstFlightReportUtc { get; private set; }
    public bool IsActive { get; private set; }
    public DateTimeOffset CreatedAtUtc { get; private set; }
    public DateTimeOffset? UpdatedAtUtc { get; private set; }

    /// <summary>Optimistic-concurrency token surfaced to clients as an ETag.</summary>
    public byte[] RowVersion { get; private set; } = [];
    public string? LegacySystemId { get; private set; }

    public Result SetLegacySystemId(string? value, DateTimeOffset now)
    {
        var normalized = LegacySystemIdRules.Normalize(value);
        if (normalized.IsFailure)
            return normalized.Error;

        if (LegacySystemId == normalized.Value)
            return Result.Success();

        LegacySystemId = normalized.Value;
        UpdatedAtUtc = now;
        return Result.Success();
    }

    public static Result<Station> Create(
        string? iataCode,
        string? icaoCode,
        string? name,
        string? city,
        Guid countryId,
        DateTimeOffset now,
        Guid? id = null,
        GeoCoordinates? geoCoordinates = null,
        string? timeZoneId = "Etc/UTC")
    {
        var iataCheck = NormalizeIata(iataCode);
        if (iataCheck.IsFailure)
            return iataCheck.Error;

        var icaoCheck = NormalizeIcao(icaoCode);
        if (icaoCheck.IsFailure)
            return icaoCheck.Error;

        var nameCheck = ValidateName(name);
        if (nameCheck.IsFailure)
            return nameCheck.Error;

        var cityCheck = ValidateCity(city);
        if (cityCheck.IsFailure)
            return cityCheck.Error;

        var zoneCheck = NormalizeTimeZoneId(timeZoneId);
        if (zoneCheck.IsFailure)
            return zoneCheck.Error;

        if (countryId == Guid.Empty)
            return Error.Validation("A country is required.", "MasterData.Station.CountryRequired");

        return new Station
        {
            Id = id ?? Guid.NewGuid(),
            IataCode = iataCheck.Value,
            IcaoCode = icaoCheck.Value,
            Name = nameCheck.Value,
            City = cityCheck.Value,
            CountryId = countryId,
            GeoCoordinates = geoCoordinates,
            TimeZoneId = zoneCheck.Value,
            IsActive = true,
            CreatedAtUtc = now
        };
    }

    public Result Update(
        string? iataCode,
        string? icaoCode,
        string? name,
        string? city,
        Guid countryId,
        DateTimeOffset now,
        GeoCoordinates? geoCoordinates = null,
        string? timeZoneId = null)
    {
        var iataCheck = NormalizeIata(iataCode);
        if (iataCheck.IsFailure)
            return iataCheck.Error;

        var icaoCheck = NormalizeIcao(icaoCode);
        if (icaoCheck.IsFailure)
            return icaoCheck.Error;

        var nameCheck = ValidateName(name);
        if (nameCheck.IsFailure)
            return nameCheck.Error;

        var cityCheck = ValidateCity(city);
        if (cityCheck.IsFailure)
            return cityCheck.Error;

        var zoneCheck = NormalizeTimeZoneId(timeZoneId ?? TimeZoneId);
        if (zoneCheck.IsFailure)
            return zoneCheck.Error;

        if (countryId == Guid.Empty)
            return Error.Validation("A country is required.", "MasterData.Station.CountryRequired");

        IataCode = iataCheck.Value;
        IcaoCode = icaoCheck.Value;
        Name = nameCheck.Value;
        City = cityCheck.Value;
        CountryId = countryId;
        GeoCoordinates = geoCoordinates;
        if (TimeZoneId != zoneCheck.Value)
        {
            TimeZoneId = zoneCheck.Value;
            ResetReportSchedule(now);
        }
        UpdatedAtUtc = now;
        return Result.Success();
    }

    public Result SetFlightReport(StationFlightReportSettings settings, DateTimeOffset now)
    {
        var normalized = StationFlightReportRules.Normalize(settings);
        if (normalized.IsFailure)
            return normalized.Error;

        var report = normalized.Value;
        var scheduleChanged = FlightReport is null || FlightReport.Enabled != report.Enabled
            || FlightReport.StartTime != report.StartTime || FlightReport.IntervalHours != report.IntervalHours;

        if (!scheduleChanged && FlightReport!.Recipients.SequenceEqual(report.Recipients)
            && FlightReport.Statuses.SequenceEqual(report.Statuses))
            return Result.Success();

        FlightReport = report;
        if (scheduleChanged)
            ResetReportSchedule(now);

        UpdatedAtUtc = now;
        return Result.Success();
    }

    private void ResetReportSchedule(DateTimeOffset now) =>
        FirstFlightReportUtc = IsActive && FlightReport is { Enabled: true } report
            ? StationFlightReportRules.FirstSendUtc(report.StartTime, TimeZoneId, now)
            : null;

    public Result Activate(DateTimeOffset now)
    {
        if (IsActive)
            return Result.Success();

        IsActive = true;
        ResetReportSchedule(now);
        UpdatedAtUtc = now;
        return Result.Success();
    }

    public Result Deactivate(DateTimeOffset now)
    {
        if (!IsActive)
            return Result.Success();

        IsActive = false;
        FirstFlightReportUtc = null;
        UpdatedAtUtc = now;
        return Result.Success();
    }

    private static Result<string> NormalizeTimeZoneId(string? timeZoneId)
    {
        if (string.IsNullOrWhiteSpace(timeZoneId))
            return Error.Validation("A valid IANA time zone is required.", "MasterData.Station.TimeZoneInvalid");

        var normalized = timeZoneId.Trim();
        if (normalized.Length is 0 or > 128)
            return Error.Validation("A valid IANA time zone is required.", "MasterData.Station.TimeZoneInvalid");

        try
        {
            var zone = TimeZoneInfo.FindSystemTimeZoneById(normalized);
            if (normalized != "UTC" && !zone.HasIanaId)
                return Error.Validation("Use an IANA time zone, such as Asia/Riyadh.", "MasterData.Station.TimeZoneInvalid");
            return normalized;
        }
        catch (TimeZoneNotFoundException)
        {
            return Error.Validation("The station time zone is not recognized.", "MasterData.Station.TimeZoneInvalid");
        }
        catch (InvalidTimeZoneException)
        {
            return Error.Validation("The station time zone is invalid.", "MasterData.Station.TimeZoneInvalid");
        }
    }

    private static Result<string> NormalizeIata(string? iataCode)
    {
        if (string.IsNullOrWhiteSpace(iataCode))
            return Error.Validation("IATA code is required.", "MasterData.Station.IataRequired");

        var normalized = iataCode.Trim().ToUpperInvariant();
        if (normalized.Length != 3 || !normalized.All(char.IsAsciiLetter))
            return Error.Validation("IATA code must be exactly three letters.", "MasterData.Station.IataInvalid");

        return normalized;
    }

    private static Result<string?> NormalizeIcao(string? icaoCode)
    {
        if (string.IsNullOrWhiteSpace(icaoCode))
            return Result.Success<string?>(null);

        var normalized = icaoCode.Trim().ToUpperInvariant();
        if (normalized.Length != 4 || !normalized.All(char.IsAsciiLetter))
            return Error.Validation("ICAO code must be exactly four letters.", "MasterData.Station.IcaoInvalid");

        return Result.Success<string?>(normalized);
    }

    private static Result<string> ValidateName(string? name)
    {
        if (string.IsNullOrWhiteSpace(name))
            return Error.Validation("Station name is required.", "MasterData.Station.NameRequired");

        var trimmed = name.Trim();
        if (trimmed.Length > 150)
            return Error.Validation("Station name must be at most 150 characters.", "MasterData.Station.NameTooLong");

        return trimmed;
    }

    private static Result<string?> ValidateCity(string? city)
    {
        if (string.IsNullOrWhiteSpace(city))
            return Result.Success<string?>(null);

        var trimmed = city.Trim();
        if (trimmed.Length > 100)
            return Error.Validation("City must be at most 100 characters.", "MasterData.Station.CityTooLong");

        return Result.Success<string?>(trimmed);
    }
}
