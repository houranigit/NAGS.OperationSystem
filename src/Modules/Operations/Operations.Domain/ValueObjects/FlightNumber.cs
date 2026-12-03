using System.Text.RegularExpressions;
using BuildingBlocks.Domain.Results;
using BuildingBlocks.Domain.ValueObjects;

namespace Operations.Domain.ValueObjects;

/// <summary>A customer-prefixed flight identifier or numeric route, up to 12 characters.</summary>
public sealed class FlightNumber : ValueObject
{
    private FlightNumber() { }

    private FlightNumber(string value) => Value = value;

    public string Value { get; private set; } = null!;

    public static Result<FlightNumber> Create(string? value, string? customerIataCode = null)
    {
        if (string.IsNullOrWhiteSpace(value))
            return Error.Validation("Flight number is required.", "Operations.FlightNumber.Required");

        var prefix = customerIataCode?.Trim().ToUpperInvariant() ?? string.Empty;
        const string pattern = @"\A(?:[0-9]{1,4}(?:/[0-9]{1,4})?|[0-9]*[A-Za-z][A-Za-z0-9]*)\z";
        var number = value;
        if (prefix.Length > 0 && number.StartsWith(prefix, StringComparison.OrdinalIgnoreCase))
        {
            const string numericFlightNumber = @"\A[0-9]{1,4}(?:[A-Za-z]|/[0-9]{1,4})?\z";
            var suffix = number[prefix.Length..];
            // A digit-leading customer code can match a complete numeric flight number, such as 12/1 or 5Y.
            if (Regex.IsMatch(suffix, pattern, RegexOptions.CultureInvariant) ||
                !Regex.IsMatch(number, numericFlightNumber, RegexOptions.CultureInvariant))
                number = suffix;
        }
        if (!Regex.IsMatch(number, pattern, RegexOptions.CultureInvariant))
            return Error.Validation(
                "Use letters with optional digits, 1–4 digits alone, or a numeric route such as 1234/1234. The customer's IATA code may be included. Spaces and other characters are not allowed.",
                "Operations.FlightNumber.InvalidFormat");

        var normalized = $"{prefix}{number.ToUpperInvariant()}";
        if (normalized.Length > 12)
            return Error.Validation("Flight number must be at most 12 characters.", "Operations.FlightNumber.TooLong");

        return new FlightNumber(normalized);
    }

    /// <summary>AdHoc numbers are entered identifiers, independent of scheduled-flight customer prefixes.</summary>
    public static Result<FlightNumber> CreateAdHoc(string? value)
    {
        if (string.IsNullOrWhiteSpace(value))
            return Error.Validation("Flight number is required.", "Operations.FlightNumber.Required");
        var normalized = value.Trim().ToUpperInvariant();
        if (normalized.Length > 12)
            return Error.Validation("Flight number must be at most 12 characters.", "Operations.FlightNumber.TooLong");
        return new FlightNumber(normalized);
    }

    protected override IEnumerable<object?> GetEqualityComponents()
    {
        yield return Value;
    }

    public override string ToString() => Value;
}
