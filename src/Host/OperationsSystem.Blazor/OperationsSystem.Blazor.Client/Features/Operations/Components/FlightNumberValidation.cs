using System.Text.RegularExpressions;

namespace OperationsSystem.Blazor.Client.Features.Operations.Components;

internal static class FlightNumberValidation
{
    internal static string? Validate(string? number, string? customerIataCode, bool required, string? originalNumber = null)
    {
        if (string.IsNullOrWhiteSpace(number))
            return required ? "Flight number is required." : null;
        if (string.Equals(originalNumber, number, StringComparison.OrdinalIgnoreCase))
            return null;

        const string format = @"\A(?:[0-9]{1,4}(?:/[0-9]{1,4})?|[0-9]*[A-Za-z][A-Za-z0-9]*)\z";
        var prefix = customerIataCode?.Trim() ?? string.Empty;
        if (prefix.Length > 0 && number.StartsWith(prefix, StringComparison.OrdinalIgnoreCase))
        {
            const string numericFlightNumber = @"\A[0-9]{1,4}(?:[A-Za-z]|/[0-9]{1,4})?\z";
            var suffix = number[prefix.Length..];
            // A digit-leading customer code can match a complete numeric flight number, such as 12/1 or 5Y.
            if (Regex.IsMatch(suffix, format, RegexOptions.CultureInvariant) ||
                !Regex.IsMatch(number, numericFlightNumber, RegexOptions.CultureInvariant))
                number = suffix;
        }
        if (!Regex.IsMatch(number, format, RegexOptions.CultureInvariant))
            return "Use letters with optional digits, 1–4 digits alone, or a numeric route such as 1234/1234. Spaces and other characters are not allowed.";
        if (prefix.Length + number.Length > 12)
            return "Flight number must be at most 12 characters including the customer code.";
        return null;
    }
}
