using Operations.Domain.Flights;

namespace Operations.Application.Contracts;

internal static class FlightResources
{
    internal static IReadOnlyList<FlightTaskResourceDto> MapTools(Flight flight) =>
        flight.Tools.OrderBy(item => item.Id).Select(item => new FlightTaskResourceDto(item.Id, item.Tool.ToolId, item.Tool.Name,
            (int)item.Tool.CalculationType, item.Usage.Quantity, item.Usage.FromUtc, item.Usage.ToUtc, item.Notes)).ToList();

    internal static IReadOnlyList<FlightTaskResourceDto> MapMaterials(Flight flight) =>
        flight.Materials.OrderBy(item => item.Id).Select(item => new FlightTaskResourceDto(item.Id, item.Material.MaterialId, item.Material.Name,
            (int)item.Material.CalculationType, item.Usage.Quantity, item.Usage.FromUtc, item.Usage.ToUtc, item.Notes)).ToList();

    internal static IReadOnlyList<FlightTaskResourceDto> MapGeneralSupports(Flight flight) =>
        flight.GeneralSupports.OrderBy(item => item.Id).Select(item => new FlightTaskResourceDto(item.Id, item.GeneralSupport.GeneralSupportId, item.GeneralSupport.Name,
            (int)item.GeneralSupport.CalculationType, item.Usage.Quantity, item.Usage.FromUtc, item.Usage.ToUtc, item.Notes)).ToList();
}
