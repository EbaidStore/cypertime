using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;

// EF1002 justification: the statements below are DDL (ALTER TABLE ... ADD COLUMN)
// used for one-off schema migration. Their column names/types come ONLY from the
// hard-coded constant lists in this file — never from user input — and DDL cannot be
// parameterized. The interpolation is therefore safe; the analyzer warning is a false
// positive here and is suppressed with this justification.
#pragma warning disable EF1002
namespace CyberCafe.Api;

// Adds the "UpdatedAt" sync column to every syncable table, idempotently, for both providers.
// Existing rows default to 0, so a client's first pull (since=0) returns everything.
public static class SyncSchema
{
    static readonly string[] Tables =
        { "Devices", "Sessions", "Invoices", "MenuItems", "Settings", "Shifts", "StockMoves", "Customers" };

    public static async Task EnsureAsync(AppDb db, bool postgres)
    {
        if (postgres)
        {
            foreach (var t in Tables)
                await db.Database.ExecuteSqlRawAsync(
                    $"ALTER TABLE \"{t}\" ADD COLUMN IF NOT EXISTS \"UpdatedAt\" bigint NOT NULL DEFAULT 0");
            return;
        }
        foreach (var t in Tables)
        {
            await using var tx = await db.Database.BeginTransactionAsync();
            using var cmd = db.Database.GetDbConnection().CreateCommand();
            cmd.Transaction = tx.GetDbTransaction();
            cmd.CommandText = $"PRAGMA table_info(\"{t}\")";
            var cols = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            using (var r = await cmd.ExecuteReaderAsync())
                while (await r.ReadAsync()) cols.Add(r.GetString(1));
            if (!cols.Contains("UpdatedAt"))
                await db.Database.ExecuteSqlRawAsync(
                    $"ALTER TABLE \"{t}\" ADD COLUMN \"UpdatedAt\" INTEGER NOT NULL DEFAULT 0");
            await tx.CommitAsync();
        }
    }
}
