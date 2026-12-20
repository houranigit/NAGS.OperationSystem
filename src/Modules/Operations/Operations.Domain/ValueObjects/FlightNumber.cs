using BuildingBlocks.Domain.Results;
using BuildingBlocks.Domain.ValueObjects;

namespace Operations.Domain.ValueObjects;

/// <summary>The editable code and two independent numbers shown together on a flight.</summary>
public sealed class FlightNumber : ValueObject
{
    private FlightNumber() { }

    public string? CustomerCode { get; private set; }
    public string? ArrivalFlightNumber { get; private set; }
    public string? DepartureFlightNumber { get; private set; }
    public string Value => Format(CustomerCode, ArrivalFlightNumber, DepartureFlightNumber);

    public static Result<FlightNumber> Create(string? customerCode, string? arrivalFlightNumber,
        string? departureFlightNumber, bool isFlight = true)
    {
        if (customerCode is { Length: > 2 } || customerCode?.Any(c => !char.IsAsciiLetterOrDigit(c)) == true)
            return Error.Validation("Use up to 2 letters or digits for the customer code.", "Operations.CustomerCode.InvalidFormat");

        if (isFlight && string.IsNullOrEmpty(arrivalFlightNumber))
            return Error.Validation("Arrival flight number is required.", "Operations.ArrivalFlightNumber.Required");
        if (!ValidDigits(arrivalFlightNumber))
            return Error.Validation("Use 1–4 digits for the arrival flight number.", "Operations.ArrivalFlightNumber.InvalidFormat");
        if (!ValidDigits(departureFlightNumber))
            return Error.Validation("Use 1–4 digits for the departure flight number.", "Operations.DepartureFlightNumber.InvalidFormat");

        return new FlightNumber
        {
            CustomerCode = string.IsNullOrEmpty(customerCode) ? null : customerCode.ToUpperInvariant(),
            ArrivalFlightNumber = string.IsNullOrEmpty(arrivalFlightNumber) ? null : arrivalFlightNumber,
            DepartureFlightNumber = string.IsNullOrEmpty(departureFlightNumber) ? null : departureFlightNumber
        };
    }

    private static bool ValidDigits(string? value) => value is null || value.Length <= 4 && value.All(char.IsAsciiDigit);

    public static string Format(string? code, string? arrival, string? departure)
    {
        var numbers = string.IsNullOrEmpty(arrival) ? departure :
            string.IsNullOrEmpty(departure) ? arrival : $"{arrival}/{departure}";
        return string.IsNullOrEmpty(code) ? numbers ?? string.Empty :
            string.IsNullOrEmpty(numbers) ? code : $"{code} {numbers}";
    }

    public FlightNumber Copy() => (FlightNumber)MemberwiseClone();

    protected override IEnumerable<object?> GetEqualityComponents()
    {
        yield return CustomerCode;
        yield return ArrivalFlightNumber;
        yield return DepartureFlightNumber;
    }

    public override string ToString() => Value;
}
