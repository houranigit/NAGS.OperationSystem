using Microsoft.EntityFrameworkCore.Migrations.Operations;

namespace Operations.Infrastructure.Persistence.Migrations;

public partial class Operations_FlightDeletion
{
    public override IReadOnlyList<MigrationOperation> UpOperations =>
    [
        .. base.UpOperations,
        new SqlOperation
        {
            // Idempotent scripts can add the column and backfill it in the same SQL batch.
            Sql = """
                EXEC(N'
                    UPDATE [operations].[flights]
                    SET [HasBeenEditedByAnotherUser] = 0
                    WHERE [UpdatedAtUtc] IS NULL;

                    INSERT INTO [operations].[flight_id_reservations] ([FlightId])
                    SELECT [Id] FROM [operations].[flights];
                ');
                """
        }
    ];
}
