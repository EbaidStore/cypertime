using System.Collections.Concurrent;
using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api.Api;

public static class AuthApi
{
    // A few wrong passwords in a row lock that username out for a while, so the
    // platform login cannot be guessed from the internet.
    private const int MaxFailures = 6;   // per username; per IP counts double, so 3 IPs x 6 = lock
    private static readonly TimeSpan Window = TimeSpan.FromMinutes(10);
    private static readonly TimeSpan LockFor = TimeSpan.FromMinutes(5);
    private static readonly ConcurrentDictionary<string, (int Count, DateTimeOffset First, DateTimeOffset? Until)> Attempts = new();

    private static bool LockedOut(string key, out int secondsLeft)
    {
        secondsLeft = 0;
        if (!Attempts.TryGetValue(key, out var row)) return false;
        if (row.Until is DateTimeOffset until && until > DateTimeOffset.UtcNow)
        {
            secondsLeft = (int)Math.Ceiling((until - DateTimeOffset.UtcNow).TotalSeconds);
            return true;
        }
        return false;
    }

    private static void NoteFailure(string key)
    {
        var now = DateTimeOffset.UtcNow;
        Attempts.AddOrUpdate(key, _ => (1, now, null), (_, old) =>
        {
            if (now - old.First > Window) return (1, now, null);
            var count = old.Count + 1;
            return (count, old.First, count >= MaxFailures ? now + LockFor : old.Until);
        });
    }

    private static void NoteSuccess(string key) => Attempts.TryRemove(key, out _);

    private static string ShortLabel(string ua)
    {
        var u = ua.ToLowerInvariant();
        string os = u.Contains("android") ? "أندرويد" : u.Contains("iphone") ? "آيفون" : u.Contains("windows") ? "ويندوز" : u.Contains("mac") ? "ماك" : "جهاز";
        string app = u.Contains("chrome") ? "كروم" : u.Contains("safari") ? "سفاري" : u.Contains("firefox") ? "فايرفوكس" : "";
        return string.IsNullOrEmpty(app) ? os : $"{os} · {app}";
    }

    private const string CodeAlphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
    private static string NewShopCode()
    {
        var bytes = System.Security.Cryptography.RandomNumberGenerator.GetBytes(6);
        return new string(bytes.Select(b => CodeAlphabet[b % CodeAlphabet.Length]).ToArray());
    }

    // Call holding the transaction and the shared shop registration lock.
    internal static async Task<string> AvailableShopCodeAsync(AppDb db)
    {
        string code;
        do { code = NewShopCode(); }
        while (await db.Settings.IgnoreQueryFilters().AnyAsync(s => s.Key == "shopCode" && s.Value == code));
        return code;
    }

    public const string StaffJoinRevision = "rc5-staff-join-v2";

    // A staff registration must create both the account and its first login token, or neither.
    // A retry after a lost response may sign in only the same active cashier, in the same shop,
    // with the original password. Never change an existing account's password or permissions.
    public static async Task<IResult> RegisterStaffAsync(RegisterStaffReq req, AppDb db, AuthService auth, HttpContext ctx)
    {
        IResult Fail(string code, string message, int status)
        {
            FileLog.Warn($"staff join: {code}; trace={ctx.TraceIdentifier}");
            return Results.Json(new { error = message, code, traceId = ctx.TraceIdentifier }, statusCode: status);
        }

        var c = (req.Code ?? "").Trim().ToUpperInvariant();
        if (c.Length < 4 || c.Length > 64)
            return Fail("invalid_shop_code", "اكتب كود المحل الصحيح", 400);
        var username = (req.Username ?? "").Trim().ToLowerInvariant();
        if (username.Length == 0)
            return Fail("missing_username", "اكتب اسم المستخدم", 400);
        if (username.Length > 64)
            return Fail("invalid_username", "اسم المستخدم طويل جدًا", 400);
        if (string.IsNullOrWhiteSpace(req.Password) || req.Password.Length > 128)
            return Fail("invalid_password", "اكتب كلمة السر الصحيحة", 400);

        var ipKey = "ip:" + (ctx.Connection.RemoteIpAddress?.ToString() ?? "?");
        if (LockedOut(username, out var wait) || LockedOut(ipKey, out wait))
            return Fail("rate_limited", $"محاولات دخول كتير غلط. جرب تاني بعد {Math.Max(1, (wait + 59) / 60)} دقيقة.", 429);

        try
        {
            await using var tx = await db.Database.BeginTransactionAsync();

            // Check the shop first, before disclosing if a username has already been used.
            var codes = await db.Settings.IgnoreQueryFilters()
                .Where(s => s.Key == "shopCode" && s.Value == c)
                .Select(s => s.ShopId).Take(2).ToListAsync();
            if (codes.Count != 1 || codes[0] <= 0)
                return Fail("shop_code_not_found", "كود المحل غير صحيح. اطلب الكود الحالي من صاحب المحل.", 404);
            var shop = await db.Shops.IgnoreQueryFilters().FirstOrDefaultAsync(s => s.Id == codes[0]);
            if (shop == null)
                return Fail("shop_code_not_found", "كود المحل غير صحيح. اطلب الكود الحالي من صاحب المحل.", 404);
            if (shop.Status != "active")
                return Fail("shop_inactive", "المحل موقوف، كلم صاحب السيستم", 403);
            if (shop.ExpiresAt > 0 && shop.ExpiresAt < Clock.Now && auth.License?.Enforced != true)
                return Fail("shop_expired", "اشتراك المحل انتهى. كلم صاحب المحل للتجديد.", 403);

            // Login is global by username, so keep global uniqueness across all shops.
            var matches = await db.Users.IgnoreQueryFilters()
                .Where(u => u.Username.ToLower() == username).Take(2).ToListAsync();
            User account;
            var reused = matches.Count != 0;
            if (reused)
            {
                if (matches.Count != 1 || matches[0].ShopId != shop.Id ||
                    matches[0].Role != "cashier" || !matches[0].Active)
                    return Fail("username_unavailable", "اسم المستخدم غير متاح للتسجيل. اختار اسم مختلف.", 409);
                account = matches[0];
            }
            else
            {
                if (PasswordPolicy.Check(req.Password, username) is string weak)
                    return Fail("weak_password", weak, 400);
                account = new User
                {
                    ShopId = shop.Id,
                    Username = username,
                    FullName = string.IsNullOrWhiteSpace(req.FullName) ? username : req.FullName.Trim(),
                    Role = "cashier",
                    Permissions = Perms.Join(Perms.StaffDefault),
                    PasswordHash = PasswordHasher.Hash(req.Password!),
                    CreatedAt = Clock.Now
                };
                db.Users.Add(account);
                await db.SaveChangesAsync();
            }

            var ua = ctx.Request.Headers.UserAgent.ToString();
            auth.ClientLabel = string.IsNullOrWhiteSpace(ua) ? null : ShortLabel(ua);
            // AuthService is scoped and uses the same AppDb/transaction.
            var (user, token, signedInShop, loginError) = await auth.LoginAsync(account.Username, req.Password!);
            if (user == null || string.IsNullOrEmpty(token) || signedInShop?.Id != shop.Id ||
                user.Id != account.Id || user.Role != "cashier")
            {
                if (reused && user == null)
                {
                    NoteFailure(username); NoteFailure(ipKey); NoteFailure(ipKey);
                    return Fail("staff_credentials_rejected",
                        "تعذر الدخول بالحساب المسجل. اتأكد من كلمة السر أو كلم صاحب المحل.", 401);
                }
                return Fail("staff_login_failed", loginError ?? "تعذر إتمام التسجيل. جرب نفس البيانات مرة تانية.", 503);
            }

            // Build the response before committing, so DTO construction cannot leave a partial registration.
            var result = Results.Json(new { token, user = Dto.User(user), shop = Dto.Shop(signedInShop!), reused });
            await tx.CommitAsync();
            NoteSuccess(username);
            FileLog.Info($"staff join: {(reused ? "existing_login" : "created")}; trace={ctx.TraceIdentifier}");
            return result;
        }
        catch (DbUpdateException ex) when (
            ex.InnerException is Microsoft.Data.Sqlite.SqliteException { SqliteExtendedErrorCode: 2067 or 1555 } ||
            ex.InnerException is Npgsql.PostgresException { SqlState: "23505" })
        {
            // Concurrent requests can race at the unique index. A subsequent retry can safely sign in.
            return Fail("registration_conflict", "حصل تعارض أثناء حفظ الحساب. جرب نفس البيانات مرة تانية.", 409);
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            // Do not write the password, join code, token, username or SQL parameter values to logs.
            FileLog.Error($"staff join: storage_error; type={ex.GetType().Name}; trace={ctx.TraceIdentifier}");
            return Fail("staff_storage_error", $"تعذر إتمام التسجيل على السيرفر. رقم المتابعة: {ctx.TraceIdentifier}", 503);
        }
    }

    public static void Map(WebApplication app)
    {
        app.MapPost("/api/auth/login", async (LoginReq req, AuthService auth, HttpContext ctx) =>
        {
            if (string.IsNullOrWhiteSpace(req.Username) || string.IsNullOrWhiteSpace(req.Password))
                return Results.Json(new { error = "اكتب اسم المستخدم وكلمة السر" }, statusCode: 400);

            var key = req.Username.Trim().ToLowerInvariant();
            var ipKey = "ip:" + (ctx.Connection.RemoteIpAddress?.ToString() ?? "?");
            if (LockedOut(key, out var wait) || LockedOut(ipKey, out wait))
                return Results.Json(new { error = $"محاولات دخول كتير غلط. جرب تاني بعد {Math.Max(1, wait / 60)} دقيقة." }, statusCode: 429);

            var ua = ctx.Request.Headers.UserAgent.ToString();
            auth.ClientLabel = string.IsNullOrWhiteSpace(ua) ? null : ShortLabel(ua);
            var (user, token, shop, error) = await auth.LoginAsync(req.Username.Trim(), req.Password);
            if (user == null)
            {
                NoteFailure(key); NoteFailure(ipKey); NoteFailure(ipKey);
                return Results.Json(new { error }, statusCode: 401);
            }
            NoteSuccess(key);
            return Results.Json(new { token, user = Dto.User(user), shop = shop == null ? null : Dto.Shop(shop) });
        });

        app.MapGet("/api/auth/shop", async (string? code, AppDb db) =>
        {
            var c = (code ?? "").Trim().ToUpperInvariant();
            if (c.Length < 4) return Results.Json(new { error = "الكود قصير" }, statusCode: 400);
            var setting = await db.Settings.IgnoreQueryFilters()
                .FirstOrDefaultAsync(s => s.Key == "shopCode" && s.Value == c);
            if (setting == null) return Results.Json(new { error = "مفيش محل بالكود ده" }, statusCode: 404);
            var shop = await db.Shops.IgnoreQueryFilters().FirstOrDefaultAsync(s => s.Id == setting.ShopId);
            if (shop == null) return Results.Json(new { error = "مفيش محل بالكود ده" }, statusCode: 404);
            return Results.Json(new { name = shop.Name, code = c });
        });

        app.MapPost("/api/auth/register/owner", async (RegisterOwnerReq req, AppDb db, AuthService auth) =>
        {
            if (string.IsNullOrWhiteSpace(req.ShopName)) return Results.Json(new { error = "اكتب اسم المحل" }, statusCode: 400);
            if (string.IsNullOrWhiteSpace(req.Username)) return Results.Json(new { error = "اكتب اسم المستخدم" }, statusCode: 400);
            var username = req.Username!.Trim();
            if (username.Length > 64) return Results.Json(new { error = "اسم المستخدم طويل جدًا" }, statusCode: 400);
            if (PasswordPolicy.Check(req.Password, username) is string weak) return Results.Json(new { error = weak }, statusCode: 400);
<<<<<<< Updated upstream
            if (await db.Users.IgnoreQueryFilters().AnyAsync(u => u.Username == username))
=======
            await using var tx=await db.Database.BeginTransactionAsync();
            await LicenseTransactions.LockAsync(db);
            if (await db.Users.IgnoreQueryFilters().AnyAsync(u => u.Username.ToLower() == username))
>>>>>>> Stashed changes
                return Results.Json(new { error = "اسم المستخدم موجود بالفعل" }, statusCode: 409);
            if(auth.License?.Enforced==true && await db.Shops.IgnoreQueryFilters().AnyAsync(x=>x.Status!="archived"))
                return Results.Json(new {error="السيرفر المحلي مخصص لمحل واحد؛ سجل دخول المحل الموجود"},statusCode:409);
            var shop = new Shop
            {
                Name = req.ShopName!.Trim(),
                OwnerName = string.IsNullOrWhiteSpace(req.OwnerName) ? username : req.OwnerName!.Trim(),
                Phone = req.Phone,
                Plan = "trial",
                Status = "active",
                ExpiresAt = Clock.Now + 14 * 86400,
                CreatedAt = Clock.Now,
                DeviceLimit = Plans.DeviceLimitFor("trial"),
                LicenseKey = PlatformApi.NewKey()
            };
            db.Shops.Add(shop);
            await db.SaveChangesAsync();

            var code = await AvailableShopCodeAsync(db);

            foreach (var (k, v) in new (string, string)[]
            {
                ("shopName", shop.Name), ("defaultMinutes", "60"), ("powerAction", "none"),
                ("hourlyRate", "2500"), ("leaseSeconds", "300"), ("shopCode", code),
                ("address", req.Address?.Trim() ?? "")
            })
                db.Settings.Add(new Setting { ShopId = shop.Id, Key = k, Value = v });

            db.Users.Add(new User
            {
                ShopId = shop.Id,
                Username = username,
                FullName = string.IsNullOrWhiteSpace(req.OwnerName) ? username : req.OwnerName!.Trim(),
                Role = "owner",
                Permissions = Perms.Join(Perms.All),
                PasswordHash = PasswordHasher.Hash(req.Password!),
                CreatedAt = Clock.Now
            });
            await db.SaveChangesAsync();

            var (user, token, s2, error) = await auth.LoginAsync(username, req.Password!);
            if (user == null) return Results.Json(new { error }, statusCode: 500);
            await tx.CommitAsync();
            return Results.Json(new { token, user = Dto.User(user), shop = s2 == null ? null : Dto.Shop(s2), shopCode = code });
        });

<<<<<<< Updated upstream
        app.MapPost("/api/auth/register/staff", async (RegisterStaffReq req, AppDb db, AuthService auth) =>
        {
            var c = (req.Code ?? "").Trim().ToUpperInvariant();
            if (c.Length < 4) return Results.Json(new { error = "اكتب كود المحل" }, statusCode: 400);
            if (string.IsNullOrWhiteSpace(req.Username)) return Results.Json(new { error = "اكتب اسم المستخدم" }, statusCode: 400);
            var username = req.Username!.Trim();
            if (username.Length > 64) return Results.Json(new { error = "اسم المستخدم طويل جدًا" }, statusCode: 400);
            if (PasswordPolicy.Check(req.Password, username) is string weak) return Results.Json(new { error = weak }, statusCode: 400);
            if (await db.Users.IgnoreQueryFilters().AnyAsync(u => u.Username == username))
                return Results.Json(new { error = "اسم المستخدم موجود بالفعل" }, statusCode: 409);

            var setting = await db.Settings.IgnoreQueryFilters().FirstOrDefaultAsync(s => s.Key == "shopCode" && s.Value == c);
            if (setting == null) return Results.Json(new { error = "مفيش محل بالكود ده" }, statusCode: 404);
            var shop = await db.Shops.IgnoreQueryFilters().FirstOrDefaultAsync(s => s.Id == setting.ShopId);
            if (shop == null) return Results.Json(new { error = "مفيش محل بالكود ده" }, statusCode: 404);
            if (shop.Status != "active") return Results.Json(new { error = "المحل موقوف، كلم صاحب السيستم" }, statusCode: 403);

            db.Users.Add(new User
            {
                ShopId = shop.Id,
                Username = username,
                FullName = string.IsNullOrWhiteSpace(req.FullName) ? username : req.FullName!.Trim(),
                Role = "cashier",
                Permissions = Perms.Join(Perms.StaffDefault),
                PasswordHash = PasswordHasher.Hash(req.Password!),
                CreatedAt = Clock.Now
            });
            await db.SaveChangesAsync();

            var (user, token, s2, error) = await auth.LoginAsync(username, req.Password!);
            if (user == null) return Results.Json(new { error }, statusCode: 500);
            return Results.Json(new { token, user = Dto.User(user), shop = s2 == null ? null : Dto.Shop(s2) });
        });
=======
        app.MapPost("/api/auth/register/staff", (RegisterStaffReq req, AppDb db, AuthService auth, HttpContext ctx)
            => RegisterStaffAsync(req, db, auth, ctx));
>>>>>>> Stashed changes

        app.MapGet("/api/auth/devices", async (HttpContext ctx, AppDb db) =>
        {
            var me = ctx.Current();
            if (me.Role is not ("owner" or "platform")) return Results.Json(new { error = "لصاحب المحل بس" }, statusCode: 403);
            var tokens = await db.AuthTokens.IgnoreQueryFilters().Where(t => t.ExpiresAt > Clock.Now).ToListAsync();
            var users = await db.Users.IgnoreQueryFilters().Where(u => u.ShopId == me.ShopId).ToListAsync();
            var byId = users.ToDictionary(u => u.Id, u => u.FullName);
            var current = ctx.Items["token"] as string;
            return Results.Json(tokens.Where(t => byId.ContainsKey(t.UserId)).Select(t => new
            {
                id = t.Id,
                user = byId[t.UserId],
                label = t.Label ?? "جهاز غير معروف",
                since = Clock.Iso(t.CreatedAt == 0 ? t.ExpiresAt - 14 * 3600 : t.CreatedAt),
                current = t.Token == current
            }).OrderByDescending(x => x.since));
        });

        app.MapPost("/api/auth/devices/{id:int}/revoke", async (int id, HttpContext ctx, AppDb db) =>
        {
            var me = ctx.Current();
            if (me.Role is not ("owner" or "platform")) return Results.Json(new { error = "لصاحب المحل بس" }, statusCode: 403);
            var t = await db.AuthTokens.IgnoreQueryFilters().FirstOrDefaultAsync(x => x.Id == id);
            if (t == null) return Results.Json(new { error = "الجهاز مش موجود" }, statusCode: 404);
            var u = await db.Users.IgnoreQueryFilters().FirstOrDefaultAsync(x => x.Id == t.UserId);
            if (u == null || u.ShopId != me.ShopId) return Results.Json(new { error = "الجهاز ده مش في محلك" }, statusCode: 403);
            db.AuthTokens.Remove(t);
            await db.SaveChangesAsync();
            return Results.Json(new { ok = true });
        });

        app.MapPost("/api/auth/logout", async (HttpContext ctx, AuthService auth) =>
        {
            if (ctx.Items["token"] is string token) await auth.LogoutAsync(token);
            return Results.Json(new { ok = true });
        });

        app.MapGet("/api/shop/code", async (HttpContext ctx, AppDb db) =>
        {
            if (!ctx.IsOwner()) return Forbid();
            var code = await db.Settings.Where(s => s.Key == "shopCode").Select(s => s.Value).FirstOrDefaultAsync();
            return Results.Json(new { code });
        });

        app.MapPost("/api/shop/code/regenerate", async (HttpContext ctx, AppDb db) =>
        {
            if (!ctx.IsOwner()) return Forbid();
            await using var tx = await db.Database.BeginTransactionAsync();
            await LicenseTransactions.LockAsync(db);
            var code = await AvailableShopCodeAsync(db);

            var row = await db.Settings.FirstOrDefaultAsync(s => s.Key == "shopCode");
            if (row == null) db.Settings.Add(new Setting { ShopId = ctx.CurrentShop()!.Id, Key = "shopCode", Value = code });
            else row.Value = code;
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(new { code });
        });

        app.MapGet("/api/auth/me", (HttpContext ctx) =>
        {
            var shop = ctx.CurrentShop();
            return Results.Json(new { user = Dto.User(ctx.Current()), shop = shop == null ? null : Dto.Shop(shop) });
        });

        app.MapGet("/api/users", async (HttpContext ctx, AppDb db) =>
        {
            if (!ctx.Can(Perms.Staff)) return Forbid();
            var users = await db.Users.Where(u => u.Role != "platform").OrderBy(u => u.Id).ToListAsync();
            return Results.Json(users.Select(Dto.User));
        });

        app.MapPost("/api/users", async (UserReq req, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.Can(Perms.Staff)) return Forbid();
            if (string.IsNullOrWhiteSpace(req.Username) || string.IsNullOrWhiteSpace(req.Password))
                return Results.Json(new { error = "اسم المستخدم وكلمة السر مطلوبين" }, statusCode: 400);
            var username = req.Username.Trim();
            if (PasswordPolicy.Check(req.Password, username) is string weak)
                return Results.Json(new { error = weak }, statusCode: 400);
            // Only an owner may create another owner or grant permissions; staff managers cannot escalate.
            if (req.Role == "owner" && !ctx.IsOwner()) return Forbid();
            if (!ctx.IsOwner() && req.Permissions != null && req.Permissions.Any(p => !ctx.Can(p))) return Forbid();
            if (await db.Users.AnyAsync(u => u.Username == username))
                return Results.Json(new { error = "اسم المستخدم موجود بالفعل" }, statusCode: 409);

            var user = new User
            {
                Username = username,
                FullName = string.IsNullOrWhiteSpace(req.FullName) ? username : req.FullName!.Trim(),
                Role = req.Role == "owner" ? "owner" : "cashier",
                Permissions = Perms.Join(req.Permissions ?? (req.Role == "owner" ? Perms.All : Perms.CashierDefault)),
                PasswordHash = PasswordHasher.Hash(req.Password),
                CreatedAt = Clock.Now
            };
            db.Users.Add(user);
            await db.SaveChangesAsync();
            return Results.Json(Dto.User(user));
        });

        app.MapPut("/api/users/{id:int}", async (int id, UserReq req, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.Can(Perms.Staff)) return Forbid();
            var user = await db.Users.FirstOrDefaultAsync(u => u.Id == id && u.Role != "platform");
            if (user == null) return Results.Json(new { error = "المستخدم مش موجود" }, statusCode: 404);
            var me = ctx.Current();
            if (!ctx.IsOwner() && (user.Role == "owner" || req.Role == "owner" ||
                (req.Permissions != null && req.Permissions.Any(p => !ctx.Can(p))))) return Forbid();
            if (user.Id == me.Id && (req.Active == false || (req.Role != null && req.Role != user.Role)))
                return Results.Json(new { error = "مينفعش توقف حسابك أو تغيّر دورك بنفسك" }, statusCode: 409);
            if (user.Role == "owner" && (req.Active == false || req.Role == "cashier") &&
                !await db.Users.AnyAsync(u => u.Id != user.Id && u.Role == "owner" && u.Active))
                return Results.Json(new { error = "لازم يفضل مالك واحد شغال على الأقل" }, statusCode: 409);

            if (!string.IsNullOrWhiteSpace(req.FullName)) user.FullName = req.FullName!.Trim();
            if (req.Permissions != null) user.Permissions = Perms.Join(req.Permissions);
            if (req.Role is "owner" or "cashier") user.Role = req.Role;
            if (req.Active is bool active) user.Active = active;
            if (!string.IsNullOrWhiteSpace(req.Password))
            {
                if (PasswordPolicy.Check(req.Password, user.Username) is string weak) return Results.Json(new { error = weak }, statusCode: 400);
                user.PasswordHash = PasswordHasher.Hash(req.Password);
                // A password change signs the user out everywhere else.
                var current = ctx.Items["token"] as string;
                db.AuthTokens.RemoveRange(await db.AuthTokens.IgnoreQueryFilters().Where(t => t.UserId == user.Id && t.Token != current).ToListAsync());
            }
            await db.SaveChangesAsync();
            return Results.Json(Dto.User(user));
        });
    }

    private static IResult Forbid() => Results.Json(new { error = "الحاجة دي للمالك بس" }, statusCode: 403);
}
