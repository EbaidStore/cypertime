using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api.Api;

public record StoreReq(string? Url, string? WhatsAppUrl);

public static class StoreApi
{
    private const string DefaultUrl = "https://elshenawystore.runasp.net/";
    public static void Map(WebApplication app)
    {
        app.MapGet("/api/shop/storefront", (HttpContext ctx, AppDb db) => Read(ctx.IsOwner(), db));
        app.MapGet("/api/platform/storefront", (HttpContext ctx, AppDb db) => Read(ctx.IsPlatform(), db));
        app.MapPut("/api/platform/storefront", async (StoreReq request, HttpContext ctx, AppDb db) => {
            if (!ctx.IsPlatform()) return Denied();
            var url = request.Url?.Trim() ?? "";
            var whatsapp = request.WhatsAppUrl?.Trim() ?? "";
            if (url != "" && !ValidUrl(url, false)) return Results.BadRequest(new { error = "اكتب رابط متجر صحيح يبدأ بـ HTTPS أو سيبه فاضي لإخفاء المتجر" });
            if (whatsapp != "" && !ValidUrl(whatsapp, true)) return Results.BadRequest(new { error = "رابط واتساب لازم يكون رابط wa.me صحيح" });
            await Save(db, "storefrontUrl", url);
            await Save(db, "storefrontWhatsAppUrl", whatsapp);
            await db.SaveChangesAsync();
            return Results.Json(new { url, whatsAppUrl = whatsapp });
        });
    }
    private static async Task<IResult> Read(bool allowed, AppDb db)
    {
        if (!allowed) return Denied();
        var vals = await db.Settings.IgnoreQueryFilters().Where(x => x.ShopId == 0 && (x.Key == "storefrontUrl" || x.Key == "storefrontWhatsAppUrl")).ToDictionaryAsync(x => x.Key, x => x.Value);
        return Results.Json(new { url = vals.GetValueOrDefault("storefrontUrl", DefaultUrl), whatsAppUrl = vals.GetValueOrDefault("storefrontWhatsAppUrl", "") });
    }
    private static bool ValidUrl(string value, bool whatsapp) => value.Length <= 2048 && Uri.TryCreate(value, UriKind.Absolute, out var uri) &&
        uri.Scheme == "https" && uri.UserInfo == "" && !string.IsNullOrEmpty(uri.Host) && (!whatsapp || (uri.Host == "wa.me" && uri.AbsolutePath.Length is >= 8 and <= 16 && uri.AbsolutePath[1..].All(char.IsAsciiDigit)));
    private static async Task Save(AppDb db, string key, string value)
    {
        var row = await db.Settings.FirstOrDefaultAsync(x => x.Key == key);
        if (row == null) db.Settings.Add(new Setting { Key = key, Value = value }); else row.Value = value;
    }
    private static IResult Denied() => Results.Json(new { error = "مش مسموح للحساب ده" }, statusCode: 403);
}
