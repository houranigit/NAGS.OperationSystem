using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Identity.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class Identity_UserDeletionAndStationStaffAccountChanges : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "DeletedAtUtc",
                schema: "identity",
                table: "users",
                type: "datetimeoffset",
                nullable: true);

            migrationBuilder.AddColumn<bool>(
                name: "StationStaffAccessPending",
                schema: "identity",
                table: "users",
                type: "bit",
                nullable: false,
                defaultValue: false);

            migrationBuilder.AddColumn<Guid>(
                name: "StationStaffLinkId",
                schema: "identity",
                table: "users",
                type: "uniqueidentifier",
                nullable: true);

            migrationBuilder.CreateTable(
                name: "station_staff_access_changes",
                schema: "identity",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    UserId = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    StaffMemberId = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    ActorId = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    TargetRoleId = table.Column<Guid>(type: "uniqueidentifier", nullable: false),
                    ExpectedUserRowVersion = table.Column<byte[]>(type: "varbinary(8)", maxLength: 8, nullable: false),
                    ExpectedTargetRolePermissions = table.Column<byte[]>(type: "varbinary(32)", maxLength: 32, nullable: false),
                    Attach = table.Column<bool>(type: "bit", nullable: false),
                    CreatedAtUtc = table.Column<DateTimeOffset>(type: "datetimeoffset", nullable: false),
                    Status = table.Column<string>(type: "nvarchar(24)", maxLength: 24, nullable: false),
                    ErrorCode = table.Column<string>(type: "nvarchar(128)", maxLength: 128, nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_station_staff_access_changes", x => x.Id);
                });

            migrationBuilder.CreateIndex(
                name: "IX_station_staff_access_changes_UserId_CreatedAtUtc",
                schema: "identity",
                table: "station_staff_access_changes",
                columns: new[] { "UserId", "CreatedAtUtc" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "station_staff_access_changes",
                schema: "identity");

            migrationBuilder.DropColumn(
                name: "DeletedAtUtc",
                schema: "identity",
                table: "users");

            migrationBuilder.DropColumn(
                name: "StationStaffAccessPending",
                schema: "identity",
                table: "users");

            migrationBuilder.DropColumn(
                name: "StationStaffLinkId",
                schema: "identity",
                table: "users");
        }
    }
}
