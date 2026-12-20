using Operations.Domain.ValueObjects;
using Shouldly;

namespace Operations.Domain.UnitTests;

public sealed class FlightNumberTests
{
    [Theory]
    [InlineData(null, "0001", null, "0001")]
    [InlineData("", "1", "02", "1/02")]
    [InlineData("5y", "0", "0000", "5Y 0/0000")]
    [InlineData("rj", "1234", "1234", "RJ 1234/1234")]
    [InlineData("a", "7", "", "A 7")]
    public void FormatsIndependentPartsWithoutLosingZeros(string? code, string arrival, string? departure, string expected)
    {
        var number = FlightNumber.Create(code, arrival, departure).Value;
        number.Value.ShouldBe(expected);
        number.ArrivalFlightNumber.ShouldBe(arrival);
        number.Copy().ShouldBe(number);
        number.Copy().ShouldNotBeSameAs(number);
    }

    [Theory]
    [InlineData(null, null, null, "")]
    [InlineData("rj", null, null, "RJ")]
    [InlineData(null, "", "009", "009")]
    [InlineData("5y", null, "01", "5Y 01")]
    public void NonFlightsMayOmitEitherNumber(string? code, string? arrival, string? departure, string expected)
    {
        FlightNumber.Create(code, arrival, departure, isFlight: false).Value.Value.ShouldBe(expected);
        FlightNumber.Create(code, arrival, departure).Error.Code.ShouldBe("Operations.ArrivalFlightNumber.Required");
    }

    [Theory]
    [InlineData("ABC")]
    [InlineData("A123")]
    [InlineData("R-J")]
    [InlineData(" RJ")]
    [InlineData("Ä")]
    [InlineData("۵")]
    public void RejectsInvalidCodes(string code) =>
        FlightNumber.Create(code, "1", null).Error.Code.ShouldBe("Operations.CustomerCode.InvalidFormat");

    [Theory]
    [InlineData("00001")]
    [InlineData("RJ123")]
    [InlineData("12A")]
    [InlineData("1/2")]
    [InlineData("12.5")]
    [InlineData(" 2")]
    [InlineData("12 ")]
    [InlineData("١٢")]
    [InlineData("-1")]
    public void RejectsInvalidDigitsOnEitherLeg(string text)
    {
        foreach (var flight in new[] { true, false })
        {
            FlightNumber.Create("RJ", text, null, flight).Error.Code.ShouldBe("Operations.ArrivalFlightNumber.InvalidFormat");
            FlightNumber.Create("RJ", "1", text, flight).Error.Code.ShouldBe("Operations.DepartureFlightNumber.InvalidFormat");
        }
    }
}
