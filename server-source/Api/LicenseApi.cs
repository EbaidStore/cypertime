using System.Security.Cryptography;
using System.Text;
using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api.Api;

public record LicenseCheckReq(string? LicenseKey, string? DeviceId, string? AppVersion);

/// <summary>
/// Cloud side only: accounts, shops and subscriptions. The shop's day-to-day work
/// (devices, sessions, drinks, invoices) lives on the phone and never calls this.
/// The phone caches a signed license and keeps working offline inside the grace window.
/// </summary>
public static class LicenseApi
{
    public const int GraceDays = LicenseRules.GraceDays;

    // Asymmetric signing: the phone/desktop apps only ever hold the PUBLIC key, so a copied app
    // cannot mint licenses. The private key lives next to the data-protection keys.
    private static readonly Lazy<ECDsa> Key = new(LoadKey);

    private static ECDsa LoadKey()
    {
        var dir = Environment.GetEnvironmentVariable("CYBERCAFE_DATA_KEYS");
        if (string.IsNullOrWhiteSpace(dir))
            dir = Path.Combine(AppContext.BaseDirectory, "keys");
        Directory.CreateDirectory(dir);
        var path = Path.Combine(dir, "license-signing.pem");
        var ecdsa = ECDsa.Create();
        if (File.Exists(path))
        {
            ecdsa.ImportFromPem(File.ReadAllText(path));
            return ecdsa;
        }
        ecdsa.GenerateKey(ECCurve.NamedCurves.nistP256);
        File.WriteAllText(path, ecdsa.ExportPkcs8PrivateKeyPem());
        if (!OperatingSystem.IsWindows())
            File.SetUnixFileMode(path, UnixFileMode.UserRead | UnixFileMode.UserWrite);
        return ecdsa;
    }

    public static string PublicKeyPem => Key.Value.ExportSubjectPublicKeyInfoPem();

    public static void Map(WebApplication app)
    {
        app.MapPost("/api/license/check", Check);
        app.MapPost("/api/license/activate", Check);
        app.MapGet("/api/license/public-key", () => Results.Text(PublicKeyPem, "application/x-pem-file"));
    }

    private static async Task<IResult> Check(LicenseCheckReq req, AppDb db)
    {
        if (string.IsNullOrWhiteSpace(req.LicenseKey))
            return Results.Json(new { valid = false, status = "unknown", error = "مفيش مفتاح" }, statusCode: 400);

        var key = req.LicenseKey.Trim().ToUpperInvariant();
        var shop = await db.Shops.IgnoreQueryFilters().FirstOrDefaultAsync(s => s.LicenseKey == key);
        if (shop == null)
            return Results.Json(new { valid = false, status = "unknown", error = "المفتاح مش معروف" }, statusCode: 404);

        var now = Clock.Now;
        var graceEnds = shop.ExpiresAt + GraceDays * 86400L;
        var status = shop.Status != "active" ? "suspended"
            : now <= shop.ExpiresAt ? "active"
            : now <= graceEnds ? "grace"
            : "expired";

        var payload = $"{shop.Id}|{shop.Name}|{shop.Plan}|{shop.Billing}|{shop.ExpiresAt}|{status}|{now}";
        var signature = Sign(payload);

        return Results.Json(new
        {
            valid = status is "active" or "grace",
            status,
            shopId = shop.Id,
            shopName = shop.Name,
            plan = shop.Plan,
            billing = shop.Billing,
            deviceLimit = shop.DeviceLimit,
            expiresAt = Clock.Iso(shop.ExpiresAt),
            graceEndsAt = Clock.Iso(graceEnds),
            serverTime = now,
            payload,
            signature,
            signatureAlg = "ES256"
        });
    }

    /// <summary>ECDSA P-256 / SHA-256 over the UTF-8 payload, IEEE P1363 (r||s) encoding, base64.</summary>
    public static string Sign(string payload) =>
        Convert.ToBase64String(Key.Value.SignData(Encoding.UTF8.GetBytes(payload), HashAlgorithmName.SHA256));

    public static bool Verify(string payload, string signature)
    {
        try { return Key.Value.VerifyData(Encoding.UTF8.GetBytes(payload), Convert.FromBase64String(signature), HashAlgorithmName.SHA256); }
        catch (FormatException) { return false; }
    }
}
