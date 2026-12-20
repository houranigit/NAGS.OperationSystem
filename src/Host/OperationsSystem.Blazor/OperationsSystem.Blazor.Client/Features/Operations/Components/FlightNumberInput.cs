using OperationsSystem.Blazor.Client.Localization;

namespace OperationsSystem.Blazor.Client.Features.Operations.Components;

public sealed class FlightNumberInput
{
    internal const int CustomerCodeMaxLength = 2;
    internal const int FlightNumberMaxLength = 4;

    public FlightNumberInput(string? code = null, string? arrival = null, string? departure = null)
    {
        CustomerCode = code;
        ArrivalFlightNumber = arrival;
        DepartureFlightNumber = departure;
    }

    public string? CustomerCode
    {
        get;
        set => field = string.IsNullOrEmpty(value) ? null :
            value.All(char.IsAsciiLetterOrDigit) ? value.ToUpperInvariant() : value;
    }

    public string? ArrivalFlightNumber
    {
        get;
        set => field = string.IsNullOrEmpty(value) ? null : value;
    }

    public string? DepartureFlightNumber
    {
        get;
        set => field = string.IsNullOrEmpty(value) ? null : value;
    }

    internal bool Matches(string? code, string? arrival, string? departure) =>
        string.Equals(CustomerCode, code, StringComparison.OrdinalIgnoreCase) &&
        ArrivalFlightNumber == arrival && DepartureFlightNumber == departure;

    internal IEnumerable<(string Field, string Message)> Errors(bool isFlight)
    {
        if (CustomerCode is { } code && (code.Length > CustomerCodeMaxLength || !code.All(char.IsAsciiLetterOrDigit)))
            yield return (nameof(CustomerCode), UiStrings.Flights.InvalidCustomerCode);

        if (isFlight && ArrivalFlightNumber is null)
            yield return (nameof(ArrivalFlightNumber), UiStrings.Flights.ArrivalNumberRequired);
        else if (ArrivalFlightNumber is { } arrival && (arrival.Length > FlightNumberMaxLength || !arrival.All(char.IsAsciiDigit)))
            yield return (nameof(ArrivalFlightNumber), UiStrings.Flights.InvalidArrivalNumber);

        if (DepartureFlightNumber is { } departure && (departure.Length > FlightNumberMaxLength || !departure.All(char.IsAsciiDigit)))
            yield return (nameof(DepartureFlightNumber), UiStrings.Flights.InvalidDepartureNumber);
    }
}
