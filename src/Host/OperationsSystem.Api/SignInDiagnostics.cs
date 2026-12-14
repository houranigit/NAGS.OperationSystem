using Microsoft.AspNetCore.Diagnostics;
using Microsoft.Data.SqlClient;
using Serilog;
using Serilog.Filters;

namespace OperationsSystem.Api;

internal static class SignInDiagnostics
{
    public static void AddLogFile(LoggerConfiguration logger, HostBuilderContext host)
    {
        var directory = Path.GetFullPath(
            host.Configuration["Logging:SignInLogDirectory"] ?? Path.Combine("App_Data", "logs"),
            host.HostingEnvironment.ContentRootPath);

        // Only persist these fields. General log events and exception messages can contain user data.
        logger.WriteTo.Logger(log => log
            .Filter.ByIncludingOnly(Matching.WithProperty("SignInRoute"))
            .WriteTo.File(
                Path.Combine(directory, "sign-in-.log"),
                outputTemplate: "{Timestamp:O} {SupportId:l} {SignInRoute:l} status={StatusCode} elapsedMs={Elapsed:0.0} error={FailureType:l} sql={SqlNumber} retrySeconds={RetrySeconds}{NewLine}",
                rollingInterval: RollingInterval.Day,
                rollOnFileSizeLimit: true,
                fileSizeLimitBytes: 10 * 1024 * 1024,
                retainedFileCountLimit: 14,
                shared: true));
    }

    public static void Enrich(IDiagnosticContext diagnostic, HttpContext context)
    {
        var failure = context.Features.Get<IExceptionHandlerFeature>();
        var endpoint = (failure?.Endpoint ?? context.GetEndpoint()) as RouteEndpoint;
        var route = endpoint?.RoutePattern.RawText;
        if (route is null || (route != "/api/v1/identity/me" &&
            !route.StartsWith("/api/v1/identity/auth/", StringComparison.Ordinal)))
            return;

        diagnostic.Set("SignInRoute", route);
        if (failure is not null)
        {
            // SQL failures can wrap lower-level network exceptions. Keep the SQL error number.
            var error = failure.Error;
            while (error is not SqlException && error.InnerException is not null)
                error = error.InnerException;

            diagnostic.Set("FailureType", error.GetType().Name);
            if (error is SqlException sql)
                diagnostic.Set("SqlNumber", sql.Number);
        }

        if (int.TryParse(context.Response.Headers.RetryAfter, out var seconds))
            diagnostic.Set("RetrySeconds", seconds);
    }
}
