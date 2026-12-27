using System.Text.Json;
using System.Text.RegularExpressions;
using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;

namespace CyberCafe.Api.Api;

public record MachineActivateReq(string? Code, string? MachineId, string? ShopName);
public record MachineRefreshReq(int? ShopId, string? MachineId);
public record LocalActivateReq(string? Code);

public static class LicenseSchema
{
    public static async Task EnsureAsync(AppDb db, bool postgres)
    {
        if (postgres)
        {
            await db.Database.ExecuteSqlRawAsync("ALTER TABLE \"Shops\" ADD COLUMN IF NOT EXISTS \"MachineId\" text NULL");
            await db.Database.ExecuteSqlRawAsync("ALTER TABLE \"Shops\" ADD COLUMN IF NOT EXISTS \"MachineBoundAt\" bigint NULL");
            return;
        }
        await using var tx = await db.Database.BeginTransactionAsync();
        using var cmd = db.Database.GetDbConnection().CreateCommand();
        cmd.Transaction = tx.GetDbTransaction(); cmd.CommandText = "PRAGMA table_info(\"Shops\")";
        var cols = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        using (var r = await cmd.ExecuteReaderAsync()) { while (await r.ReadAsync()) cols.Add(r.GetString(1)); }
        if (!cols.Contains("MachineId")) await db.Database.ExecuteSqlRawAsync("ALTER TABLE \"Shops\" ADD COLUMN \"MachineId\" TEXT NULL");
        if (!cols.Contains("MachineBoundAt")) await db.Database.ExecuteSqlRawAsync("ALTER TABLE \"Shops\" ADD COLUMN \"MachineBoundAt\" INTEGER NULL");
        await tx.CommitAsync();
    }
}

public static class MachineLicenseApi
{
    static readonly Regex MachineFormat = new("^[0-9A-F]{5}(-[0-9A-F]{5}){3}$", RegexOptions.Compiled);
    static IResult Error(string error, int status) => Results.Json(new { error }, statusCode: status);

    /// <summary>Cloud: signs the current subscription of a shop for its bound computer.</summary>
    public static object Issue(Shop shop, string machineId)
    {
        var now = Clock.Now;
        // A suspended shop gets a license that is already past its grace: new sessions stop at the next refresh.
        var expires = shop.Status == "active" ? shop.ExpiresAt : Math.Min(shop.ExpiresAt, now - (LicenseRules.GraceDays + 1) * 86400L);
        var payload = new LicensePayload(1, shop.Id, shop.Name, shop.Plan, shop.DeviceLimit > 0 ? shop.DeviceLimit : 10,
            machineId, expires, now, LicenseRules.OfflineDays);
        var json = JsonSerializer.Serialize(payload);
        return new { license = new SignedLicense(json, LicenseApi.Sign(json)), shopId = shop.Id, expiresAt = Clock.Iso(expires) };
    }

    public static void Map(WebApplication app)
    {
        // ---------------- Cloud side ----------------
        app.MapPost("/api/license/machine-activate", async (MachineActivateReq req, AppDb db) =>
        {
            var machine = (req.MachineId ?? "").Trim().ToUpperInvariant();
            if (!MachineFormat.IsMatch(machine)) return Error("بصمة الجهاز غير صالحة", 400);
            var raw = (req.Code ?? "").Trim().ToUpperInvariant().Replace(" ", "");
            var now = Clock.Now;

            if (raw == "TRIAL")
            {
                // One free trial per computer, ever: re-running it returns the same (possibly expired) license.
                var existing = await db.Shops.IgnoreQueryFilters().FirstOrDefaultAsync(s => s.MachineId == machine);
                if (existing != null) return Results.Json(Issue(existing, machine));
                var name = string.IsNullOrWhiteSpace(req.ShopName) ? "محل جديد" : req.ShopName!.Trim()[..Math.Min(80, req.ShopName!.Trim().Length)];
                var shop = new Shop
                {
                    Name = name, OwnerName = name, Plan = "trial", Status = "active", CreatedAt = now,
                    ExpiresAt = now + LicenseRules.TrialDays * 86400L, DeviceLimit = 10,
                    LicenseKey = "TRIAL-" + PlatformApi.NewKey(), MachineId = machine, MachineBoundAt = now
                };
                db.Shops.Add(shop);
                await db.SaveChangesAsync();
                return Results.Json(Issue(shop, machine));
            }

            if (raw.Length < 8) return Error("الكود مش صحيح", 400);
            await using var tx = await db.Database.BeginTransactionAsync();
            var code = await db.ActivationCodes.FirstOrDefaultAsync(c => c.Code == raw);
            if (code == null) return Error("الكود مش موجود", 404);
            if (code.RevokedAt != null) return Error("الكود ده ملغي", 409);
            if (code.UsedAt != null) return Error("الكود ده مستخدم قبل كده", 409);
            if (code.ValidUntil != null && code.ValidUntil < now) return Error("الكود ده انتهت صلاحيته، خد كود جديد", 409);
            var target = await db.Shops.IgnoreQueryFilters().FirstOrDefaultAsync(s => s.Id == code.ShopId);
            if (target == null) return Error("المحل مش موجود", 404);
            if (target.MachineId != null && target.MachineId != machine)
                return Error("المحل ده متفعّل على كمبيوتر تاني. لو غيّرت الكمبيوتر كلم الدعم لنقل الرخصة.", 409);

            // A computer that used the free trial moves onto the paid shop (keeps its trial days on top).
            var trial = await db.Shops.IgnoreQueryFilters().FirstOrDefaultAsync(s => s.MachineId == machine && s.Id != target.Id);
            if (trial != null && trial.Plan == "trial") { trial.MachineId = null; trial.Status = "archived"; trial.ArchivedAt = now; }
            else if (trial != null) return Error("الكمبيوتر ده متفعّل لمحل تاني. كلم الدعم.", 409);

            target.ExpiresAt = Math.Max(target.ExpiresAt, now) + code.Days * 86400L;
            target.Plan = string.IsNullOrWhiteSpace(code.Tier) ? target.Plan : code.Tier;
            target.DeviceLimit = Math.Max(target.DeviceLimit, Plans.DeviceLimitFor(target.Plan));
            target.Billing = code.Plan == "yearly" ? "yearly" : target.Billing;
            target.Status = "active"; target.ArchivedAt = null;
            target.MachineId = machine; target.MachineBoundAt ??= now;
            code.UsedAt = now;
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(Issue(target, machine));
        });

        app.MapPost("/api/license/machine-refresh", async (MachineRefreshReq req, AppDb db) =>
        {
            var machine = (req.MachineId ?? "").Trim().ToUpperInvariant();
            if (!MachineFormat.IsMatch(machine) || req.ShopId is not int id) return Error("طلب غير صالح", 400);
            var shop = await db.Shops.IgnoreQueryFilters().FirstOrDefaultAsync(s => s.Id == id);
            if (shop == null || shop.MachineId != machine) return Error("الرخصة مش مربوطة بالكمبيوتر ده", 409);
            return Results.Json(Issue(shop, machine));
        });

        // Platform owner: move a license to a new computer (old one stops at its next refresh / offline window).
        app.MapPost("/api/platform/shops/{id:int}/release-machine", async (int id, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.IsPlatform()) return Error("الحاجة دي لمالك النظام بس", 403);
            var shop = await db.Shops.IgnoreQueryFilters().FirstOrDefaultAsync(s => s.Id == id);
            if (shop == null) return Error("المحل مش موجود", 404);
            shop.MachineId = null; shop.MachineBoundAt = null;
            await db.SaveChangesAsync();
            return Results.Json(new { ok = true });
        });

        // ---------------- Shop side ----------------
        app.MapGet("/api/license/status", (LicenseGuard guard) => Status(guard));

        app.MapPost("/api/license/local/activate", async (LocalActivateReq req, LicenseGuard guard, AppDb db, CancellationToken ct) =>
        {
            if (!guard.Enforced) return Error("السيرفر ده مش مربوط بسيرفر تفعيل", 409);
            var code = (req.Code ?? "").Trim();
            if (code.Length == 0) return Error("اكتب كود التفعيل", 400);
            var shopName = await db.Shops.IgnoreQueryFilters().OrderBy(s => s.Id).Select(s => s.Name).FirstOrDefaultAsync(ct) ?? "محل جديد";
            var err = await guard.ActivateAsync(code, shopName, ct);
            if (err != null) return Error(err, 409);
            await guard.MirrorIntoAsync(db);
            return Status(guard);
        });
    }

    public static IResult Status(LicenseGuard guard)
    {
        var s = guard.Current();
        return Results.Json(new
        {
            required = guard.Enforced,
            status = s.Status,
            canStartSessions = s.CanStartSessions,
            message = s.Message,
            plan = s.License?.Plan,
            shopName = s.License?.ShopName,
            deviceLimit = s.License?.DeviceLimit,
            expiresAt = Clock.Iso(s.License?.ExpiresAt),
            daysLeft = s.DaysLeft,
            offlineUntil = Clock.Iso(s.License is LicensePayload l ? l.IssuedAt + l.OfflineDays * 86400L : null),
            machineId = guard.MachineId,
            lastRefreshAt = Clock.Iso(guard.LastRefreshAt),
            lastRefreshError = guard.LastRefreshError
        });
    }
}
