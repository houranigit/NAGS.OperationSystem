using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Operations.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class Operations_SplitFlightNumbers : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(
                name: "ArrivalFlightNumber",
                schema: "operations",
                table: "flights",
                type: "varchar(12)",
                unicode: false,
                maxLength: 12,
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "CustomerCode",
                schema: "operations",
                table: "flights",
                type: "varchar(4)",
                unicode: false,
                maxLength: 4,
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "DepartureFlightNumber",
                schema: "operations",
                table: "flights",
                type: "varchar(12)",
                unicode: false,
                maxLength: 12,
                nullable: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "ArrivalFlightNumber",
                schema: "operations",
                table: "flights");

            migrationBuilder.DropColumn(
                name: "CustomerCode",
                schema: "operations",
                table: "flights");

            migrationBuilder.DropColumn(
                name: "DepartureFlightNumber",
                schema: "operations",
                table: "flights");
        }
    }
}
