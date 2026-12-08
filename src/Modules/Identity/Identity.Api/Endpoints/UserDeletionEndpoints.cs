using BuildingBlocks.Api.Authorization;
using BuildingBlocks.Api.Concurrency;
using BuildingBlocks.Api.Results;
using BuildingBlocks.Application.Persistence;
using Identity.Application.Features.Users;
using Identity.Domain.Authorization;
using MediatR;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Routing;

namespace Identity.Api.Endpoints;

internal static class UserDeletionEndpoints
{
    public static void Map(RouteGroupBuilder users)
    {
        users.MapDelete("/{id:guid}", async (Guid id, HttpRequest http, ISender sender, CancellationToken ct) =>
        {
            if (http.GetIfMatch() is not { } rowVersion)
                return ApiResults.Problem(ConcurrencyErrors.PreconditionRequired);

            var result = await sender.Send(new DeleteUserCommand(id, rowVersion), ct);
            return result.ToNoContent();
        }).RequirePermission(IdentityPermissions.Users.Delete);
    }
}
