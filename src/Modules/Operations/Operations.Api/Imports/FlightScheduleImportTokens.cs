using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.AspNetCore.DataProtection;

namespace Operations.Api.Imports;

internal sealed class FlightScheduleImportTokens(IDataProtectionProvider protection)
{
    private readonly IDataProtector readyProtector = protection.CreateProtector("OperationsSystem.FlightScheduleImport.ReadyRows.v1");
    private readonly IDataProtector failedProtector = protection.CreateProtector("OperationsSystem.FlightScheduleImport.FailedRows.v1");

    public string IssueReady(Guid userId, MemoryStream workbook, int[] rows) =>
        readyProtector.Protect(JsonSerializer.Serialize(new RowSelection(userId, Hash(workbook), Guid.NewGuid(), rows)));

    public string IssueFailed(Guid userId, MemoryStream workbook, int[] rows) =>
        failedProtector.Protect(JsonSerializer.Serialize(new RowSelection(userId, Hash(workbook), null, rows)));

    public RowSelection? ReadReady(string token, Guid userId, MemoryStream workbook) =>
        Read(readyProtector, token, userId, workbook) is { AttemptId: { } attemptId } selection && attemptId != Guid.Empty
            ? selection
            : null;

    public RowSelection? ReadFailed(string token, Guid userId, MemoryStream workbook) =>
        Read(failedProtector, token, userId, workbook) is { AttemptId: null } selection ? selection : null;

    private static RowSelection? Read(IDataProtector protector, string token, Guid userId, MemoryStream workbook)
    {
        try
        {
            var selection = JsonSerializer.Deserialize<RowSelection>(protector.Unprotect(token));
            if (selection is not { Rows.Length: > 0 } || selection.UserId != userId ||
                !string.Equals(selection.WorkbookHash, Hash(workbook), StringComparison.Ordinal) ||
                selection.Rows.Any(row => row < 2 || row > FlightScheduleImportWorkbook.MaxRows + 1))
            {
                return null;
            }

            return selection;
        }
        catch (Exception exception) when (exception is CryptographicException or FormatException or JsonException)
        {
            return null;
        }
    }

    private static string Hash(MemoryStream workbook) =>
        Convert.ToHexString(SHA256.HashData(workbook.GetBuffer().AsSpan(0, (int)workbook.Length)));

    internal sealed record RowSelection(Guid UserId, string WorkbookHash, Guid? AttemptId, int[] Rows);
}
