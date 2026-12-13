using System.Net;
using BuildingBlocks.Application.Abstractions;

namespace BuildingBlocks.Application.Email;

/// <summary>Renders the shared NAGS Operations layout for account actions and PDF emails.</summary>
public static class NagsOperationsEmailTemplate
{
    public const string BrandName = "NAGS Operations";
    public const string LogoContentId = "nags-operations-logo";

    public static EmailMessage AccountAction(
        string toEmail,
        string toName,
        string subject,
        string preview,
        string heading,
        string description,
        string actionLabel,
        string actionUrl,
        string expiryNote,
        string unexpectedNote)
    {
        var details = $"""
            <table role="presentation" cellspacing="0" cellpadding="0" border="0">
              <tr>
                <td bgcolor="#722f37" style="border-radius:5px;">
                  <a href="{WebUtility.HtmlEncode(actionUrl)}" style="display:inline-block;padding:12px 20px;border-radius:5px;background-color:#722f37;color:#ffffff;font-family:Arial,Helvetica,sans-serif;font-size:16px;font-weight:bold;line-height:20px;text-decoration:none;mso-padding-alt:0;"><!--[if mso]><i style="mso-font-width:125%;mso-text-raise:18pt;" hidden>&emsp;</i><![endif]--><span style="mso-text-raise:9pt;">{WebUtility.HtmlEncode(actionLabel)}</span><!--[if mso]><i style="mso-font-width:125%;" hidden>&emsp;&#8203;</i><![endif]--></a>
                </td>
              </tr>
            </table>
            <p style="margin:16px 0 0;color:#5b6678;font-size:14px;line-height:21px;">{WebUtility.HtmlEncode(expiryNote)}</p>
            <p style="margin:4px 0 0;color:#5b6678;font-size:14px;line-height:21px;">{WebUtility.HtmlEncode(unexpectedNote)}</p>
            """;
        var plainText = $"""
            {BrandName}

            {heading}

            Hi {toName},

            {description}

            {actionLabel}
            {actionUrl}

            {expiryNote}
            {unexpectedNote}
            """;

        return new EmailMessage(toEmail, toName, subject, RenderHtml(toName, preview, heading, description, details),
            PlainTextBody: plainText);
    }

    public static EmailMessage WorkOrder(
        string toEmail,
        string toName,
        string subject,
        string description,
        EmailAttachment attachment) =>
        PdfAttachment(toEmail, toName, subject, "Work order updated", "Your updated work order is attached as a PDF.",
            description, attachment, "In Notification Settings, find “Email me submitted work orders.”");

    public static EmailMessage FlightReport(
        string toEmail,
        string toName,
        string subject,
        string description,
        EmailAttachment attachment) =>
        PdfAttachment(toEmail, toName, subject, "Station flight report", "Your station flight report is attached as a PDF.",
            description, attachment, "You received this report because you’re on the station’s flight report recipient list.");

    private static EmailMessage PdfAttachment(string toEmail, string toName, string subject, string heading,
        string preview, string description, EmailAttachment attachment, string preferences)
    {
        var details = $"""
            <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0">
              <tr>
                <td bgcolor="#f8fafc" style="padding:12px 14px;border:1px solid #e3e8ef;border-radius:6px;color:#101729;font-size:14px;font-weight:bold;line-height:22px;overflow-wrap:anywhere;word-break:break-word;">
                  <span style="padding:3px 6px;border-radius:4px;background-color:#f8eaec;color:#722f37;">PDF</span>
                  &nbsp;{WebUtility.HtmlEncode(attachment.FileName)}
                </td>
              </tr>
            </table>
            <p style="margin:14px 0 0;color:#5b6678;font-size:14px;line-height:21px;">{WebUtility.HtmlEncode(preferences)}</p>
            """;
        var plainText = $"""
            {BrandName}

            {heading}

            Hi {toName},

            {description}

            Attached PDF
            {attachment.FileName}

            {preferences}
            """;

        return new EmailMessage(toEmail, toName, subject, RenderHtml(toName, preview, heading, description, details),
            [attachment], plainText);
    }

    private static string RenderHtml(string toName, string preview, string heading, string description, string details)
    {
        var encodedHeading = WebUtility.HtmlEncode(heading);
        return $"""
            <!doctype html>
            <html lang="en">
            <head>
              <meta charset="utf-8">
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <title>{encodedHeading}</title>
            </head>
            <body style="margin:0;padding:0;background-color:#eef1f6;">
              <div aria-hidden="true" style="display:none;max-height:0;max-width:0;overflow:hidden;opacity:0;mso-hide:all;">{WebUtility.HtmlEncode(preview)}</div>
              <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" bgcolor="#eef1f6">
                <tr>
                  <td align="center" style="padding:24px 12px;">
                    <!--[if mso]><table role="presentation" width="600" cellspacing="0" cellpadding="0" border="0"><tr><td><![endif]-->
                    <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" bgcolor="#ffffff" style="max-width:600px;border:1px solid #e3e8ef;border-radius:10px;text-align:left;">
                      <tr>
                        <td style="padding:20px 24px 0;">
                          <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0">
                            <tr>
                              <td width="34" valign="middle" style="padding:0 10px 14px 0;border-bottom:1px solid #e3e8ef;">
                                <img src="cid:{LogoContentId}" width="32" height="35" alt="" style="display:block;border:0;">
                              </td>
                              <td valign="middle" style="padding:0 0 14px;border-bottom:1px solid #e3e8ef;color:#722f37;font-family:Arial,Helvetica,sans-serif;font-size:16px;font-weight:bold;line-height:22px;">{BrandName}</td>
                            </tr>
                          </table>
                        </td>
                      </tr>
                      <tr>
                        <td style="padding:20px 24px 26px;color:#101729;font-family:Arial,Helvetica,sans-serif;font-size:16px;line-height:24px;">
                          <h1 style="margin:0 0 12px;color:#101729;font-size:26px;line-height:32px;">{encodedHeading}</h1>
                          <p style="margin:0 0 6px;">Hi {WebUtility.HtmlEncode(toName)},</p>
                          <p style="margin:0 0 18px;">{WebUtility.HtmlEncode(description)}</p>
                          {details}
                        </td>
                      </tr>
                    </table>
                    <!--[if mso]></td></tr></table><![endif]-->
                  </td>
                </tr>
              </table>
            </body>
            </html>
            """;
    }
}
