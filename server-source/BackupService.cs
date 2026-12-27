using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api;

/// Per-shop backup and restore. Export captures every row the shop owns and seals it
/// with a SHA-256 checksum so tampering or corruption is detected before any restore.
/// The HTTP layer additionally encrypts the envelope with ASP.NET Data Protection, so a
/// leaked backup file is useless to anyone but this server.
public static class BackupService
{
    public const int Version = 1;

    public static string Sha256(string s) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(s)));

    public sealed record Envelope(int version, int shopId, long at, string checksum, string payload);

    /// Complete export of the current shop's data (the tenant filter scopes it) + checksum.
    public static async Task<string> ExportAsync(AppDb db, int shopId)
    {
        var data = new Dictionary<string, object>
        {
            ["settings"] = await db.Settings.AsNoTracking().ToListAsync(),
            ["menu"] = await db.MenuItems.AsNoTracking().ToListAsync(),
            ["suppliers"] = await db.Suppliers.AsNoTracking().ToListAsync(),
            ["customers"] = await db.Customers.AsNoTracking().ToListAsync(),
            ["devices"] = await db.Devices.AsNoTracking().ToListAsync(),
            ["invoices"] = await db.Invoices.AsNoTracking().ToListAsync(),
            ["sessions"] = await db.Sessions.AsNoTracking().ToListAsync(),
            ["shifts"] = await db.Shifts.AsNoTracking().ToListAsync(),
            ["stockMoves"] = await db.StockMoves.AsNoTracking().ToListAsync(),
            ["customerMoves"] = await db.CustomerMoves.AsNoTracking().ToListAsync(),
        };
        var payload = JsonSerializer.Serialize(data);
        return JsonSerializer.Serialize(
            new Envelope(Version, shopId, Clock.Now, Sha256(payload), payload));
    }

    /// Parse and verify a backup envelope. Returns null if the version is wrong or the
    /// checksum does not match the payload (corrupted or tampered).
    public static Envelope? Open(string envelopeJson)
    {
        try
        {
            var env = JsonSerializer.Deserialize<Envelope>(envelopeJson);
            if (env is null || env.version != Version) return null;
            return Sha256(env.payload) == env.checksum ? env : null;
        }
        catch { return null; }
    }

    /// True if the envelope is well-formed and its checksum matches (data integrity OK).
    public static bool VerifyIntegrity(string envelopeJson) => Open(envelopeJson) != null;

    /// Restore the catalog/config tables (settings, menu, suppliers) for the current shop
    /// from a verified backup, transactionally. Financial history (invoices, sessions,
    /// shifts, moves) is present in the export but is NOT auto-overwritten here, so a
    /// restore can never silently destroy accounting records. Returns false if the backup
    /// is invalid or belongs to another shop.
    public static async Task<bool> RestoreCatalogAsync(AppDb db, int shopId, string envelopeJson)
    {
        var env = Open(envelopeJson);
        if (env is null || env.shopId != shopId) return false;
        var data = JsonSerializer.Deserialize<Dictionary<string, JsonElement>>(env.payload);
        if (data is null) return false;

        await using var tx = await db.Database.BeginTransactionAsync();

        db.Settings.RemoveRange(await db.Settings.ToListAsync());
        await db.SaveChangesAsync();
        foreach (var e in data["settings"].EnumerateArray())
            db.Settings.Add(new Setting
            {
                ShopId = shopId,
                Key = e.GetProperty("Key").GetString() ?? "",
                Value = e.GetProperty("Value").GetString() ?? "",
            });

        db.MenuItems.RemoveRange(await db.MenuItems.ToListAsync());
        await db.SaveChangesAsync();
        foreach (var e in data["menu"].EnumerateArray())
        {
            var m = JsonSerializer.Deserialize<MenuItem>(e.GetRawText())!;
            m.Id = 0;            // let the DB assign fresh ids on restore
            m.ShopId = shopId;
            m.UpdatedAt = 0;
            db.MenuItems.Add(m);
        }

        db.Suppliers.RemoveRange(await db.Suppliers.ToListAsync());
        await db.SaveChangesAsync();
        foreach (var e in data["suppliers"].EnumerateArray())
        {
            var sup = JsonSerializer.Deserialize<Supplier>(e.GetRawText())!;
            sup.Id = 0;
            sup.ShopId = shopId;
            db.Suppliers.Add(sup);
        }

        await db.SaveChangesAsync();
        await tx.CommitAsync();
        return true;
    }
}
