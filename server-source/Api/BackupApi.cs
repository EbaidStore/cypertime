using System.Globalization;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.EntityFrameworkCore;
using CyberCafe.Api.Services;

namespace CyberCafe.Api.Api;

public static class BackupApi
{
    // Per-shop protector: a backup sealed for one shop can't be unsealed (or restored) under another.
    static IDataProtector P(IDataProtectionProvider p, int shop) =>
        p.CreateProtector("CyberCafeBackup-v1", shop.ToString(CultureInfo.InvariantCulture));

    public static void Map(WebApplication app)
    {
        // Download an encrypted, integrity-sealed backup of the whole shop.
        app.MapGet("/api/backup", async (HttpContext ctx, AppDb db, IDataProtectionProvider dp) =>
        {
            if (!ctx.IsOwner()) return Results.Json(new { error = "النسخ الاحتياطي لصاحب المحل بس" }, statusCode: 403);
            var shop = ctx.Current().ShopId;
            var envelope = await BackupService.ExportAsync(db, shop);
            return Results.Json(new { backup = P(dp, shop).Protect(envelope), at = Clock.Now, shopId = shop });
        });

        // Restore catalog/config from an encrypted backup (verified + owner-only).
        app.MapPost("/api/restore", async (RestoreReq req, HttpContext ctx, AppDb db, IDataProtectionProvider dp) =>
        {
            if (!ctx.IsOwner()) return Results.Json(new { error = "الاستعادة لصاحب المحل بس" }, statusCode: 403);
            var shop = ctx.Current().ShopId;
            string envelope;
            try { envelope = P(dp, shop).Unprotect(req.Backup ?? ""); }
            catch { return Results.Json(new { error = "ملف النسخة الاحتياطية تالف أو مش بتاع المحل ده" }, statusCode: 400); }
            if (!BackupService.VerifyIntegrity(envelope))
                return Results.Json(new { error = "فشل التحقق من سلامة النسخة الاحتياطية" }, statusCode: 400);
            return await BackupService.RestoreCatalogAsync(db, shop, envelope)
                ? Results.Json(new { restored = true })
                : Results.Json(new { error = "الاستعادة فشلت" }, statusCode: 400);
        });
    }
}

/// Daily automatic backup: exports every shop, encrypts it, and keeps the last few
/// copies on disk under private/backups so a database loss is always recoverable.
public sealed class BackupScheduler(IServiceProvider services, IDataProtectionProvider dp,
    IWebHostEnvironment env, ILogger<BackupScheduler> log) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken ct)
    {
        // small initial delay so startup isn't slowed; then once a day.
        try { await Task.Delay(TimeSpan.FromMinutes(2), ct); } catch { return; }
        while (!ct.IsCancellationRequested)
        {
            try { await RunOnceAsync(ct); }
            catch (Exception e) { log.LogWarning(e, "auto-backup run failed"); }
            try { await Task.Delay(TimeSpan.FromHours(24), ct); } catch { break; }
        }
    }

    public async Task RunOnceAsync(CancellationToken ct)
    {
        // Place on-disk backups under the persistent data home (CYBERCAFE_HOME) when the app is
        // installed as a service, so an app-folder update never deletes them. Falls back to the
        // content root for demo/dev runs where no data home is set.
        var home = Environment.GetEnvironmentVariable("CYBERCAFE_HOME");
        var dir = !string.IsNullOrWhiteSpace(home)
            ? Path.Combine(home, "backups")
            : Path.Combine(env.ContentRootPath, "private", "backups");
        Directory.CreateDirectory(dir);
        using var scope = services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<AppDb>();
        var shops = await db.Shops.IgnoreQueryFilters().Select(s => s.Id).ToListAsync(ct);
        foreach (var shop in shops)
        {
            db.TenantId = shop;
            var envelope = await BackupService.ExportAsync(db, shop);
            var sealedText = dp.CreateProtector("CyberCafeBackup-v1", shop.ToString(CultureInfo.InvariantCulture)).Protect(envelope);
            var file = Path.Combine(dir, $"shop-{shop}-{DateTime.UtcNow:yyyyMMdd}.bak");
            await File.WriteAllTextAsync(file, sealedText, ct);
            // keep only the 7 most recent per shop
            var old = Directory.GetFiles(dir, $"shop-{shop}-*.bak").OrderByDescending(f => f).Skip(7).ToList();
            foreach (var f in old) { try { File.Delete(f); } catch { } }
        }
        log.LogInformation("auto-backup wrote {Count} shop backup(s)", shops.Count);
    }
}
