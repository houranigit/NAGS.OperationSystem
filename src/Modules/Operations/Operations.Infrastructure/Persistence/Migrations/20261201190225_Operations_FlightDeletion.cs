using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Operations.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class Operations_FlightDeletion : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<bool>(
                name: "HasBeenEditedByAnotherUser",
                schema: "operations",
                table: "flights",
                type: "bit",
                nullable: true);

            migrationBuilder.CreateTable(
                name: "flight_id_reservations",
                schema: "operations",
                columns: table => new
                {
                    FlightId = table.Column<Guid>(type: "uniqueidentifier", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_flight_id_reservations", x => x.FlightId);
                });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "flight_id_reservations",
                schema: "operations");

            migrationBuilder.DropColumn(
                name: "HasBeenEditedByAnotherUser",
                schema: "operations",
                table: "flights");
        }
    }
}
