using System.Text.Json;
using BuildingBlocks.Application.Abstractions;
using BuildingBlocks.Application.Email;
using BuildingBlocks.Contracts.Email;
using BuildingBlocks.Infrastructure.Email;
using Identity.Infrastructure.Persistence;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.EntityFrameworkCore;

namespace Identity.Infrastructure.UnitTests.EmailDelivery;

public sealed class EmailDeliveryRequestedHandlerTests
{
    [Fact]
    public async Task Queued_email_preserves_both_encrypted_bodies_and_the_attachment()
    {
        var protector = new DataProtectionEmailContentProtector(new EphemeralDataProtectionProvider());
        await using var db = new IdentityDbContext(new DbContextOptionsBuilder<IdentityDbContext>()
            .UseInMemoryDatabase(Guid.NewGuid().ToString())
            .Options);
        var attachment = new EmailAttachment("work-order.pdf", "application/pdf", [1, 2, 3]);
        const string url = "https://example.test/activate?token=test-activation-token";
        var message = new EmailMessage("alex@example.test", "Alex", "Activate your account",
            $"<a href=\"{url}\">Activate account</a>", [attachment], $"Activate account: {url}");

        db.EnqueueEmail(protector, message);
        await db.SaveChangesAsync();

        var payload = (await db.OutboxMessages.SingleAsync()).Content;
        Assert.DoesNotContain("test-activation-token", payload);
        var queued = JsonSerializer.Deserialize<EmailDeliveryRequested>(payload)!;
        Assert.NotNull(queued.ProtectedPlainTextBody);
        var sender = new CapturingEmailSender();

        await new EmailDeliveryRequestedHandler(sender, protector).HandleAsync(queued);

        var delivered = Assert.IsType<EmailMessage>(sender.Message);
        Assert.Equal(message.HtmlBody, delivered.HtmlBody);
        Assert.Equal(message.PlainTextBody, delivered.PlainTextBody);
        var deliveredAttachment = Assert.Single(delivered.Attachments!);
        Assert.Equal(attachment.FileName, deliveredAttachment.FileName);
        Assert.Equal(attachment.Content, deliveredAttachment.Content);
    }

    [Fact]
    public async Task Previously_queued_HTML_only_email_can_still_be_delivered()
    {
        var protector = new DataProtectionEmailContentProtector(new EphemeralDataProtectionProvider());
        const string htmlBody = "<p>Existing email</p>";
        var payload = JsonSerializer.Serialize(new
        {
            ToEmail = "alex@example.test",
            ToName = "Alex",
            Subject = "Existing email",
            ProtectedBody = protector.Protect(htmlBody)
        });
        var queued = JsonSerializer.Deserialize<EmailDeliveryRequested>(payload)!;
        var sender = new CapturingEmailSender();

        await new EmailDeliveryRequestedHandler(sender, protector).HandleAsync(queued);

        var delivered = Assert.IsType<EmailMessage>(sender.Message);
        Assert.Equal(htmlBody, delivered.HtmlBody);
        Assert.Null(delivered.PlainTextBody);
    }

    private sealed class CapturingEmailSender : IEmailSender
    {
        public bool IsEnabled => true;
        public EmailMessage? Message { get; private set; }

        public Task SendAsync(EmailMessage message, CancellationToken cancellationToken = default)
        {
            Message = message;
            return Task.CompletedTask;
        }
    }
}
