using System.Net.Mail;
using OperationsSystem.Blazor.Client.Api;
using OperationsSystem.Blazor.Client.Features.Operations;
using OperationsSystem.Blazor.Client.Localization;
using OperationsSystem.Blazor.Client.Shared;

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

    public void Validate(DialogValidation validation)
    {
        if (!Enabled)
            return;

        if (StartTime is null)
            validation.Add(nameof(StartTime), UiStrings.Stations.ReportScheduleRequired);
        if (IntervalHours is null or < 1 or > 8760)
            validation.Add(nameof(IntervalHours), UiStrings.Stations.ReportScheduleRequired);
        if (Recipients.Count == 0)
            validation.Add(nameof(Recipients), UiStrings.Stations.ReportRecipientRequired);

        foreach (var row in Recipients)
        {
            if (string.IsNullOrWhiteSpace(row.Name) || row.Name.Any(char.IsControl))
                validation.Add(row.NameField, UiStrings.StaffMembers.NameRequired);

            var email = row.Email?.Trim();
            if (string.IsNullOrEmpty(email) || email.Any(char.IsWhiteSpace) || !MailAddress.TryCreate(email, out var address)
                || address.Address != email || !address.Host.Contains('.'))
                validation.Add(row.EmailField, UiStrings.StaffMembers.EmailRequired);
        }

        var duplicates = Recipients.Where(r => !validation.HasError(r.EmailField))
            .GroupBy(r => r.Email.Trim(), StringComparer.OrdinalIgnoreCase).Where(group => group.Count() > 1);
        foreach (var row in duplicates.SelectMany(group => group))
            validation.Add(row.EmailField, UiStrings.Stations.ReportDuplicateEmail);

        if (Statuses.Count == 0)
            validation.Add(nameof(Statuses), UiStrings.Stations.ReportStatusRequired);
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
        private readonly Guid validationId = Guid.NewGuid();
        public string NameField => DialogValidation.Field(validationId, nameof(Name));
        public string EmailField => DialogValidation.Field(validationId, nameof(Email));
        public string Name { get; set; } = string.Empty;
        public string Email { get; set; } = string.Empty;
    }
}
