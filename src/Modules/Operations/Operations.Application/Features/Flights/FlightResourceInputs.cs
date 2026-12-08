using BuildingBlocks.Domain.Results;
using MasterData.Contracts.Readers;
using Operations.Application.Contracts;
using Operations.Domain.Flights;

namespace Operations.Application.Features.Flights;

internal sealed record PreparedFlightResources(bool Matches, IReadOnlyList<FlightTaskToolInput>? Tools = null,
    IReadOnlyList<FlightTaskMaterialInput>? Materials = null, IReadOnlyList<FlightTaskGeneralSupportInput>? GeneralSupports = null)
{
    internal Result Apply(Flight flight, DateTimeOffset now) =>
        Matches ? Result.Success() : flight.ReplaceResources(Tools, Materials, GeneralSupports, now);
}

internal static class FlightResourceInputs
{
    internal static async Task<Result<PreparedFlightResources>> PrepareAsync(IMasterDataReader masterData, Flight flight,
        IReadOnlyList<SaveFlightTaskResourceRequest>? tools, IReadOnlyList<SaveFlightTaskResourceRequest>? materials,
        IReadOnlyList<SaveFlightTaskResourceRequest>? generalSupports, CancellationToken ct)
    {
        foreach (var list in new[] { tools, materials, generalSupports })
            if (list is not null && !FlightTaskInputs.ResourcesValid(list))
                return Error.Validation("Resource selections and record identities must be present and unique within each list.",
                    "Operations.FlightResources.Invalid");

        var toolsMatch = tools is null || tools.Count == flight.Tools.Count && flight.Tools.All(old => tools.Any(item =>
            FlightTaskInputs.ResourceMatches(old.Id, old.Tool.ToolId, old.Usage, old.Notes, item)));
        var materialsMatch = materials is null || materials.Count == flight.Materials.Count && flight.Materials.All(old => materials.Any(item =>
            FlightTaskInputs.ResourceMatches(old.Id, old.Material.MaterialId, old.Usage, old.Notes, item)));
        var supportMatches = generalSupports is null || generalSupports.Count == flight.GeneralSupports.Count &&
            flight.GeneralSupports.All(old => generalSupports.Any(item =>
                FlightTaskInputs.ResourceMatches(old.Id, old.GeneralSupport.GeneralSupportId, old.Usage, old.Notes, item)));
        if (toolsMatch && materialsMatch && supportMatches)
            return new PreparedFlightResources(true);

        IReadOnlyList<FlightTaskToolInput>? resolvedTools = null;
        if (!toolsMatch)
        {
            var result = await FlightTaskInputs.ResolveToolsAsync(tools!,
                item => flight.Tools.SingleOrDefault(old => old.Id == item.Id && old.Tool.ToolId == item.ResourceId)?.Tool, masterData, ct);
            if (result.IsFailure) return result.Error;
            resolvedTools = result.Value;
        }

        IReadOnlyList<FlightTaskMaterialInput>? resolvedMaterials = null;
        if (!materialsMatch)
        {
            var result = await FlightTaskInputs.ResolveMaterialsAsync(materials!,
                item => flight.Materials.SingleOrDefault(old => old.Id == item.Id && old.Material.MaterialId == item.ResourceId)?.Material, masterData, ct);
            if (result.IsFailure) return result.Error;
            resolvedMaterials = result.Value;
        }

        IReadOnlyList<FlightTaskGeneralSupportInput>? resolvedSupport = null;
        if (!supportMatches)
        {
            var result = await FlightTaskInputs.ResolveGeneralSupportsAsync(generalSupports!,
                item => flight.GeneralSupports.SingleOrDefault(old => old.Id == item.Id && old.GeneralSupport.GeneralSupportId == item.ResourceId)?.GeneralSupport, masterData, ct);
            if (result.IsFailure) return result.Error;
            resolvedSupport = result.Value;
        }

        return new PreparedFlightResources(false, resolvedTools, resolvedMaterials, resolvedSupport);
    }
}
