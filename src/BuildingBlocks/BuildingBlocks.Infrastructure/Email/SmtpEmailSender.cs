using System.Net;
using System.Net.Mail;
using System.Net.Mime;
using System.Text;
using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Email;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace BuildingBlocks.Infrastructure.Email;

/// <summary>
/// SMTP delivery. When notifications are disabled it logs instead of connecting, so development and
/// tests never attempt SMTP. A delivery failure throws so the caller can keep the account in an
/// <c>Invited</c> state and surface a retryable error; it never silently swallows failures.
/// </summary>
public sealed class SmtpEmailSender(IOptions<EmailOptions> options, ILogger<SmtpEmailSender> logger) : IEmailSender
{
    private const string LogoResourceName = "NagsOperationsLogo.png";
    private readonly EmailOptions _options = options.Value;

    public bool IsEnabled => _options.EnableEmailNotifications;

    public async Task SendAsync(EmailMessage message, CancellationToken cancellationToken = default)
    {
        if (!_options.EnableEmailNotifications)
        {
            logger.LogInformation("Email delivery disabled; not sending '{Subject}' to {Email}.", message.Subject, message.ToEmail);
            return;
        }

        using var mail = new MailMessage
        {
            From = new MailAddress(_options.FromEmail, _options.FromName),
            Subject = message.Subject
        };
        mail.To.Add(new MailAddress(message.ToEmail, message.ToName));
        AddBody(mail, message);
        foreach (var attachment in message.Attachments ?? [])
        {
            // MailMessage owns the attachment streams and disposes them after delivery.
            mail.Attachments.Add(new Attachment(
                new MemoryStream(attachment.Content, writable: false),
                attachment.FileName,
                attachment.ContentType));
        }

        using var client = new SmtpClient(_options.Host, _options.Port)
        {
            EnableSsl = _options.UseSsl,
            DeliveryMethod = SmtpDeliveryMethod.Network
        };

        if (!string.IsNullOrWhiteSpace(_options.Username))
            client.Credentials = new NetworkCredential(_options.Username, _options.Password);

        await client.SendMailAsync(mail, cancellationToken);
        logger.LogInformation("Sent email '{Subject}' to {Email}.", message.Subject, message.ToEmail);
    }

    private static void AddBody(MailMessage mail, EmailMessage message)
    {
        if (message.PlainTextBody is null)
        {
            mail.Body = message.HtmlBody;
            mail.IsBodyHtml = true;
            return;
        }

        mail.AlternateViews.Add(
            AlternateView.CreateAlternateViewFromString(message.PlainTextBody, Encoding.UTF8, MediaTypeNames.Text.Plain));

        var htmlView = AlternateView.CreateAlternateViewFromString(message.HtmlBody, Encoding.UTF8, MediaTypeNames.Text.Html);
        mail.AlternateViews.Add(htmlView);

        if (message.HtmlBody.Contains($"cid:{NagsOperationsEmailTemplate.LogoContentId}", StringComparison.Ordinal))
        {
            var logo = typeof(SmtpEmailSender).Assembly.GetManifestResourceStream(LogoResourceName)
                ?? throw new InvalidOperationException("The NAGS Operations email logo resource is missing.");
            htmlView.LinkedResources.Add(new LinkedResource(logo, MediaTypeNames.Image.Png)
            {
                ContentId = NagsOperationsEmailTemplate.LogoContentId
            });
        }
    }
}
