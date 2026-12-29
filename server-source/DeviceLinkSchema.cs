using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;

// EF1002 justification: the statements below are DDL (ALTER TABLE ... ADD COLUMN)
// used for one-off schema migration. Their column names/types come ONLY from the
// hard-coded constant lists in this file — never from user input — and DDL cannot be
// parameterized. The interpolation is therefore safe; the analyzer warning is a false
// positive here and is suppressed with this justification.
#pragma warning disable EF1002
namespace CyberCafe.Api;
public static class DeviceLinkSchema
{
    public static async Task EnsureAsync(AppDb db, bool postgres)
    {
        if (postgres) {
            await db.Database.ExecuteSqlRawAsync("ALTER TABLE \"Devices\" ADD COLUMN IF NOT EXISTS \"RelayWriterId\" text NULL");
            await db.Database.ExecuteSqlRawAsync("ALTER TABLE \"Devices\" ADD COLUMN IF NOT EXISTS \"RelayWriterUntil\" bigint NULL");
            await db.Database.ExecuteSqlRawAsync("ALTER TABLE \"Devices\" ADD COLUMN IF NOT EXISTS \"RelayKey\" text NULL");
            await db.Database.ExecuteSqlRawAsync("ALTER TABLE \"Devices\" ADD COLUMN IF NOT EXISTS \"RelaySeenAt\" bigint NULL");
            await db.Database.ExecuteSqlRawAsync("ALTER TABLE \"Devices\" ADD COLUMN IF NOT EXISTS \"LastHeartbeatAt\" bigint NULL");
            await db.Database.ExecuteSqlRawAsync("ALTER TABLE \"Devices\" ADD COLUMN IF NOT EXISTS \"InputLockState\" text NULL");
            await db.Database.ExecuteSqlRawAsync("ALTER TABLE \"Devices\" ADD COLUMN IF NOT EXISTS \"InputLockReportedAt\" bigint NULL");
            foreach (var c in new[] { "Controllers integer", "ControllersAt bigint", "DoubleRate integer", "MultiRate integer" })
                await db.Database.ExecuteSqlRawAsync($"ALTER TABLE \"Devices\" ADD COLUMN IF NOT EXISTS \"{c.Split(' ')[0]}\" {c.Split(' ')[1]} NULL");
            return;
        }
        await using var tx = await db.Database.BeginTransactionAsync();
        using var cmd = db.Database.GetDbConnection().CreateCommand();
        cmd.Transaction = tx.GetDbTransaction(); cmd.CommandText = "PRAGMA table_info(\"Devices\")";
        var columns = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        using (var reader = await cmd.ExecuteReaderAsync()) { while (await reader.ReadAsync()) columns.Add(reader.GetString(1)); }
        if (!columns.Contains("RelayWriterId")) await db.Database.ExecuteSqlRawAsync("ALTER TABLE \"Devices\" ADD COLUMN \"RelayWriterId\" TEXT NULL");
        if (!columns.Contains("RelayWriterUntil")) await db.Database.ExecuteSqlRawAsync("ALTER TABLE \"Devices\" ADD COLUMN \"RelayWriterUntil\" INTEGER NULL");
        if (!columns.Contains("RelayKey")) await db.Database.ExecuteSqlRawAsync("ALTER TABLE \"Devices\" ADD COLUMN \"RelayKey\" TEXT NULL");
        if (!columns.Contains("RelaySeenAt")) await db.Database.ExecuteSqlRawAsync("ALTER TABLE \"Devices\" ADD COLUMN \"RelaySeenAt\" INTEGER NULL");
        if (!columns.Contains("LastHeartbeatAt")) await db.Database.ExecuteSqlRawAsync("ALTER TABLE \"Devices\" ADD COLUMN \"LastHeartbeatAt\" INTEGER NULL");
        if (!columns.Contains("InputLockState")) await db.Database.ExecuteSqlRawAsync("ALTER TABLE \"Devices\" ADD COLUMN \"InputLockState\" TEXT NULL");
        if (!columns.Contains("InputLockReportedAt")) await db.Database.ExecuteSqlRawAsync("ALTER TABLE \"Devices\" ADD COLUMN \"InputLockReportedAt\" INTEGER NULL");
        foreach (var c in new[] { "Controllers", "ControllersAt", "DoubleRate", "MultiRate" })
            if (!columns.Contains(c)) await db.Database.ExecuteSqlRawAsync($"ALTER TABLE \"Devices\" ADD COLUMN \"{c}\" INTEGER NULL");
        await tx.CommitAsync();
    }
}
