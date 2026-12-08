using System.Net;
using BuildingBlocks.Application.Email;
using Identity.Application;
using Identity.Application.Abstractions;
using Microsoft.Extensions.Options;

namespace Identity.Infrastructure.Notifications;

/// <summary>Queues linked-email verification messages durably (encrypted body, retried by the outbox).</summary>
public sealed class EmailLinkedEmailVerificationNotifier(
    IIdentityDbContext db,
    IEmailContentProtector protector,
    IOptions<IdentityModuleOptions> options) : ILinkedEmailVerificationNotifier
{
    private readonly IdentityModuleOptions _options = options.Value;

    public async Task SendVerificationAsync(string newEmail, string displayName, Guid userId, string verificationToken, CancellationToken cancellationToken = default)
    {
        var link = $"{_options.EmailChangeConfirmUrlBase}?email={WebUtility.UrlEncode(newEmail)}&token={WebUtility.UrlEncode(verificationToken)}";

        var expiryHours = _options.EmailChangeExpiryHours;
        var message = NagsOperationsEmailTemplate.AccountAction(
            newEmail,
            displayName,
            subject: "Confirm your NAGS Operations sign-in email",
            preview: "Verify the new address you’ll use to sign in.",
            heading: "Confirm your sign-in email",
            description: "Confirm this address to use it to sign in to NAGS Operations. Your current sign-in email stays active until you confirm.",
            actionLabel: "Confirm email address",
            actionUrl: link,
            expiryNote: $"This link expires {expiryHours} {(expiryHours == 1 ? "hour" : "hours")} after the request.",
            unexpectedNote: "If you didn’t request this change, you can ignore this email.");

        db.EnqueueEmail(protector, message, kind: "email-verification");
        await db.SaveChangesAsync(cancellationToken);
    }
}
