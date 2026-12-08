using BuildingBlocks.Domain.Entities;
using BuildingBlocks.Domain.Results;
using MasterData.Contracts.Resources;
using MasterData.Contracts.Seeding;
using Operations.Domain.ValueObjects;

namespace Operations.Domain.Flights;

public sealed partial class Flight
{
    private readonly List<FlightTool> _tools = [];
    private readonly List<FlightMaterial> _materials = [];
    private readonly List<FlightGeneralSupport> _generalSupports = [];

    public IReadOnlyList<FlightTool> Tools => _tools.AsReadOnly();
    public IReadOnlyList<FlightMaterial> Materials => _materials.AsReadOnly();
    public IReadOnlyList<FlightGeneralSupport> GeneralSupports => _generalSupports.AsReadOnly();
    public bool HasFlightResources => _tools.Count > 0 || _materials.Count > 0 || _generalSupports.Count > 0;

    public Result ReplaceResources(IReadOnlyList<FlightTaskToolInput>? tools, IReadOnlyList<FlightTaskMaterialInput>? materials,
        IReadOnlyList<FlightTaskGeneralSupportInput>? generalSupports, DateTimeOffset now)
    {
        if (tools is null && materials is null && generalSupports is null) return Result.Success();
        if (IsFlight)
            return Error.Validation("Flight-level resources are available on non-flights.", "Operations.FlightResources.NonFlightRequired");
        var approval = EnsureApprovalAllowsEdit();
        if (approval.IsFailure) return approval;
        if (_cancellationSubmissions.Count > 0)
            return Error.Conflict("Resource usage cannot be recorded on a canceled non-flight.", "Operations.FlightResources.Canceled");

        var toolValidation = Validate(tools, item => item.Id, item => item.Tool?.ToolId, item => item.Tool?.CalculationType,
            item => item.Usage, item => item.Notes, WellKnownMasterDataIds.UnknownTool, "Tool");
        if (toolValidation.IsFailure) return toolValidation;
        var materialValidation = Validate(materials, item => item.Id, item => item.Material?.MaterialId, item => item.Material?.CalculationType,
            item => item.Usage, item => item.Notes, WellKnownMasterDataIds.UnknownMaterial, "Material");
        if (materialValidation.IsFailure) return materialValidation;
        var supportValidation = Validate(generalSupports, item => item.Id, item => item.GeneralSupport?.GeneralSupportId,
            item => item.GeneralSupport?.CalculationType, item => item.Usage, item => item.Notes,
            WellKnownMasterDataIds.UnknownGeneralSupport, "General support");
        if (supportValidation.IsFailure) return supportValidation;

        if (tools is not null) Replace(_tools, tools, item => item.Id,
            (item, id) => new FlightTool(id, Id, item.Tool!, item.Usage!, item.Notes),
            (old, item) => old.Update(item.Tool!, item.Usage!, item.Notes));
        if (materials is not null) Replace(_materials, materials, item => item.Id,
            (item, id) => new FlightMaterial(id, Id, item.Material!, item.Usage!, item.Notes),
            (old, item) => old.Update(item.Material!, item.Usage!, item.Notes));
        if (generalSupports is not null) Replace(_generalSupports, generalSupports, item => item.Id,
            (item, id) => new FlightGeneralSupport(id, Id, item.GeneralSupport!, item.Usage!, item.Notes),
            (old, item) => old.Update(item.GeneralSupport!, item.Usage!, item.Notes));

        UpdatedAtUtc = now.ToUniversalTime();
        return Result.Success();
    }

    private static Result Validate<TInput>(IReadOnlyList<TInput>? inputs, Func<TInput, Guid?> idOf,
        Func<TInput, Guid?> referenceIdOf, Func<TInput, ResourceCalculationType?> calculationTypeOf,
        Func<TInput, ResourceUsage?> usageOf, Func<TInput, string?> notesOf, Guid unknownId, string label)
    {
        if (inputs is null) return Result.Success();
        var ids = new HashSet<Guid>();
        var references = new HashSet<Guid>();
        foreach (var item in inputs)
        {
            if (idOf(item) is not { } id || id == Guid.Empty || !ids.Add(id) ||
                referenceIdOf(item) is not { } reference || reference == Guid.Empty || !references.Add(reference) ||
                usageOf(item) is not { } usage || usage.CalculationType != calculationTypeOf(item))
                return Error.Validation("Provide a unique resource record and valid usage for each item.", "Operations.FlightResources.Invalid");

            var notes = OperationalWorkValidation.Description(reference, unknownId, notesOf(item), label);
            if (notes.IsFailure) return notes;
        }
        return Result.Success();
    }

    private static void Replace<TEntity, TInput>(List<TEntity> rows, IReadOnlyList<TInput> inputs,
        Func<TInput, Guid?> idOf, Func<TInput, Guid, TEntity> create, Action<TEntity, TInput> update) where TEntity : Entity<Guid>
    {
        var ids = inputs.Select(idOf).ToHashSet();
        rows.RemoveAll(row => !ids.Contains(row.Id));
        foreach (var item in inputs)
        {
            var id = idOf(item)!.Value;
            var row = rows.Find(row => row.Id == id);
            if (row is null) rows.Add(create(item, id));
            else update(row, item);
        }
    }
}
