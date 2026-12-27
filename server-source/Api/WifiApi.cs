using Microsoft.AspNetCore.DataProtection;
using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;
using System.Security.Cryptography;

namespace CyberCafe.Api.Api;

public record ImportVouchersReq(List<string>? Codes);
public static class WifiApi
{
    private static IDataProtector Protector(IDataProtectionProvider p, int shop) => p.CreateProtector("CafeWifiVoucher-v1", shop.ToString(System.Globalization.CultureInfo.InvariantCulture));
    public static void Map(WebApplication app)
    {
        var g = app.MapGroup("/api/wifi-vouchers");
        g.MapGet("", async (HttpContext ctx, AppDb db) => {
            if (!Allowed(ctx)) return Denied();
            var available = await db.WifiVouchers.CountAsync(x => x.InvoiceId == null);
            var issued = await db.WifiVouchers.CountAsync(x => x.InvoiceId != null);
            return Results.Json(new { available, issued, source = "manual" });
        });
        g.MapPost("/import", async (ImportVouchersReq req, HttpContext ctx, AppDb db, IDataProtectionProvider protection) => {
            if (ctx.CurrentShop() == null || !ctx.IsOwner()) return Denied();
            if (req.Codes is not { Count: >= 1 and <= 250 } || req.Codes.Any(x => string.IsNullOrWhiteSpace(x) || x.Length > 160 || x.Any(char.IsControl)))
                return Invalid("اكتب من 1 لـ250 كود، كود واحد في كل سطر");
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            var secret = Protector(protection, db.TenantId);
            // Owners supply hotspot codes, not Wi-Fi admin credentials. Never return the unissued pool.
            var encrypted = await db.WifiVouchers.Select(x => x.ProtectedCode).ToListAsync();
            var prior = new HashSet<string>(StringComparer.Ordinal);
            try { foreach (var item in encrypted) prior.Add(secret.Unprotect(item)); }
            catch (CryptographicException) { return Invalid("مفاتيح تخزين أكواد الواي فاي مش متاحة. راجع إعدادات السيرفر", 503); }
            var fresh = req.Codes.Select(x => x.Trim()).Where(prior.Add).ToArray();
            db.WifiVouchers.AddRange(fresh.Select(x => new WifiVoucher { ProtectedCode = secret.Protect(x), AddedAt = Clock.Now }));
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(new { added = fresh.Length, skipped = req.Codes.Count - fresh.Length });
        });
        g.MapPost("/invoices/{id:int}", async (int id, HttpContext ctx, AppDb db, IDataProtectionProvider protection) => {
            if (!Allowed(ctx)) return Denied();
            ctx.Response.Headers.CacheControl = "no-store";
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if (!await db.Invoices.AnyAsync(i => i.Id == id)) return Invalid("الفاتورة مش موجودة", 404);
            var voucher = await db.WifiVouchers.FirstOrDefaultAsync(x => x.InvoiceId == id);
            voucher ??= await db.WifiVouchers.Where(x => x.InvoiceId == null).OrderBy(x => x.Id).FirstOrDefaultAsync();
            if (voucher == null) return Invalid("مخزون أكواد الواي فاي خلص. اطلب من صاحب المحل يضيف أكواد", 409);
            string code;
            try { code = Protector(protection, db.TenantId).Unprotect(voucher.ProtectedCode); }
            catch (CryptographicException) { return Invalid("مفاتيح تخزين أكواد الواي فاي مش متاحة. راجع إعدادات السيرفر", 503); }
            voucher.InvoiceId ??= id;
            voucher.IssuedAt ??= Clock.Now;
            voucher.IssuedBy ??= ctx.Current().FullName;
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(new { code });
        });
    }
    private static bool Allowed(HttpContext c) => c.CurrentShop() != null && c.Can(Perms.Invoices);
    private static IResult Invalid(string message, int status = 400) => Results.Json(new { error = message }, statusCode: status);
    private static IResult Denied() => Invalid("مش مسموح للحساب ده يدير أكواد الواي فاي", 403);
}
