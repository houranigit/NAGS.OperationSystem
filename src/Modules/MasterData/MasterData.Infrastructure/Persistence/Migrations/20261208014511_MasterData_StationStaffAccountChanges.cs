using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace MasterData.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class MasterData_StationStaffAccountChanges : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<Guid>(
                name: "PortalConversionId",
                schema: "masterdata",
                table: "staff_members",
                type: "uniqueidentifier",
                nullable: true);

            migrationBuilder.AddColumn<Guid>(
                name: "PortalLinkId",
                schema: "masterdata",
                table: "staff_members",
                type: "uniqueidentifier",
                nullable: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "PortalConversionId",
                schema: "masterdata",
                table: "staff_members");

            migrationBuilder.DropColumn(
                name: "PortalLinkId",
                schema: "masterdata",
                table: "staff_members");
        }
    }
}
