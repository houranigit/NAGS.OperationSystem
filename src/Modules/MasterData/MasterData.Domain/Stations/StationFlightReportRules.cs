using System.Net.Mail;
using BuildingBlocks.Domain.Results;
using MasterData.Contracts;
using MasterData.Contracts.Readers;
using MasterData.Domain.Customers;

namespace MasterData.Domain.Stations;

internal static class StationFlightReportRules
{
    public static Result<StationFlightReportSettings> Normalize(StationFlightReportSettings settings)
    {
        if (settings.StartTime.Ticks % TimeSpan.TicksPerMinute != 0)
            return Error.Validation("Enter the report time in hours and minutes.", "MasterData.Station.FlightReport.StartTime");

        if (settings.IntervalHours is < 1 or > 8760)
            return Error.Validation("The report interval must be between 1 and 8760 hours.", "MasterData.Station.FlightReport.Interval");

        var statuses = (settings.Statuses ?? []).Distinct(StringComparer.Ordinal).ToArray();
        if (settings.Enabled && statuses.Length == 0)
            return Error.Validation("Select at least one flight status.", "MasterData.Station.FlightReport.StatusRequired");

        if (statuses.Any(s => s is not ("Scheduled" or "DueSoon" or "ArrivalNotRecorded" or "OnGround"
            or "ReturnedToRamp" or "Departed" or "AutoClosed" or "Canceled" or "Conflict")))
            return Error.Validation("Select a valid flight status.", "MasterData.Station.FlightReport.StatusInvalid");

        var recipients = new List<StationFlightReportRecipient>();
        var addresses = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var recipient in settings.Recipients ?? [])
        {
            var name = recipient?.Name?.Trim();
            if (string.IsNullOrEmpty(name) || name.Length > 200 || name.Any(char.IsControl))
                return Error.Validation("Each recipient needs a name of up to 200 characters.", "MasterData.Station.FlightReport.NameInvalid");

            var email = recipient?.Email?.Trim().ToLowerInvariant();
            if (string.IsNullOrEmpty(email) || email.Length > 256 || email.Any(char.IsControl)
                || !EmailValidation.IsValid(email) || !MailAddress.TryCreate(email, out var address) || address.Address != email)
                return Error.Validation("Enter a valid email address for each recipient.", "MasterData.Station.FlightReport.EmailInvalid");

            if (!addresses.Add(email))
                return Error.Validation("Recipient email addresses must be unique.", "MasterData.Station.FlightReport.EmailDuplicate");

            recipients.Add(new(name, email));
        }

        if (settings.Enabled && recipients.Count == 0)
            return Error.Validation("Add at least one report recipient.", "MasterData.Station.FlightReport.RecipientRequired");

        return settings with { Recipients = recipients.AsReadOnly(), Statuses = Array.AsReadOnly(statuses) };
    }

    public static DateTimeOffset FirstSendUtc(TimeOnly startTime, string timeZoneId, DateTimeOffset now)
    {
        var zone = TimeZoneInfo.FindSystemTimeZoneById(timeZoneId);
        var today = DateOnly.FromDateTime(TimeZoneInfo.ConvertTime(now, zone).Date);
        for (var date = today; ; date = date.AddDays(1))
        {
            var local = date.ToDateTime(startTime);
            // Move a skipped time to the first valid minute. On a repeated hour use the next occurrence.
            while (zone.IsInvalidTime(local))
                local = local.AddMinutes(1);

            var offsets = zone.IsAmbiguousTime(local)
                ? zone.GetAmbiguousTimeOffsets(local)
                : [zone.GetUtcOffset(local)];
            foreach (var offset in offsets.OrderDescending())
            {
                var candidate = new DateTimeOffset(local, offset).ToUniversalTime();
                if (candidate >= now)
                    return candidate;
            }
        }
    }
}
