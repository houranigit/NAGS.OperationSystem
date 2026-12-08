using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Messaging;
using BuildingBlocks.Contracts.Email;
using System.Text.Json;

namespace BuildingBlocks.Application.Email;

/// <summary>Enqueues a durable email into the calling module's outbox with encrypted bodies and attachments.</summary>
public static class EmailOutboxExtensions
{
    public static void EnqueueEmail(
        this IOutboxDbContext db,
        IEmailContentProtector protector,
        EmailMessage message,
        string? kind = null)
    {
        ArgumentNullException.ThrowIfNull(db);
        ArgumentNullException.ThrowIfNull(protector);
        ArgumentNullException.ThrowIfNull(message);

        db.Enqueue(new EmailDeliveryRequested
        {
            ToEmail = message.ToEmail,
            ToName = message.ToName,
            Subject = message.Subject,
            ProtectedBody = protector.Protect(message.HtmlBody),
            ProtectedPlainTextBody = message.PlainTextBody is { } plainTextBody
                ? protector.Protect(plainTextBody)
                : null,
            ProtectedAttachments = message.Attachments is { Count: > 0 }
                ? protector.Protect(JsonSerializer.Serialize(message.Attachments))
                : null,
            Kind = kind
        });
    }
}
