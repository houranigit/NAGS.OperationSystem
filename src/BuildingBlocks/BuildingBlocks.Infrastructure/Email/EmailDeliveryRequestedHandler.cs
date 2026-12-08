using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Email;
using BuildingBlocks.Contracts.Email;
using BuildingBlocks.Contracts.Messaging;
using System.Text.Json;

namespace BuildingBlocks.Infrastructure.Email;

/// <summary>
/// Sends a queued email when its <see cref="EmailDeliveryRequested"/> is dispatched from a module
/// outbox. Message content is decrypted at the moment of sending. A send failure throws so the
/// outbox processor retries on its next cycle (durable, at-least-once delivery).
/// </summary>
public sealed class EmailDeliveryRequestedHandler(IEmailSender sender, IEmailContentProtector protector)
    : IIntegrationEventHandler<EmailDeliveryRequested>
{
    public async Task HandleAsync(EmailDeliveryRequested integrationEvent, CancellationToken cancellationToken = default)
    {
        var htmlBody = protector.Unprotect(integrationEvent.ProtectedBody);
        var plainTextBody = integrationEvent.ProtectedPlainTextBody is { } protectedPlainTextBody
            ? protector.Unprotect(protectedPlainTextBody)
            : null;
        var attachments = integrationEvent.ProtectedAttachments is null
            ? null
            : JsonSerializer.Deserialize<IReadOnlyList<EmailAttachment>>(
                protector.Unprotect(integrationEvent.ProtectedAttachments))
                ?? throw new InvalidOperationException("The queued email attachments could not be read.");
        await sender.SendAsync(
            new EmailMessage(integrationEvent.ToEmail, integrationEvent.ToName, integrationEvent.Subject, htmlBody, attachments, plainTextBody),
            cancellationToken);
    }
}
