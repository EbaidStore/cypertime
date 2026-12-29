using Microsoft.EntityFrameworkCore;
namespace CyberCafe.Api.Services;

/// <summary>The caller opens a database transaction first. PostgreSQL operations share one
/// transaction-scoped lock; SQLite's write transaction serializes writers.</summary>
public static class LicenseTransactions
{
    public static async Task LockAsync(AppDb db)
    {
        if (db.Database.ProviderName?.Contains("Npgsql",StringComparison.OrdinalIgnoreCase)==true)
            await db.Database.ExecuteSqlRawAsync("SELECT pg_advisory_xact_lock(81280421)");
    }
    public static void ApplyCode(Shop shop, ActivationCode code, long now)
    {
        shop.ExpiresAt=Math.Max(shop.ExpiresAt,now)+code.Days*86400L;
        shop.Plan=Plans.TierOr(code.Tier,shop.Plan);
        shop.DeviceLimit=Plans.DeviceLimitFor(shop.Plan);
        shop.Billing=Plans.BillingOr(code.Plan,shop.Billing);
        shop.Status="active"; shop.ArchivedAt=null;
        code.UsedAt=now;
    }
}
