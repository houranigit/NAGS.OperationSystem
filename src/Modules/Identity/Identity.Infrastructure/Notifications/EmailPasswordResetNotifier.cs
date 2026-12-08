using System.Net;
using BuildingBlocks.Application.Email;
using Identity.Application;
using Identity.Application.Abstractions;
using Microsoft.Extensions.Options;

namespace Identity.Infrastructure.Notifications;

/// <summary>Queues password-reset emails durably (encrypted body, retried by the outbox).</summary>
public sealed class EmailPasswordResetNotifier(
    IIdentityDbContext db,
    IEmailContentProtector protector,
    IOptions<IdentityModuleOptions> options) : IPasswordResetNotifier
{
    private readonly IdentityModuleOptions _options = options.Value;

    public async Task SendPasswordResetAsync(string email, string displayName, Guid userId, string resetToken, CancellationToken cancellationToken = default)
    {
        var link = $"{_options.PasswordResetUrlBase}?email={WebUtility.UrlEncode(email)}&token={WebUtility.UrlEncode(resetToken)}";

        var expiryHours = _options.PasswordResetExpiryHours;
        var message = NagsOperationsEmailTemplate.AccountAction(
            email,
            displayName,
            subject: "Reset your NAGS Operations password",
            preview: "Use the link to choose a new password.",
            heading: "Reset your password",
            description: "We received a request to reset your NAGS Operations password. Use the link below to choose a new one.",
            actionLabel: "Reset password",
            actionUrl: link,
            expiryNote: $"This link expires {expiryHours} {(expiryHours == 1 ? "hour" : "hours")} after the request.",
            unexpectedNote: "If you didn’t request a reset, you can ignore this email.");

        db.EnqueueEmail(protector, message, kind: "password-reset");
        await db.SaveChangesAsync(cancellationToken);
    }
}
