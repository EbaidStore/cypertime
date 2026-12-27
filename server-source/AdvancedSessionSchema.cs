using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;

// EF1002 justification: the statements below are DDL (ALTER TABLE ... ADD COLUMN)
// used for one-off schema migration. Their column names/types come ONLY from the
// hard-coded constant lists in this file — never from user input — and DDL cannot be
// parameterized. The interpolation is therefore safe; the analyzer warning is a false
// positive here and is suppressed with this justification.
#pragma warning disable EF1002
namespace CyberCafe.Api;

/// <summary>Forward-only additions; fail startup rather than run incompatible billing.
/// Existing values default to the original single-rate, fixed-time billing model.</summary>
public static class AdvancedSessionSchema
{
    public static async Task EnsureAsync(AppDb db, bool postgres)
    {
        (string Name,string Sqlite,string Pg)[] columns = {
            ("OpenTime", "INTEGER NOT NULL DEFAULT 0", "boolean NOT NULL DEFAULT false"),
            ("PlayLabel", "TEXT NOT NULL DEFAULT 'عادي'", "text NOT NULL DEFAULT 'عادي'"),
            ("RateFromElapsed", "INTEGER NOT NULL DEFAULT 0", "bigint NOT NULL DEFAULT 0"),
            ("RateBaseCharge", "INTEGER NOT NULL DEFAULT 0", "integer NOT NULL DEFAULT 0"),
            ("MergedTimeCharge", "INTEGER NOT NULL DEFAULT 0", "integer NOT NULL DEFAULT 0"),
            ("MergedSeconds", "INTEGER NOT NULL DEFAULT 0", "bigint NOT NULL DEFAULT 0"),
            ("MergedIntoSessionId", "INTEGER NULL", "integer NULL")
        };
        await using var tx = await db.Database.BeginTransactionAsync();
        var conn = db.Database.GetDbConnection();
        foreach (var col in columns)
        {
            if (postgres) { await db.Database.ExecuteSqlRawAsync($"ALTER TABLE \"Sessions\" ADD COLUMN IF NOT EXISTS \"{col.Name}\" {col.Pg}"); continue; }
            bool exists = false;
            using (var cmd = conn.CreateCommand())
            {
                cmd.Transaction = tx.GetDbTransaction();
                cmd.CommandText = "PRAGMA table_info(\"Sessions\")";
                using var reader = await cmd.ExecuteReaderAsync();
                while (await reader.ReadAsync()) if (reader.GetString(1).Equals(col.Name, StringComparison.OrdinalIgnoreCase)) { exists = true; break; }
            }
            if (!exists) await db.Database.ExecuteSqlRawAsync($"ALTER TABLE \"Sessions\" ADD COLUMN \"{col.Name}\" {col.Sqlite}");
        }
        await tx.CommitAsync();
    }
}
