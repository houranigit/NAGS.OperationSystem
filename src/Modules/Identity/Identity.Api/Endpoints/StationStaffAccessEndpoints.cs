using BuildingBlocks.Api.Authorization;
using BuildingBlocks.Api.Concurrency;
using BuildingBlocks.Api.Results;
using BuildingBlocks.Application.Persistence;
using BuildingBlocks.Domain.Results;
using Identity.Application.Features.Users;
using Identity.Domain.Authorization;
using MediatR;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Routing;

namespace Identity.Api.Endpoints;

internal static class StationStaffAccessEndpoints
{
    public static void Map(IEndpointRouteBuilder group)
    {
        var access = group.MapGroup("/users/{id:guid}/station-access")
            .WithTags("Identity.Users")
            .RequirePermission(IdentityPermissions.Users.AssignRole)
            .RequirePermission(IdentityPermissions.Users.ChangeAccountType);

        access.MapGet("", async (Guid id, Guid? operationId, ISender sender, CancellationToken ct) =>
            (await sender.Send(new GetStationStaffAccessStatusQuery(id, operationId), ct)).ToOk());

        access.MapGet("/options", async (Guid id, ISender sender, CancellationToken ct) =>
            (await sender.Send(new GetStationStaffAccessOptionsQuery(id), ct)).ToOk())
            .RequirePermission(StationStaffAccessPermissions.GrantStaffAccess);

        access.MapPost("", async (Guid id, ChangeStationStaffAccessRequest request, HttpRequest http, ISender sender, CancellationToken ct) =>
        {
            if (http.GetIfMatch() is not { } rowVersion)
                return ApiResults.Problem(ConcurrencyErrors.PreconditionRequired);

            var staffRowVersion = ETag.Parse(request.StaffRowVersion);
            if (request.StaffRowVersion is not null && staffRowVersion is null)
            {
                return ApiResults.Problem(Error.Validation("The selected staff member's version is invalid.",
                    "Identity.User.StationStaffSelectionRequired"));
            }

            var result = await sender.Send(new ConvertStationStaffAccessCommand(
                id, request.RoleId, request.StaffMemberId, staffRowVersion, rowVersion), ct);
            if (result.IsFailure)
                return ApiResults.Problem(result.Error);

            return Results.Accepted($"/api/v1/identity/users/{id}/station-access?operationId={result.Value.OperationId}", result.Value);
        });
    }

    private sealed record ChangeStationStaffAccessRequest(Guid RoleId, Guid? StaffMemberId, string? StaffRowVersion);
}
