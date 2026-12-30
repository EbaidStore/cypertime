using System.Security.Cryptography;
using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api.Services;

public static class Perms
{
    public const string Devices = "devices";
    public const string Menu = "menu";
    public const string Staff = "staff";
    public const string Revenue = "revenue";
    public const string Sessions = "sessions";
    public const string Items = "items";
    public const string Invoices = "invoices";
    public const string Settings = "settings";
    public const string Pause = "pause";
    public const string Stock = "stock";

    public static readonly string[] All =
        { Devices, Menu, Staff, Revenue, Sessions, Items, Invoices, Settings, Pause, Stock };

    public static readonly string[] CashierDefault = { Sessions, Items, Invoices };

    /// staff build: everything a cashier needs, and no pause at all
    public static readonly string[] StaffDefault = { Sessions, Items, Invoices };

    public static string Join(IEnumerable<string> values) =>
        string.Join(",", values.Where(v => All.Contains(v)).Distinct());

    public static string[] Parse(string? raw) =>
        string.IsNullOrWhiteSpace(raw)
            ? Array.Empty<string>()
            : raw.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
}

public static class PasswordHasher
{
    private const int Iterations = 100_000;

    public static string Hash(string password)
    {
        var salt = RandomNumberGenerator.GetBytes(16);
        var key = Rfc2898DeriveBytes.Pbkdf2(password, salt, Iterations, HashAlgorithmName.SHA256, 32);
        return $"pbkdf2${Convert.ToBase64String(salt)}${Convert.ToBase64String(key)}";
    }

    public static bool Verify(string password, string stored)
    {
        var parts = stored.Split('$');
        if (parts.Length != 3) return false;
        try
        {
            var salt = Convert.FromBase64String(parts[1]);
            var key = Convert.FromBase64String(parts[2]);
            var test = Rfc2898DeriveBytes.Pbkdf2(password, salt, Iterations, HashAlgorithmName.SHA256, 32);
            return CryptographicOperations.FixedTimeEquals(key, test);
        }
        catch { return false; }
    }
}

/// <summary>Session tokens are only stored as SHA-256 hashes, so a leaked database cannot be replayed.</summary>
public static class TokenHash
{
    public static string Of(string token) =>
        Convert.ToHexString(SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(token))).ToLowerInvariant();
}

public static class PasswordPolicy
{
    public const int MinLength = 8;
    public static string? Check(string? password, string? username = null)
    {
        if (string.IsNullOrEmpty(password) || password.Length < MinLength) return $"كلمة السر لازم تكون {MinLength} حروف على الأقل";
        if (password.Length > 128) return "كلمة السر طويلة جدًا";
        if (!string.IsNullOrEmpty(username) && password.Equals(username, StringComparison.OrdinalIgnoreCase)) return "كلمة السر لازم تكون مختلفة عن اسم المستخدم";
        if (password.Distinct().Count() < 4) return "كلمة السر سهلة جدًا";
        return null;
    }
}

public class AuthService
{
    private readonly AppDb _db;
    public AuthService(AppDb db, LicenseGuard license) { _db = db; License = license; }

    public string? ClientLabel { get; set; }
    // Verifying against a fixed hash keeps response time equal for unknown usernames (no user enumeration).
    private static readonly string DummyHash = PasswordHasher.Hash(Convert.ToBase64String(RandomNumberGenerator.GetBytes(18)));

    public LicenseGuard? License { get; set; }

    public async Task<(User? user, string? token, Shop? shop, string? error)> LoginAsync(string username, string password)
    {
        var user = await _db.Users.IgnoreQueryFilters().FirstOrDefaultAsync(u => u.Username == username);
        if (user == null) {
            var normalized = username.ToLowerInvariant();
            var matches = await _db.Users.IgnoreQueryFilters().Where(u=>u.Username.ToLower()==normalized).Take(2).ToListAsync();
            if(matches.Count==1) user=matches[0];
        }
        var passwordOk = PasswordHasher.Verify(password, user?.PasswordHash ?? DummyHash);
        if (user == null || !user.Active || !passwordOk)
            return (null, null, null, "اسم المستخدم أو كلمة السر غلط");

        Shop? shop = null;
        if (user.ShopId > 0)
        {
            shop = await _db.Shops.IgnoreQueryFilters().FirstOrDefaultAsync(s => s.Id == user.ShopId);
            if (shop == null) return (null, null, null, "المحل مش موجود");
            if (shop.Status != "active")
                return (null, null, null, "الاشتراك موقوف. كلم صاحب السيستم.");
            // Expiry permits existing accounts to log in and settle outstanding invoices.
        }

        var token = Convert.ToHexString(RandomNumberGenerator.GetBytes(32)).ToLowerInvariant();
        _db.AuthTokens.Add(new AuthToken
        {
            Token = TokenHash.Of(token), UserId = user.Id, ExpiresAt = Clock.Now + 60 * 60 * 14,
            CreatedAt = Clock.Now, Label = ClientLabel
        });

        var stale = await _db.AuthTokens.Where(t => t.ExpiresAt < Clock.Now).ToListAsync();
        if (stale.Count > 0) _db.AuthTokens.RemoveRange(stale);
        await _db.SaveChangesAsync();
        return (user, token, shop, null);
    }

    public async Task LogoutAsync(string tokenHash)
    {
        var t = await _db.AuthTokens.FirstOrDefaultAsync(x => x.Token == tokenHash);
        if (t != null) { _db.AuthTokens.Remove(t); await _db.SaveChangesAsync(); }
    }
}

public class AuthMiddleware
{
    // Exact matches only: a prefix check would also open e.g. /api/auth/login-anything.
    private static readonly HashSet<string> OpenRoutes = new(StringComparer.OrdinalIgnoreCase)
    {
        "/api/health", "/api/app/version", "/api/auth/login", "/api/auth/shop", "/api/auth/register/owner", "/api/auth/register/staff",
        "/api/license/check", "/api/license/activate", "/api/license/redeem", "/api/license/public-key",
        "/api/license/machine-activate", "/api/license/machine-refresh", "/api/license/local/activate", "/api/license/status"
    };
    private static bool CanSettleAfterExpiry(string path)
    {
        var parts=path.TrimEnd('/').Split('/',StringSplitOptions.RemoveEmptyEntries);
        if(path=="/api/router/finish" || path=="/api/auth/logout" || path=="/api/shifts/open") return true;
        if(parts.Length==4 && int.TryParse(parts[2],out _) &&
            (parts[1]=="sessions" && parts[3] is ("close" or "pause") ||
             parts[1]=="shifts" && parts[3]=="close" ||
             parts[1]=="relay" && parts[3]=="poll")) return true;
        // Existing pending cafe orders may be resolved before closing a session.
        return parts.Length==5 && parts[1]=="cafe" && parts[2]=="orders" && int.TryParse(parts[3],out _) && parts[4]=="decision";
    }
    private readonly RequestDelegate _next;
    public AuthMiddleware(RequestDelegate next) => _next = next;

    public async Task InvokeAsync(HttpContext ctx, AppDb db, LicenseGuard license)
    {
        var path = ctx.Request.Path.Value ?? "";
        var isApi = path.StartsWith("/api", StringComparison.OrdinalIgnoreCase);
        var cafeGuest = path.Equals("/api/cafe/guest", StringComparison.Ordinal) && HttpMethods.IsPost(ctx.Request.Method);
        var open = cafeGuest || OpenRoutes.Contains(path.TrimEnd('/'));

        var segments = path.Split('/', StringSplitOptions.RemoveEmptyEntries);
        var labSimulatorCall = Environment.GetEnvironmentVariable("CYBERCAFE_SIMULATOR_CHANNEL") == "1" &&
            HttpMethods.IsPost(ctx.Request.Method) && segments.Length is 5 or 7 &&
            path.StartsWith("/api/lab/consoles/", StringComparison.Ordinal) && Guid.TryParse(segments[3], out _) &&
            (segments.Length == 5 && segments[4] == "poll" || segments.Length == 7 && segments[4] == "commands" &&
             Guid.TryParse(segments[5], out _) && segments[6] == "ack");
        if (!isApi || open || labSimulatorCall) { await _next(ctx); return; }

        string? token = null;
        var header = ctx.Request.Headers.Authorization.ToString();
        if (header.StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase)) token = header[7..].Trim();
        if (string.IsNullOrEmpty(token)) token = ctx.Request.Headers["X-Auth-Token"].ToString();

        if (string.IsNullOrEmpty(token))
        {
            ctx.Response.StatusCode = 401;
            await ctx.Response.WriteAsJsonAsync(new { error = "لازم تسجل دخول الأول" });
            return;
        }

        if (token.Length > 256)
        {
            ctx.Response.StatusCode = 401;
            await ctx.Response.WriteAsJsonAsync(new { error = "انتهت الجلسة، سجل دخول تاني" });
            return;
        }
        var tokenHash = TokenHash.Of(token);
        var row = await db.AuthTokens.FirstOrDefaultAsync(t => t.Token == tokenHash);
        if (row == null || row.ExpiresAt < Clock.Now)
        {
            ctx.Response.StatusCode = 401;
            await ctx.Response.WriteAsJsonAsync(new { error = "انتهت الجلسة، سجل دخول تاني" });
            return;
        }

        var user = await db.Users.IgnoreQueryFilters().FirstOrDefaultAsync(u => u.Id == row.UserId);
        if (user == null || !user.Active)
        {
            ctx.Response.StatusCode = 401;
            await ctx.Response.WriteAsJsonAsync(new { error = "الحساب متوقف" });
            return;
        }

        if (user.ShopId > 0)
        {
            var shop = await db.Shops.IgnoreQueryFilters().FirstOrDefaultAsync(s => s.Id == user.ShopId);
            // Licensed shop servers stay usable after expiry (read-only): the LicenseGuard blocks new sessions instead.
            if (shop == null || shop.Status != "active")
            {
                ctx.Response.StatusCode = 403;
                await ctx.Response.WriteAsJsonAsync(new { error = "الاشتراك متوقف أو خلص" });
                return;
            }
            ctx.Items["shop"] = shop;
            var expired = license.Enforced ? !license.Current().CanStartSessions
                : shop.ExpiresAt > 0 && shop.ExpiresAt + LicenseRules.GraceDays*86400L < Clock.Now;
            if(expired && !HttpMethods.IsGet(ctx.Request.Method) && !HttpMethods.IsHead(ctx.Request.Method)
                && !CanSettleAfterExpiry(path))
            {
                ctx.Response.StatusCode=402;
                await ctx.Response.WriteAsJsonAsync(new {error="الاشتراك خلص؛ تقدر تحصّل الجلسات المفتوحة وتسوّي الوردية، لكن لا تبدأ شغل جديد",code="license"});
                return;
            }
        }

        db.TenantId = user.ShopId;
        ctx.Items["user"] = user;
        ctx.Items["token"] = tokenHash;
        await _next(ctx);
    }
}

public static class UserContext
{
    public static User Current(this HttpContext ctx) => (User)ctx.Items["user"]!;
    public static Shop? CurrentShop(this HttpContext ctx) => ctx.Items["shop"] as Shop;
    public static bool IsOwner(this HttpContext ctx) => ctx.Current().Role == "owner";
    public static bool IsPlatform(this HttpContext ctx) => ctx.Current().Role == "platform";

    public static bool Can(this HttpContext ctx, string permission)
    {
        var user = ctx.Current();
        if (user.Role is "owner" or "platform") return true;
        return Perms.Parse(user.Permissions).Contains(permission);
    }
}
