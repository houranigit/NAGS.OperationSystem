using System.Net;
using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Email;
using Identity.Application;
using Identity.Application.Abstractions;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace Identity.Infrastructure.Notifications;

/// <summary>
/// Queues invitation emails durably: the rendered message is written to the Identity outbox (body
/// encrypted) and delivered with retry by the outbox processor. Nothing is sent synchronously and
/// the raw token is never logged or stored in cleartext.
/// </summary>
public sealed class EmailInvitationNotifier(
    IIdentityDbContext db,
    IEmailContentProtector protector,
    IEmailSender emailSender,
    IHostEnvironment environment,
    ILogger<EmailInvitationNotifier> logger,
    IOptions<IdentityModuleOptions> options) : IInvitationNotifier
{
    private readonly IdentityModuleOptions _options = options.Value;

    public async Task SendInvitationAsync(string email, string displayName, Guid userId, string invitationToken, CancellationToken cancellationToken = default)
    {
        var link = $"{_options.ActivationUrlBase}?email={WebUtility.UrlEncode(email)}&token={WebUtility.UrlEncode(invitationToken)}";

        var expiryHours = _options.InvitationExpiryHours;
        var message = NagsOperationsEmailTemplate.AccountAction(
            email,
            displayName,
            subject: "Activate your NAGS Operations account",
            preview: "Set a password to access the portal.",
            heading: "Activate your account",
            description: "You’ve been invited to NAGS Operations. Set a password to activate your account and sign in to the portal.",
            actionLabel: "Activate account",
            actionUrl: link,
            expiryNote: $"This invitation expires {expiryHours} {(expiryHours == 1 ? "hour" : "hours")} after it was issued.",
            unexpectedNote: "If you weren’t expecting this invitation, you can ignore this email.");

        db.EnqueueEmail(protector, message, kind: "invitation");
        await db.SaveChangesAsync(cancellationToken);

        if (!emailSender.IsEnabled && environment.IsDevelopment())
        {
            logger.LogWarning(
                "Development invitation token for {Email}: {InvitationToken}. Activation link: {ActivationLink}",
                email, invitationToken, link);
        }
    }
}
