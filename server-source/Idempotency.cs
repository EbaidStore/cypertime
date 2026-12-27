using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api;

// Records that a mutating operation with a given client RequestId has been applied,
// so that replaying it (e.g. when an offline queue syncs after the network returns)
// never applies the same financial/physical effect twice. The unique index
// (ShopId, RequestId) makes this safe even under concurrent replays.
public class IdempotencyKey : ITenantEntity
{
    public int Id { get; set; }
    public int ShopId { get; set; }
    public string RequestId { get; set; } = "";
    public string Op { get; set; } = "";
    public long At { get; set; }
}

public static class Idem
{
    /// <summary>
    /// Returns true if this RequestId was already processed for the current shop (a replay) —
    /// the caller must then skip the side effect and return the current state. On first sight it
    /// records the key inside the caller's transaction and returns false so the op proceeds; the
    /// key is persisted only if that transaction commits, keeping the key and the effect atomic.
    /// </summary>
    public static async Task<bool> SeenAsync(AppDb db, string? requestId, string op)
    {
        if (string.IsNullOrEmpty(requestId)) return false;
        if (await db.IdempotencyKeys.AnyAsync(x => x.RequestId == requestId)) return true;
        db.IdempotencyKeys.Add(new IdempotencyKey { RequestId = requestId, Op = op, At = Clock.Now });
        return false;
    }
}

public static class IdempotencySchema
{
    public static async Task EnsureAsync(AppDb db, bool postgres)
    {
        var create = postgres
            ? "CREATE TABLE IF NOT EXISTS \"IdempotencyKeys\" (\"Id\" SERIAL PRIMARY KEY, \"ShopId\" integer NOT NULL, \"RequestId\" text NOT NULL, \"Op\" text NOT NULL, \"At\" bigint NOT NULL)"
            : "CREATE TABLE IF NOT EXISTS \"IdempotencyKeys\" (\"Id\" INTEGER PRIMARY KEY AUTOINCREMENT, \"ShopId\" INTEGER NOT NULL, \"RequestId\" TEXT NOT NULL, \"Op\" TEXT NOT NULL, \"At\" INTEGER NOT NULL)";
        await db.Database.ExecuteSqlRawAsync(create);
        await db.Database.ExecuteSqlRawAsync(
            "CREATE UNIQUE INDEX IF NOT EXISTS \"IX_IdempotencyKeys_ShopId_RequestId\" ON \"IdempotencyKeys\" (\"ShopId\", \"RequestId\")");
    }
}
