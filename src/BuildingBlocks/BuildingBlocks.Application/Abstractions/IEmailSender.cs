namespace BuildingBlocks.Application.Abstractions;

/// <summary>An outbound email with an HTML body, an optional plain-text alternative, and optional file attachments.</summary>
public sealed record EmailMessage(
    string ToEmail,
    string ToName,
    string Subject,
    string HtmlBody,
    IReadOnlyList<EmailAttachment>? Attachments = null,
    string? PlainTextBody = null);

public sealed record EmailAttachment(string FileName, string ContentType, byte[] Content);

/// <summary>
/// Transport-agnostic email delivery. v1.0.0 ships an SMTP sender and a no-op sender selected by
/// configuration; callers (e.g. Identity invitations) never talk to SMTP directly.
/// </summary>
public interface IEmailSender
{
    /// <summary>True when a real transport is configured and enabled.</summary>
    public bool IsEnabled { get; }

    public Task SendAsync(EmailMessage message, CancellationToken cancellationToken = default);
}
