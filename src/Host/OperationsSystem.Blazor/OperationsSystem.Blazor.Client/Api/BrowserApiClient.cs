using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using Microsoft.JSInterop;
using OperationsSystem.Blazor.Client.Auth;
using OperationsSystem.Blazor.Client.State;

namespace OperationsSystem.Blazor.Client.Api;

/// <summary>
/// Transport for the backend API. Requests are issued through a browser <c>fetch</c> helper so the
/// httpOnly refresh cookie is sent automatically (server prerender is disabled, so JS interop is
/// always available). The in-memory access token is attached as a Bearer header.
/// </summary>
public sealed class BrowserApiClient(IJSRuntime jsRuntime, AuthTokenStore tokenStore, LocaleState locale, ClientTokenRefresher refresher)
{
    private static readonly JsonSerializerOptions JsonOptions = new(JsonSerializerDefaults.Web)
    {
        Converters = { new JsonStringEnumConverter() }
    };

    public Task<TResponse> GetAsync<TResponse>(string path, CancellationToken cancellationToken = default) =>
        SendAsync<TResponse>(HttpMethod.Get, path, body: null, ifMatch: null, cancellationToken);

    public Task<TResponse> PostAsync<TRequest, TResponse>(string path, TRequest body, CancellationToken cancellationToken = default) =>
        SendAsync<TResponse>(HttpMethod.Post, path, body, ifMatch: null, cancellationToken);

    /// <summary>POST with optimistic concurrency that returns a body (e.g. add-child returning the new id).</summary>
    public Task<TResponse> PostAsync<TRequest, TResponse>(string path, TRequest body, string? ifMatch, CancellationToken cancellationToken = default) =>
        SendAsync<TResponse>(HttpMethod.Post, path, body, ifMatch, cancellationToken);

    public Task PostAsync<TRequest>(string path, TRequest body, CancellationToken cancellationToken = default) =>
        SendAsync(HttpMethod.Post, path, body, ifMatch: null, cancellationToken);

    /// <summary>POST with a request body and optimistic concurrency that returns no body.</summary>
    public Task PostAsync<TRequest>(string path, TRequest body, string? ifMatch, CancellationToken cancellationToken = default) =>
        SendAsync(HttpMethod.Post, path, body, ifMatch, cancellationToken);

    public Task PostAsync(string path, CancellationToken cancellationToken = default) =>
        SendAsync(HttpMethod.Post, path, body: null, ifMatch: null, cancellationToken);

    public Task<TResponse> PatchAsync<TRequest, TResponse>(string path, TRequest body, CancellationToken cancellationToken = default) =>
        SendAsync<TResponse>(HttpMethod.Patch, path, body, ifMatch: null, cancellationToken);

    public Task PutAsync<TRequest>(string path, TRequest body, CancellationToken cancellationToken = default) =>
        SendAsync(HttpMethod.Put, path, body, ifMatch: null, cancellationToken);

    /// <summary>PUT with optimistic concurrency: sends the rowversion as the <c>If-Match</c> header.</summary>
    public Task PutAsync<TRequest>(string path, TRequest body, string? ifMatch, CancellationToken cancellationToken = default) =>
        SendAsync(HttpMethod.Put, path, body, ifMatch, cancellationToken);

    public Task<TResponse> PutAsync<TRequest, TResponse>(string path, TRequest body, string? ifMatch, CancellationToken cancellationToken = default) =>
        SendAsync<TResponse>(HttpMethod.Put, path, body, ifMatch, cancellationToken);

    /// <summary>POST with optimistic concurrency (e.g. activate/deactivate of an editable record).</summary>
    public Task PostAsync(string path, string? ifMatch, CancellationToken cancellationToken = default) =>
        SendAsync(HttpMethod.Post, path, body: null, ifMatch, cancellationToken);

    public Task DeleteAsync(string path, CancellationToken cancellationToken = default) =>
        SendAsync(HttpMethod.Delete, path, body: null, ifMatch: null, cancellationToken);

    /// <summary>DELETE with optimistic concurrency.</summary>
    public Task DeleteAsync(string path, string? ifMatch, CancellationToken cancellationToken = default) =>
        SendAsync(HttpMethod.Delete, path, body: null, ifMatch, cancellationToken);

    public Task<TResponse> DeleteAsync<TResponse>(string path, string? ifMatch, CancellationToken cancellationToken = default) =>
        SendAsync<TResponse>(HttpMethod.Delete, path, body: null, ifMatch, cancellationToken);

    public async Task UploadFileAsync(
        string path,
        byte[] content,
        string fileName,
        string contentType,
        string? ifMatch,
        CancellationToken cancellationToken = default,
        IReadOnlyDictionary<string, string>? fields = null)
    {
        try
        {
            await jsRuntime.InvokeAsync<string>("operationsSystem.api.uploadFile", cancellationToken,
                path, content, fileName, contentType, tokenStore.AccessToken, locale.Language, ifMatch, fields);
        }
        catch (JSException ex) when (TryReadApiError(ex.Message, out var error))
        {
            throw error;
        }
    }

    internal Task<TResponse> GetStreamedAsync<TResponse>(string path, long maximumResponseBytes, CancellationToken cancellationToken) =>
        ReadStreamedJsonAsync<TResponse>(() => jsRuntime.InvokeAsync<IJSStreamReference>("operationsSystem.api.request",
            cancellationToken, HttpMethod.Get.Method, path, null, tokenStore.AccessToken, locale.Language, null, true),
            maximumResponseBytes, cancellationToken);

    internal Task<TResponse> UploadFileWithValidationAsync<TResponse>(string path, byte[] content, string fileName,
        string contentType, long maximumResponseBytes, CancellationToken cancellationToken,
        IReadOnlyDictionary<string, string>? fields = null) =>
        ReadStreamedJsonAsync<TResponse>(() => jsRuntime.InvokeAsync<IJSStreamReference>("operationsSystem.api.uploadFile",
            cancellationToken, path, content, fileName, contentType, tokenStore.AccessToken, locale.Language, null, fields, true),
            maximumResponseBytes, cancellationToken);

    // Calendar ranges and import results can exceed a single Blazor Server interop message.
    private async Task<TResponse> ReadStreamedJsonAsync<TResponse>(Func<ValueTask<IJSStreamReference>> request,
        long maximumResponseBytes, CancellationToken cancellationToken)
    {
        var canRefresh = true;
        while (true)
        {
            try
            {
                await using var reference = await request();
                await using var stream = await reference.OpenReadStreamAsync(maximumResponseBytes, cancellationToken);
                var result = await JsonSerializer.DeserializeAsync<TResponse>(stream, JsonOptions, cancellationToken);
                return result is null ? throw new JsonException("The response did not contain a result.") : result;
            }
            catch (JSException ex) when (TryReadApiError(ex.Message, out var error))
            {
                if (!error.IsUnauthorized || !canRefresh || !await refresher.TryRefreshAsync(cancellationToken))
                    throw error;

                canRefresh = false;
            }
        }
    }

    internal async Task UploadFileForDownloadAsync(string path, byte[] content, string fileName,
        string contentType, string fallbackFileName, CancellationToken cancellationToken,
        IReadOnlyDictionary<string, string>? fields = null)
    {
        var canRefresh = true;
        while (true)
        {
            try
            {
                await jsRuntime.InvokeVoidAsync("operationsSystem.api.uploadFileForDownload", cancellationToken,
                    path, content, fileName, contentType, fallbackFileName, tokenStore.AccessToken, locale.Language, fields);
                return;
            }
            catch (JSException ex) when (TryReadApiError(ex.Message, out var error))
            {
                if (!error.IsUnauthorized || !canRefresh || !await refresher.TryRefreshAsync(cancellationToken))
                    throw error;

                canRefresh = false;
            }
        }
    }

    public async Task<BrowserFileContent> GetFileAsync(string path, CancellationToken cancellationToken = default)
    {
        try
        {
            return await jsRuntime.InvokeAsync<BrowserFileContent>("operationsSystem.api.requestFile", cancellationToken,
                path, tokenStore.AccessToken, locale.Language);
        }
        catch (JSException ex) when (TryReadApiError(ex.Message, out var error))
        {
            throw error;
        }
    }

    /// <summary>Fetches a previewable file into a browser object URL that the caller must revoke.</summary>
    public async Task<string> GetFilePreviewUrlAsync(string path, CancellationToken cancellationToken = default)
    {
        const string method = "operationsSystem.api.requestFilePreviewUrl";
        var canRefresh = !path.Contains("/auth/refresh", StringComparison.Ordinal);
        while (true)
        {
            try
            {
                return await jsRuntime.InvokeAsync<string>(method, cancellationToken,
                    path, tokenStore.AccessToken, locale.Language);
            }
            catch (JSException ex) when (TryReadApiError(ex.Message, out var error))
            {
                if (!error.IsUnauthorized || !canRefresh || !await refresher.TryRefreshAsync(cancellationToken))
                    throw error;

                canRefresh = false;
            }
        }
    }

    /// <summary>
    /// Downloads an authenticated API response directly through the browser without copying it through
    /// .NET as Base64. The response's Content-Disposition filename wins over the optional fallback.
    /// </summary>
    public async Task DownloadFileAsync(
        string path,
        string? fallbackFileName = null,
        CancellationToken cancellationToken = default)
    {
        try
        {
            await InvokeDownloadAsync(path, fallbackFileName, cancellationToken);
        }
        catch (JSException ex) when (TryReadApiError(ex.Message, out var error))
        {
            var isRefresh = path.Contains("/auth/refresh", StringComparison.Ordinal);
            if (error.IsUnauthorized && !isRefresh && await refresher.TryRefreshAsync(cancellationToken))
            {
                try
                {
                    await InvokeDownloadAsync(path, fallbackFileName, cancellationToken);
                    return;
                }
                catch (JSException retryEx) when (TryReadApiError(retryEx.Message, out var retryError))
                {
                    throw retryError;
                }
            }

            throw error;
        }
    }

    private async Task<TResponse> SendAsync<TResponse>(
        HttpMethod method,
        string path,
        object? body,
        string? ifMatch,
        CancellationToken cancellationToken)
    {
        var response = await SendAsync(method, path, body, ifMatch, cancellationToken);
        return Deserialize<TResponse>(response);
    }

    private static TResponse Deserialize<TResponse>(string response) =>
        string.IsNullOrWhiteSpace(response)
            ? default!
            : JsonSerializer.Deserialize<TResponse>(response, JsonOptions)!;

    private async Task<string> SendAsync(
        HttpMethod method,
        string path,
        object? body,
        string? ifMatch,
        CancellationToken cancellationToken)
    {
        try
        {
            return await InvokeAsync(method, path, body, ifMatch, cancellationToken);
        }
        catch (JSException ex) when (TryReadApiError(ex.Message, out var error))
        {
            // A rejected password or MFA code is final. Refreshing an existing session
            // and replaying the same submission would count a second failed attempt.
            if (!error.IsUnauthorized || path is "/identity/auth/login" or "/identity/auth/login/mfa")
                throw error;

            // Retry once after refreshing an expired session, or with the successor
            // cookie when a different tab already rotated this refresh token.
            var canRetry = path.Contains("/auth/refresh", StringComparison.Ordinal)
                ? error.ProblemCode == ClientTokenRefresher.ConsumedRefreshTokenProblemCode
                : await refresher.TryRefreshAsync(cancellationToken);
            if (!canRetry)
                throw error;

            try
            {
                return await InvokeAsync(method, path, body, ifMatch, cancellationToken);
            }
            catch (JSException retryEx) when (TryReadApiError(retryEx.Message, out var retryError))
            {
                throw retryError;
            }
        }
    }

    private async Task<string> InvokeAsync(HttpMethod method, string path, object? body, string? ifMatch, CancellationToken cancellationToken) =>
        await jsRuntime.InvokeAsync<string>(
            "operationsSystem.api.request",
            cancellationToken,
            method.Method,
            path,
            body,
            tokenStore.AccessToken,
            locale.Language,
            ifMatch);

    private async Task InvokeDownloadAsync(string path, string? fallbackFileName, CancellationToken cancellationToken) =>
        await jsRuntime.InvokeVoidAsync(
            "operationsSystem.api.downloadFile",
            cancellationToken,
            path,
            fallbackFileName,
            tokenStore.AccessToken,
            locale.Language);

    internal static bool TryReadApiError(string message, [NotNullWhen(true)] out ApiException? exception)
    {
        exception = null;

        var jsonStart = message.IndexOf('{', StringComparison.Ordinal);
        if (jsonStart < 0)
            return false;

        try
        {
            // JS interop appends a browser-specific stack trace to the error message.
            // Read just the JSON envelope, preserving escaped JSON in the response body.
            var reader = new Utf8JsonReader(Encoding.UTF8.GetBytes(message[jsonStart..]));
            using var document = JsonDocument.ParseValue(ref reader);
            var error = document.RootElement;
            if (!error.TryGetProperty("status", out var status) ||
                status.ValueKind != JsonValueKind.Number ||
                !status.TryGetInt32(out var parsedStatus) ||
                !error.TryGetProperty("body", out var body) ||
                body.ValueKind is not (JsonValueKind.String or JsonValueKind.Null))
            {
                return false;
            }

            var requestId = error.TryGetProperty("requestId", out var id) && id.ValueKind == JsonValueKind.String
                ? id.GetString()
                : null;
            int? retryAfterSeconds = error.TryGetProperty("retryAfter", out var retry) && retry.ValueKind == JsonValueKind.String &&
                int.TryParse(retry.GetString(), NumberStyles.None, CultureInfo.InvariantCulture, out var seconds)
                    ? seconds
                    : null;
            exception = new ApiException(parsedStatus, body.GetString() ?? string.Empty, requestId, retryAfterSeconds);
            return true;
        }
        catch (JsonException)
        {
            return false;
        }
    }
}

public sealed record BrowserFileContent(string Base64, string ContentType);
