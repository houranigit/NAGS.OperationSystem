using System.Net.Mail;
using OperationsSystem.Blazor.Client.Api;
using OperationsSystem.Blazor.Client.Features.Operations;
using OperationsSystem.Blazor.Client.Localization;

namespace OperationsSystem.Blazor.Client.Features.Stations.Components;

internal sealed class StationFlightReportDraft(StationFlightReport? saved = null)
{
    public bool Enabled { get; set; } = saved?.Enabled ?? false;
    public TimeOnly? StartTime { get; set; } = saved?.StartTime ?? new TimeOnly(12, 0);
    public int? IntervalHours { get; set; } = saved?.IntervalHours ?? 8;
    public List<RecipientRow> Recipients { get; } = saved?.Recipients.Count > 0
        ? saved.Recipients.Select(r => new RecipientRow { Name = r.Name, Email = r.Email }).ToList()
        : [new()];
    public FlightStatusOption[] Options { get; } = FlightStatusOption.CreateOptions();
    public HashSet<string> Statuses { get; } = new(saved?.Statuses ?? []);

    public void SetStatus(string status, bool selected)
    {
        if (selected)
            Statuses.Add(status);
        else
            Statuses.Remove(status);
    }

    public string? Validate()
    {
        if (!Enabled)
            return null;

        if (StartTime is null || IntervalHours is null or < 1 or > 8760)
            return UiStrings.Stations.ReportScheduleRequired;

        if (Recipients.Count == 0)
            return UiStrings.Stations.ReportRecipientRequired;

        var addresses = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var row in Recipients)
        {
            var email = row.Email.Trim();
            if (string.IsNullOrWhiteSpace(row.Name) || row.Name.Any(char.IsControl)
                || email.Any(char.IsWhiteSpace) || !MailAddress.TryCreate(email, out var address)
                || address.Address != email || !address.Host.Contains('.'))
                return UiStrings.Stations.ReportRecipientRequired;

            if (!addresses.Add(email))
                return UiStrings.Stations.ReportDuplicateEmail;
        }

        return Statuses.Count == 0 ? UiStrings.Stations.ReportStatusRequired : null;
    }

    public StationFlightReport? ToRequest()
    {
        if (!Enabled)
            return saved is null ? null : saved with { Enabled = false };

        return new StationFlightReport(true, StartTime!.Value, IntervalHours!.Value,
            Recipients.Select(r => new StationFlightReportRecipient(r.Name.Trim(), r.Email.Trim())).ToList(),
            Options.Where(o => Statuses.Contains(o.Value)).Select(o => o.Value).ToList());
    }

    internal sealed class RecipientRow
    {
        public string Name { get; set; } = string.Empty;
        public string Email { get; set; } = string.Empty;
    }
}
