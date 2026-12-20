using System.Text.Json;
using System.Text.Json.Serialization;

namespace Operations.Application.Contracts;

/// <summary>Detect older clients without binding their combined number to any of the new fields.</summary>
public abstract record FlightNumberWriteRequest
{
    [JsonExtensionData]
    public Dictionary<string, JsonElement>? ExtraFields { get; init; }
}
