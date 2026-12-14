namespace BuildingBlocks.Api.RateLimiting;

/// <summary>Named rate-limiting policies shared between the host (registration) and module endpoints.</summary>
public static class RateLimitPolicies
{
    /// <summary>Login, MFA, activation and other anonymous account operations.</summary>
    public const string AnonymousAuth = "anonymous-auth";

    /// <summary>Automatic session checks must not consume the interactive sign-in budget.</summary>
    public const string SessionRefresh = "session-refresh";
}
