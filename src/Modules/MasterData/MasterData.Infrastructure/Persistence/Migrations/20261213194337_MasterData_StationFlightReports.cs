using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace MasterData.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class MasterData_StationFlightReports : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "FirstFlightReportUtc",
                schema: "masterdata",
                table: "stations",
                type: "datetimeoffset",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "FlightReport",
                schema: "masterdata",
                table: "stations",
                type: "nvarchar(max)",
                nullable: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "FirstFlightReportUtc",
                schema: "masterdata",
                table: "stations");

            migrationBuilder.DropColumn(
                name: "FlightReport",
                schema: "masterdata",
                table: "stations");
        }
    }
}
