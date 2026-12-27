using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api;

/// <summary>
/// Tiny forward-only column adds so an existing database keeps working when a field is added.
/// EnsureCreated only builds a fresh database; it never alters one that already exists.
/// </summary>
public static class Schema
{
    public static async Task EnsureColumnsAsync(AppDb db)
    {
        // (table, column, sqlite type + default)
        var wanted = new (string Table, string Column, string Ddl)[]
        {
            ("AuthTokens", "CreatedAt", "INTEGER NOT NULL DEFAULT 0"),
            ("AuthTokens", "Label", "TEXT NULL"),
            ("Shops", "Billing", "TEXT NOT NULL DEFAULT 'monthly'"),
            ("Shops", "ArchivedAt", "INTEGER NULL"),
            ("ActivationCodes", "Tier", "TEXT NOT NULL DEFAULT 'basic'"),
            ("ActivationCodes", "Price", "INTEGER NOT NULL DEFAULT 0"),
            ("ActivationCodes", "ValidUntil", "INTEGER NULL"),
            ("StockMoves", "UnitPrice", "INTEGER NOT NULL DEFAULT 0"),
            ("Devices", "HeartbeatsEnabled", "INTEGER NOT NULL DEFAULT 1"),
            ("MenuItems", "Image", "TEXT NULL"),
        };

        foreach (var (table, column, ddl) in wanted)
        {
            var exists = await ColumnExistsAsync(db, table, column);
            if (exists) continue;
            // These values come only from the fixed `wanted` table above, never from a request.
            // Build the DDL as a plain SQL string so EF does not mistake identifiers for parameters.
            var sql = "ALTER TABLE \"" + table + "\" ADD COLUMN \"" + column + "\" " + ddl;
            try { await db.Database.ExecuteSqlRawAsync(sql); }
            catch { /* table may not exist yet on a brand-new file; EnsureCreated already made it */ }
        }

        // Codes created before tiers existed were saved with the period in "Plan".
        try
        {
            await db.Database.ExecuteSqlRawAsync(
                "UPDATE \"ActivationCodes\" SET \"Tier\" = 'basic' WHERE \"Tier\" IS NULL OR \"Tier\" = ''");
        }
        catch { }

        // New tables that EnsureCreated cannot add to an existing database.
        foreach (var ddl in newTables)
        {
            try { await db.Database.ExecuteSqlRawAsync(ddl); }
            catch { }
        }
    }

    private static readonly string[] newTables =
    {
        "CREATE TABLE IF NOT EXISTS \"SubscriptionPayments\" ( \"Id\" INTEGER NOT NULL CONSTRAINT \"PK_SubscriptionPayments\" PRIMARY KEY AUTOINCREMENT, \"ShopId\" INTEGER NOT NULL, \"Kind\" TEXT NOT NULL, \"Amount\" INTEGER NOT NULL, \"Tier\" TEXT NOT NULL, \"Billing\" TEXT NOT NULL, \"Days\" INTEGER NOT NULL, \"CodeId\" INTEGER NULL, \"Note\" TEXT NULL, \"CreatedAt\" INTEGER NOT NULL, \"CreatedBy\" TEXT NOT NULL, \"RefundedAt\" INTEGER NULL)",
        "CREATE TABLE IF NOT EXISTS \"Suppliers\" ( \"Id\" INTEGER NOT NULL CONSTRAINT \"PK_Suppliers\" PRIMARY KEY AUTOINCREMENT, \"ShopId\" INTEGER NOT NULL, \"Name\" TEXT NOT NULL, \"Phone\" TEXT NULL, \"Notes\" TEXT NULL, \"Active\" INTEGER NOT NULL DEFAULT 1, \"CreatedAt\" INTEGER NOT NULL DEFAULT 0)",
        "CREATE TABLE IF NOT EXISTS \"Purchases\" ( \"Id\" INTEGER NOT NULL CONSTRAINT \"PK_Purchases\" PRIMARY KEY AUTOINCREMENT, \"ShopId\" INTEGER NOT NULL, \"SupplierId\" INTEGER NULL, \"SupplierName\" TEXT NOT NULL DEFAULT '', \"InvoiceNo\" TEXT NULL, \"Total\" INTEGER NOT NULL DEFAULT 0, \"Paid\" INTEGER NOT NULL DEFAULT 0, \"Note\" TEXT NULL, \"CreatedAt\" INTEGER NOT NULL DEFAULT 0, \"CreatedBy\" TEXT NOT NULL DEFAULT '')",
        "CREATE TABLE IF NOT EXISTS \"PurchaseLines\" ( \"Id\" INTEGER NOT NULL CONSTRAINT \"PK_PurchaseLines\" PRIMARY KEY AUTOINCREMENT, \"PurchaseId\" INTEGER NOT NULL, \"MenuItemId\" INTEGER NOT NULL, \"Name\" TEXT NOT NULL DEFAULT '', \"Qty\" INTEGER NOT NULL DEFAULT 0, \"UnitCost\" INTEGER NOT NULL DEFAULT 0, \"Total\" INTEGER NOT NULL DEFAULT 0)",
        "CREATE TABLE IF NOT EXISTS \"StockTakes\" ( \"Id\" INTEGER NOT NULL CONSTRAINT \"PK_StockTakes\" PRIMARY KEY AUTOINCREMENT, \"ShopId\" INTEGER NOT NULL, \"Note\" TEXT NULL, \"CreatedAt\" INTEGER NOT NULL DEFAULT 0, \"CreatedBy\" TEXT NOT NULL DEFAULT '')",
        "CREATE TABLE IF NOT EXISTS \"StockTakeLines\" ( \"Id\" INTEGER NOT NULL CONSTRAINT \"PK_StockTakeLines\" PRIMARY KEY AUTOINCREMENT, \"StockTakeId\" INTEGER NOT NULL, \"MenuItemId\" INTEGER NOT NULL, \"Name\" TEXT NOT NULL DEFAULT '', \"SystemQty\" INTEGER NOT NULL DEFAULT 0, \"CountedQty\" INTEGER NOT NULL DEFAULT 0)",
        "CREATE TABLE IF NOT EXISTS \"StockMoves\" ( \"Id\" INTEGER NOT NULL CONSTRAINT \"PK_StockMoves\" PRIMARY KEY AUTOINCREMENT, \"ShopId\" INTEGER NOT NULL, \"MenuItemId\" INTEGER NOT NULL, \"ItemName\" TEXT NOT NULL DEFAULT '', \"Kind\" TEXT NOT NULL DEFAULT 'adjust', \"Qty\" INTEGER NOT NULL DEFAULT 0, \"UnitCost\" INTEGER NOT NULL DEFAULT 0, \"UnitPrice\" INTEGER NOT NULL DEFAULT 0, \"Note\" TEXT NULL, \"RefId\" INTEGER NULL, \"CreatedAt\" INTEGER NOT NULL DEFAULT 0, \"CreatedBy\" TEXT NOT NULL DEFAULT '')"
    };

    private static async Task<bool> ColumnExistsAsync(AppDb db, string table, string column)
    {
        try
        {
            var conn = db.Database.GetDbConnection();
            if (conn.State != System.Data.ConnectionState.Open) await conn.OpenAsync();
            using var cmd = conn.CreateCommand();
            cmd.CommandText = $"PRAGMA table_info(\"{table}\")";
            using var r = await cmd.ExecuteReaderAsync();
            while (await r.ReadAsync())
                if (string.Equals(r.GetString(1), column, StringComparison.OrdinalIgnoreCase)) return true;
        }
        catch { }
        return false;
    }
}
