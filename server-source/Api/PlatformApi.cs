using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api.Api;

public record ShopReq(string? Name, string? OwnerName, string? Phone, string? Plan, int? Months,
    string? Username, string? Password, string? Billing, decimal? Price, int? DeviceLimit, string? Notes);
public record EditShopReq(string? Name, string? OwnerName, string? Phone, string? Plan, string? Billing,
    int? DeviceLimit, string? Notes);
public record StatusReq(string? Status);
public record ExtendShopReq(int? Months, string? Plan, string? Billing, decimal? Price, string? Note);
public record ExpiryReq(string? Date);
public record OwnerPasswordReq(string? Password);
public record CodeReq(int? ShopId, string? Plan, string? Tier, decimal? Price, string? Note, int? ValidDays, bool? Paid = null);
public record CodeRefundReq(bool? Refunded);
public record PasswordReq(string? CurrentPassword, string? NewPassword);
public record RedeemReq(string? Code);

public static class PlatformApi
{
    public static void Map(WebApplication app)
    {
        var g = app.MapGroup("/api/platform");

        g.MapGet("/plans", (HttpContext ctx) =>
        {
            if (!ctx.IsPlatform()) return Forbid();
            return Results.Json(Plans.All.Select(Plans.Dto));
        });

        g.MapGet("/summary", async (HttpContext ctx, AppDb db) =>
        {
            if (!ctx.IsPlatform()) return Forbid();
            var now = Clock.Now;
            var local = ShopClock.Local(now);
            var monthStart = ShopClock.StartOfDay(local.ToString("yyyy-MM-01",System.Globalization.CultureInfo.InvariantCulture));
            var dayStart = ShopClock.StartOfDay(ShopClock.Day(now));

            var shops = await db.Shops.IgnoreQueryFilters().ToListAsync();
            var live = shops.Where(s => s.Status != "archived").ToList();
            var invoices = await db.Invoices.IgnoreQueryFilters().ToListAsync();
            var payments = await db.SubscriptionPayments.Where(p => p.RefundedAt == null).ToListAsync();
            var codes = await db.ActivationCodes.ToListAsync();
            var devices = await db.Devices.IgnoreQueryFilters().CountAsync(d => d.Active);
            var users = await db.Users.IgnoreQueryFilters().CountAsync(u => u.Role != "platform");

            return Results.Json(new
            {
                shops = live.Count,
                // "شغال" counts only healthy subscriptions; the ones inside the 14-day
                // window are counted in expiringSoon so the tiles add up to the total.
                active = live.Count(s => s.Status == "active" && s.ExpiresAt > now + 14 * 86400),
                suspended = live.Count(s => s.Status == "suspended"),
                expired = live.Count(s => s.Status == "active" && s.ExpiresAt > 0 && s.ExpiresAt <= now),
                expiringSoon = live.Count(s => s.Status == "active" && s.ExpiresAt > now && s.ExpiresAt <= now + 14 * 86400),
                archived = shops.Count(s => s.Status == "archived"),
                trial = live.Count(s => s.Plan == "trial"),
                devices,
                users,
                invoices = invoices.Count,
                tenantRevenue = Money.Egp(invoices.Sum(i => (long)i.Total)),
                subscriptionMonth = Money.Egp(payments.Where(p => p.CreatedAt >= monthStart).Sum(p => (long)p.Amount)),
                subscriptionToday = Money.Egp(payments.Where(p => p.CreatedAt >= dayStart).Sum(p => (long)p.Amount)),
                subscriptionTotal = Money.Egp(payments.Sum(p => (long)p.Amount)),
                salesMonth = payments.Count(p => p.CreatedAt >= monthStart),
                codesUnused = codes.Count(c => c.UsedAt == null && c.RevokedAt == null && (c.ValidUntil == null || c.ValidUntil > now)),
                codesUsed = codes.Count(c => c.UsedAt != null),
                month = local.ToString("yyyy-MM")
            });
        });

        g.MapGet("/shops", async (HttpContext ctx, AppDb db) =>
        {
            if (!ctx.IsPlatform()) return Forbid();
            var now = Clock.Now;
            var shops = await db.Shops.IgnoreQueryFilters().OrderBy(s => s.Id).ToListAsync();
            var devices = await db.Devices.IgnoreQueryFilters().Where(d => d.Active).GroupBy(d => d.ShopId)
                .Select(x => new { x.Key, Count = x.Count() }).ToListAsync();
            var staff = await db.Users.IgnoreQueryFilters().Where(u => u.Role != "platform").GroupBy(u => u.ShopId)
                .Select(x => new { x.Key, Count = x.Count() }).ToListAsync();
            var invoices = await db.Invoices.IgnoreQueryFilters().ToListAsync();
            var owners = await db.Users.IgnoreQueryFilters().Where(u => u.Role == "owner")
                .Select(u => new { u.ShopId, u.Username, u.Active }).ToListAsync();
            var payments = await db.SubscriptionPayments.Where(p => p.RefundedAt == null).ToListAsync();
            var addresses = await db.Settings.IgnoreQueryFilters().Where(x => x.Key == "address")
                .Select(x => new { x.ShopId, x.Value }).ToListAsync();

            return Results.Json(shops.Select(s =>
            {
                var owner = owners.FirstOrDefault(o => o.ShopId == s.Id);
                var shopPayments = payments.Where(p => p.ShopId == s.Id).ToList();
                var last = shopPayments.OrderByDescending(p => p.CreatedAt).FirstOrDefault();
                return new
                {
                    s.Id, s.Name, s.OwnerName, s.Phone, s.Plan, s.Billing, s.Status, s.LicenseKey, s.DeviceLimit,
                    address = addresses.FirstOrDefault(a => a.ShopId == s.Id)?.Value,
                    notes = s.Notes,
                    archived = s.Status == "archived",
                    expiresAt = Clock.Iso(s.ExpiresAt),
                    createdAt = Clock.Iso(s.CreatedAt),
                    expired = s.ExpiresAt > 0 && s.ExpiresAt < now,
                    daysLeft = s.ExpiresAt == 0 ? (int?)null : (int)Math.Ceiling((s.ExpiresAt - now) / 86400.0),
                    devices = devices.FirstOrDefault(x => x.Key == s.Id)?.Count ?? 0,
                    staff = staff.FirstOrDefault(x => x.Key == s.Id)?.Count ?? 0,
                    invoices = invoices.Count(i => i.ShopId == s.Id),
                    revenue = Money.Egp(invoices.Where(i => i.ShopId == s.Id).Sum(i => (long)i.Total)),
                    ownerUsername = owner?.Username,
                    ownerActive = owner?.Active ?? false,
                    paidTotal = Money.Egp(shopPayments.Sum(p => (long)p.Amount)),
                    lastPaymentAt = Clock.Iso(last?.CreatedAt)
                };
            }));
        });

        g.MapPost("/shops", async (ShopReq req, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.IsPlatform()) return Forbid();
            if (string.IsNullOrWhiteSpace(req.Name))
                return Results.Json(new { error = "اسم المحل مطلوب" }, statusCode: 400);
            if (string.IsNullOrWhiteSpace(req.Username) || string.IsNullOrWhiteSpace(req.Password))
                return Results.Json(new { error = "محتاج اسم دخول وكلمة سر لصاحب المحل" }, statusCode: 400);
            var username = req.Username.Trim().ToLowerInvariant();
            if (username.Length > 64) return CustomerApi.Error("اسم المستخدم طويل جدًا");
            if (PasswordPolicy.Check(req.Password, username) is string weak)
                return Results.Json(new { error = weak }, statusCode: 400);
            await using var tx = await db.Database.BeginTransactionAsync();
            await LicenseTransactions.LockAsync(db);
            if (await db.Users.IgnoreQueryFilters().AnyAsync(u => u.Username.ToLower() == username))
                return Results.Json(new { error = "اسم الدخول مستخدم بالفعل" }, statusCode: 409);

            var now = Clock.Now;
            var tier = Plans.TierOr(req.Plan, "basic");
            var billing = Plans.BillingOr(req.Billing, "monthly");
            var months = Math.Clamp(req.Months ?? 1, 1, 120);
            var days = tier == "trial" ? 14 : Plans.DaysFor(billing) * months;
            if (req.Price is decimal amount && (amount < 0 || amount > 10000000m || decimal.Round(amount,2) != amount))
                return CustomerApi.Error("راجع سعر الاشتراك");
            var price = req.Price is decimal p && p > 0 ? Money.ToPiastres(p) : 0;

            var shop = new Shop
            {
                Name = req.Name!.Trim(),
                OwnerName = string.IsNullOrWhiteSpace(req.OwnerName) ? req.Name!.Trim() : req.OwnerName!.Trim(),
                Phone = req.Phone,
                Plan = tier,
                Billing = billing,
                Status = "active",
                ExpiresAt = now + days * 86400L,
                CreatedAt = now,
                Notes = req.Notes,
                LicenseKey = NewKey(),
                DeviceLimit = Math.Clamp(req.DeviceLimit ?? Plans.DeviceLimitFor(tier), 1, 500)
            };
            db.Shops.Add(shop);
            await db.SaveChangesAsync();

            db.Users.Add(new User
            {
                ShopId = shop.Id,
                Username = username,
                FullName = shop.OwnerName,
                Role = "owner",
                Permissions = Perms.Join(Perms.All),
                PasswordHash = PasswordHasher.Hash(req.Password!),
                CreatedAt = now
            });
            var shopCode = await AuthApi.AvailableShopCodeAsync(db);
            foreach (var (key, value) in new[]
            {
                ("shopCode", shopCode), ("hourlyRate", "2500"), ("leaseSeconds", "300"),
                ("shopName", shop.Name), ("defaultMinutes", "60"), ("powerAction", "none"),
                ("autoLock", "true"), ("closeGame", "true")
            })
                db.Settings.Add(new Setting { ShopId = shop.Id, Key = key, Value = value });

            if (price > 0)
                db.SubscriptionPayments.Add(new SubscriptionPayment
                {
                    ShopId = shop.Id, Kind = "new", Amount = price, Tier = tier, Billing = billing,
                    Days = days, CreatedAt = now, CreatedBy = ctx.Current().Username, Note = "أول اشتراك"
                });

            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(new { ok = true, id = shop.Id, plan = shop.Plan, billing = shop.Billing, deviceLimit = shop.DeviceLimit, expiresAt = Clock.Iso(shop.ExpiresAt) });
        });

        g.MapPut("/shops/{id:int}", async (int id, EditShopReq req, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.IsPlatform()) return Forbid();
            var shop = await db.Shops.IgnoreQueryFilters().FirstOrDefaultAsync(s => s.Id == id);
            if (shop == null) return Results.Json(new { error = "المحل مش موجود" }, statusCode: 404);

            if (!string.IsNullOrWhiteSpace(req.Name)) shop.Name = req.Name!.Trim();
            if (!string.IsNullOrWhiteSpace(req.OwnerName)) shop.OwnerName = req.OwnerName!.Trim();
            if (req.Phone != null) shop.Phone = string.IsNullOrWhiteSpace(req.Phone) ? null : req.Phone.Trim();
            if (req.Notes != null) shop.Notes = string.IsNullOrWhiteSpace(req.Notes) ? null : req.Notes.Trim();

            var used = await db.Devices.IgnoreQueryFilters().CountAsync(d => d.ShopId == id && d.Active);
            if (req.Plan != null)
            {
                var tier = Plans.Find(req.Plan);
                if (tier == null) return Results.Json(new { error = "الخطة مش معروفة" }, statusCode: 400);
                if (used > tier.DeviceLimit)
                    return Results.Json(new { error = $"المحل فيه {used} جهاز والخطة {tier.Name} بتسمح بـ {tier.DeviceLimit}. امسح أجهزة الأول أو خلي الحد اليدوي أعلى." }, statusCode: 409);
                shop.Plan = tier.Id;
                shop.DeviceLimit = tier.DeviceLimit;
            }
            if (req.Billing != null) shop.Billing = Plans.BillingOr(req.Billing, shop.Billing);
            if (req.DeviceLimit is int limit)
            {
                if (limit < 1) return Results.Json(new { error = "الحد الأدنى جهاز واحد" }, statusCode: 400);
                if (limit < used)
                    return Results.Json(new { error = $"المحل فيه {used} جهاز، الحد الجديد {limit} مش هيسمح بيهم" }, statusCode: 409);
                shop.DeviceLimit = Math.Min(limit, 500);
            }
            await db.SaveChangesAsync();
            return Results.Json(new { ok = true, plan = shop.Plan, billing = shop.Billing, deviceLimit = shop.DeviceLimit });
        });

        g.MapPost("/shops/{id:int}/status", async (int id, StatusReq req, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.IsPlatform()) return Forbid();
            var shop = await db.Shops.IgnoreQueryFilters().FirstOrDefaultAsync(s => s.Id == id);
            if (shop == null) return Results.Json(new { error = "المحل مش موجود" }, statusCode: 404);
            if (req.Status == "archived")
            {
                shop.Status = "archived";
                shop.ArchivedAt = Clock.Now;
            }
            else if (req.Status == "active")
            {
                shop.Status = "active";
                shop.ArchivedAt = null;
            }
            else
            {
                shop.Status = "suspended";
            }
            await db.SaveChangesAsync();
            return Results.Json(new { ok = true, status = shop.Status });
        });

        g.MapPost("/shops/{id:int}/extend", async (int id, ExtendShopReq req, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.IsPlatform()) return Forbid();
            await using var tx=await db.Database.BeginTransactionAsync();
            await LicenseTransactions.LockAsync(db);
            var shop = await db.Shops.IgnoreQueryFilters().FirstOrDefaultAsync(s => s.Id == id);
            if (shop == null) return Results.Json(new { error = "المحل مش موجود" }, statusCode: 404);

            var months = Math.Clamp(req.Months ?? 1, 1, 120);
            var billing = Plans.BillingOr(req.Billing, shop.Billing);
            var tier = Plans.Find(req.Plan);
            if (tier != null)
            {
                var used = await db.Devices.IgnoreQueryFilters().CountAsync(d => d.ShopId == id && d.Active);
                if (used > tier.DeviceLimit)
                    return Results.Json(new { error = $"المحل فيه {used} جهاز والخطة {tier.Name} بتسمح بـ {tier.DeviceLimit}." }, statusCode: 409);
                shop.Plan = tier.Id;
                shop.DeviceLimit = tier.DeviceLimit;
            }

            var days = Plans.DaysFor(billing) * months;
            var baseline = Math.Max(shop.ExpiresAt, Clock.Now);
            var before = shop.ExpiresAt;
            shop.ExpiresAt = baseline + days * 86400L;
            shop.Billing = billing;
            shop.Status = "active";
            shop.ArchivedAt = null;

            if (req.Price is decimal amount && (amount < 0 || amount > 10000000m || decimal.Round(amount,2) != amount))
                return CustomerApi.Error("راجع سعر الاشتراك");
            var price = req.Price is decimal p && p > 0 ? Money.ToPiastres(p) : 0;
            if (price > 0)
                db.SubscriptionPayments.Add(new SubscriptionPayment
                {
                    ShopId = shop.Id, Kind = "renewal", Amount = price, Tier = shop.Plan, Billing = billing,
                    Days = days, CreatedAt = Clock.Now, CreatedBy = ctx.Current().Username, Note = req.Note
                });

            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(new
            {
                ok = true, expiresAt = Clock.Iso(shop.ExpiresAt), previousExpiresAt = Clock.Iso(before),
                plan = shop.Plan, billing = shop.Billing, deviceLimit = shop.DeviceLimit, days
            });
        });

        // Read the published app-update manifest (platform admin view, both platforms).
        g.MapGet("/app-releases", async (HttpContext ctx, AppDb db) =>
        {
            if (!ctx.IsPlatform()) return Forbid();
            var rows = await db.Settings.IgnoreQueryFilters()
                .Where(s => s.ShopId == CyberCafe.Api.AppRelease.Scope).ToListAsync();
            object One(string p)
            {
                string Get(string k) => rows.FirstOrDefault(r => r.Key == "app." + p + "." + k)?.Value ?? "";
                int.TryParse(Get("build"), out var build);
                int.TryParse(Get("min"), out var min);
                return new { version = Get("ver"), build, url = Get("url"), notes = Get("notes"), minBuild = min };
            }
            return Results.Json(new { android = One("android"), windows = One("windows") });
        });

        // Publish a new app version so every client is prompted to update.
        g.MapPost("/app-releases", async (AppReleaseReq req, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.IsPlatform()) return Forbid();
            var p = (req.Platform ?? "android").Trim().ToLowerInvariant();
            if (p != "android" && p != "windows")
                return Results.Json(new { error = "النظام لازم يكون android أو windows" }, statusCode: 400);
            if (string.IsNullOrWhiteSpace(req.Version) || req.Build is not int b || b <= 0)
                return Results.Json(new { error = "اكتب رقم النسخة ورقم البناء (build) أكبر من صفر" }, statusCode: 400);
            if (!Uri.TryCreate(req.Url?.Trim(),UriKind.Absolute,out var url) || url.Scheme!="https" || string.IsNullOrWhiteSpace(url.Host) || !string.IsNullOrEmpty(url.UserInfo))
                return Results.Json(new { error = "اكتب رابط تحميل آمن HTTPS" }, statusCode: 400);
            if(req.MinBuild is int min && (min<0 || min>b)) return CustomerApi.Error("الحد الأدنى للبناء لا يمكن أن يتجاوز الإصدار الجديد");

            async Task Set(string key, string val)
            {
                var full = "app." + p + "." + key;
                var row = await db.Settings.IgnoreQueryFilters()
                    .FirstOrDefaultAsync(s => s.ShopId == CyberCafe.Api.AppRelease.Scope && s.Key == full);
                if (row == null) db.Settings.Add(new Setting { ShopId = CyberCafe.Api.AppRelease.Scope, Key = full, Value = val });
                else row.Value = val;
            }
            await Set("ver", req.Version!.Trim());
            await Set("build", b.ToString());
            await Set("url", req.Url!.Trim());
            await Set("notes", (req.Notes ?? "").Trim());
            await Set("min", (req.MinBuild is int m && m > 0 ? m : 0).ToString());
            await db.SaveChangesAsync();
            return Results.Json(new { ok = true, platform = p, version = req.Version!.Trim(), build = b });
        });

        g.MapPost("/shops/{id:int}/expiry", async (int id, ExpiryReq req, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.IsPlatform()) return Forbid();
            var shop = await db.Shops.IgnoreQueryFilters().FirstOrDefaultAsync(s => s.Id == id);
            if (shop == null) return Results.Json(new { error = "المحل مش موجود" }, statusCode: 404);
            if (!DateOnly.TryParseExact(req.Date,"yyyy-MM-dd",System.Globalization.CultureInfo.InvariantCulture,
                    System.Globalization.DateTimeStyles.None,out var date) || date == DateOnly.MaxValue || date == DateOnly.MinValue)
                return Results.Json(new { error = "اكتب التاريخ بالشكل 2026-12-31" }, statusCode: 400);

            var tomorrow = date.AddDays(1).ToString("yyyy-MM-dd",System.Globalization.CultureInfo.InvariantCulture);
            var before = shop.ExpiresAt;
            shop.ExpiresAt = ShopClock.StartOfDay(tomorrow) - 1;
            await db.SaveChangesAsync();
            return Results.Json(new { ok = true, expiresAt = Clock.Iso(shop.ExpiresAt), previousExpiresAt = Clock.Iso(before) });
        });

        g.MapPost("/shops/{id:int}/owner-password", async (int id, OwnerPasswordReq req, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.IsPlatform()) return Forbid();
            var shop = await db.Shops.IgnoreQueryFilters().FirstOrDefaultAsync(s => s.Id == id);
            if (shop == null) return Results.Json(new { error = "المحل مش موجود" }, statusCode: 404);
            var owner = await db.Users.IgnoreQueryFilters().FirstOrDefaultAsync(u => u.ShopId == id && u.Role == "owner");
            if (owner == null) return Results.Json(new { error = "مفيش حساب صاحب محل للمحل ده" }, statusCode: 404);

            var generated = string.IsNullOrWhiteSpace(req.Password);
            var password = generated ? NewPassword() : req.Password!.Trim();
            if (PasswordPolicy.Check(password, owner.Username) is string weak)
                return Results.Json(new { error = weak }, statusCode: 400);

            owner.PasswordHash = PasswordHasher.Hash(password);
            owner.Active = true;
            var tokens = await db.AuthTokens.IgnoreQueryFilters().Where(t => t.UserId == owner.Id).ToListAsync();
            db.AuthTokens.RemoveRange(tokens);
            await db.SaveChangesAsync();
            return Results.Json(new { ok = true, username = owner.Username, password, generated });
        });

        g.MapPost("/password", async (PasswordReq req, HttpContext ctx, AppDb db) =>
        {
            var me = ctx.Current();
            if (me.Role != "platform") return Forbid();
            if (string.IsNullOrWhiteSpace(req.CurrentPassword) || !PasswordHasher.Verify(req.CurrentPassword, me.PasswordHash))
                return Results.Json(new { error = "كلمة السر الحالية غلط" }, statusCode: 400);
            var next = req.NewPassword ?? "";
            if (next.Length < 10)
                return Results.Json(new { error = "كلمة السر الجديدة 10 حروف على الأقل" }, statusCode: 400);
            if (next == req.CurrentPassword)
                return Results.Json(new { error = "اختار كلمة سر مختلفة عن الحالية" }, statusCode: 400);
            var row = await db.Users.IgnoreQueryFilters().FirstAsync(u => u.Id == me.Id);
            row.PasswordHash = PasswordHasher.Hash(next);
            var others = await db.AuthTokens.IgnoreQueryFilters().Where(t => t.UserId == me.Id && t.Token != (string?)ctx.Items["token"]).ToListAsync();
            db.AuthTokens.RemoveRange(others);
            await db.SaveChangesAsync();
            return Results.Json(new { ok = true });
        });

        g.MapGet("/codes", async (HttpContext ctx, AppDb db, int? shopId, string? state, string? q) =>
        {
            if (!ctx.IsPlatform()) return Forbid();
            var now = Clock.Now;
            var query = db.ActivationCodes.AsQueryable();
            if (shopId is > 0) query = query.Where(c => c.ShopId == shopId);
            if (!string.IsNullOrWhiteSpace(q))
            {
                var term = q.Trim().ToUpperInvariant();
                query = query.Where(c => c.Code.Contains(term) || (c.Note != null && c.Note.Contains(term)));
            }
            var all = await query.OrderByDescending(c => c.Id).ToListAsync();
            var shops = await db.Shops.IgnoreQueryFilters().Select(s => new { s.Id, s.Name }).ToListAsync();
            var names = shops.ToDictionary(s => s.Id, s => s.Name);

            var paidCodes=(await db.SubscriptionPayments.Where(p=>p.CodeId!=null && p.RefundedAt==null).Select(p=>p.CodeId!.Value).ToListAsync()).ToHashSet();
            string StateOf(ActivationCode c) =>
                c.RevokedAt != null ? "revoked"
                : c.UsedAt != null ? "used"
                : c.ValidUntil != null && c.ValidUntil <= now ? "expired"
                : "unused";

            var rows = all.Select(c => new
            {
                id = c.Id, code = c.Code, shopId = c.ShopId,
                shop = names.TryGetValue(c.ShopId, out var n) ? n : "?",
                plan = c.Plan,
                tier = c.Tier,
                days = c.Days,
                price = Money.Egp(c.Price),
                paid = paidCodes.Contains(c.Id),
                state = StateOf(c),
                createdAt = Clock.Iso(c.CreatedAt),
                validUntil = Clock.Iso(c.ValidUntil),
                usedAt = Clock.Iso(c.UsedAt),
                note = c.Note
            }).ToList();

            var filtered = string.IsNullOrWhiteSpace(state) || state == "all"
                ? rows
                : rows.Where(r => r.state == state).ToList();

            return Results.Json(new
            {
                items = filtered.Take(300),
                total = filtered.Count,
                counts = new
                {
                    all = rows.Count,
                    unused = rows.Count(r => r.state == "unused"),
                    used = rows.Count(r => r.state == "used"),
                    revoked = rows.Count(r => r.state == "revoked"),
                    expired = rows.Count(r => r.state == "expired")
                }
            });
        });

        g.MapPost("/codes", async (CodeReq req, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.IsPlatform()) return Forbid();
            await using var tx=await db.Database.BeginTransactionAsync();
            await LicenseTransactions.LockAsync(db);
            var shop = await db.Shops.IgnoreQueryFilters().FirstOrDefaultAsync(s => s.Id == req.ShopId);
            if (shop == null) return Results.Json(new { error = "اختار المحل الأول" }, statusCode: 400);
            var billing = Plans.BillingOr(req.Plan, "monthly");
            var tier = Plans.Find(req.Tier)?.Id ?? shop.Plan;
            if(req.Price is decimal amount && (amount<0 || amount>10000000 || decimal.Round(amount,2)!=amount)) return CustomerApi.Error("راجع سعر الاشتراك");
            var price = req.Price is decimal p ? Money.ToPiastres(p) : Plans.PriceFor(tier,billing);
            if (req.Paid == true && price == 0) return CustomerApi.Error("الكود المجاني لا يُسجل كمدفوع");
            var now = Clock.Now;
            var days = Plans.DaysFor(billing);

            var code = new ActivationCode
            {
                Code = NewActivationCode(),
                ShopId = shop.Id,
                Plan = billing,
                Tier = tier,
                Days = days,
                Price = price,
                CreatedAt = now,
                ValidUntil = now + Math.Clamp(req.ValidDays ?? 90, 1, 730) * 86400L,
                Note = req.Note
            };
            db.ActivationCodes.Add(code);
            await db.SaveChangesAsync();

            if (req.Paid==true && price > 0)
                db.SubscriptionPayments.Add(new SubscriptionPayment
                {
                    ShopId = shop.Id, Kind = "code", Amount = price, Tier = tier, Billing = billing,
                    Days = days, CodeId = code.Id, CreatedAt = now, CreatedBy = ctx.Current().Username,
                    Note = req.Note ?? "كود تفعيل"
                });
            await db.SaveChangesAsync();
            await tx.CommitAsync();

            return Results.Json(new { ok = true, paid=req.Paid==true && price>0, id = code.Id, code = code.Code, plan = code.Plan, tier = code.Tier, days = code.Days, price = Money.Egp(code.Price), shop = shop.Name, validUntil = Clock.Iso(code.ValidUntil) });
        });

        g.MapPost("/codes/{id:int}/payment", async (int id,HttpContext ctx,AppDb db) =>
        {
            if(!ctx.IsPlatform()) return Forbid();
            await using var tx=await db.Database.BeginTransactionAsync();
            await LicenseTransactions.LockAsync(db);
            var code=await db.ActivationCodes.FirstOrDefaultAsync(c=>c.Id==id);
            if(code==null || code.RevokedAt!=null || code.Price<=0) return CustomerApi.Error("الكود لا يقبل تحصيل",409);
            if(!await db.SubscriptionPayments.AnyAsync(p=>p.CodeId==id && p.RefundedAt==null))
            {
                db.SubscriptionPayments.Add(new SubscriptionPayment {ShopId=code.ShopId,CodeId=id,Kind="code",Amount=code.Price,
                    Tier=code.Tier,Billing=code.Plan,Days=code.Days,CreatedAt=Clock.Now,CreatedBy=ctx.Current().Username,Note="تحصيل مؤكد"});
                await db.SaveChangesAsync();
            }
            await tx.CommitAsync();
            return Results.Json(new {ok=true});
        });

        g.MapPost("/codes/{id:int}/revoke", async (int id, CodeRefundReq req, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.IsPlatform()) return Forbid();
            await using var tx=await db.Database.BeginTransactionAsync();
            await LicenseTransactions.LockAsync(db);
            var code = await db.ActivationCodes.FirstOrDefaultAsync(c => c.Id == id);
            if (code == null) return Results.Json(new { error = "الكود مش موجود" }, statusCode: 404);
            if (code.UsedAt != null) return Results.Json(new { error = "الكود مستخدم، مينفعش يتلغي" }, statusCode: 409);
            var payment = await db.SubscriptionPayments.FirstOrDefaultAsync(p => p.CodeId == code.Id && p.RefundedAt == null);
            if(payment!=null && req.Refunded!=true) return CustomerApi.Error("الكود مدفوع؛ أكّد رد المبلغ الفعلي قبل الإلغاء",409);
            code.RevokedAt ??= Clock.Now;
            if (payment != null) payment.RefundedAt = Clock.Now;
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(new { ok = true });
        });

        g.MapGet("/payments", async (HttpContext ctx, AppDb db, string? month) =>
        {
            if (!ctx.IsPlatform()) return Forbid();
            var local = ShopClock.Local(Clock.Now);
            var wanted = string.IsNullOrWhiteSpace(month) ? local.ToString("yyyy-MM") : month!.Trim();
            if (!DateTime.TryParse(wanted + "-01", out var first))
                return Results.Json(new { error = "الشهر مش مفهوم" }, statusCode: 400);
            var offset = ShopClock.Tz.GetUtcOffset(first);
            var start = new DateTimeOffset(first.Date, offset).ToUnixTimeSeconds();
            var end = new DateTimeOffset(first.Date.AddMonths(1), ShopClock.Tz.GetUtcOffset(first.Date.AddMonths(1))).ToUnixTimeSeconds();

            var all = await db.SubscriptionPayments.ToListAsync();
            var shops = await db.Shops.IgnoreQueryFilters().Select(s => new { s.Id, s.Name }).ToListAsync();
            var names = shops.ToDictionary(s => s.Id, s => s.Name);
            var monthRows = all.Where(p => p.CreatedAt >= start && p.CreatedAt < end).OrderByDescending(p => p.CreatedAt).ToList();
            var live = all.Where(p => p.RefundedAt == null).ToList();

            var months = all.Select(p => ShopClock.Local(p.CreatedAt).ToString("yyyy-MM"))
                .Distinct().OrderByDescending(m => m).Take(24).ToList();
            if (!months.Contains(wanted)) months.Insert(0, wanted);

            return Results.Json(new
            {
                month = wanted,
                months,
                items = monthRows.Select(p => new
                {
                    id = p.Id,
                    shop = names.TryGetValue(p.ShopId, out var n) ? n : "?",
                    shopId = p.ShopId,
                    kind = p.Kind,
                    amount = Money.Egp(p.Amount),
                    tier = p.Tier,
                    billing = p.Billing,
                    days = p.Days,
                    note = p.Note,
                    at = Clock.Iso(p.CreatedAt),
                    by = p.CreatedBy,
                    refunded = p.RefundedAt != null
                }),
                monthTotal = Money.Egp(live.Where(p => p.CreatedAt >= start && p.CreatedAt < end).Sum(p => (long)p.Amount)),
                monthCount = live.Count(p => p.CreatedAt >= start && p.CreatedAt < end),
                allTotal = Money.Egp(live.Sum(p => (long)p.Amount)),
                refundedMonth = Money.Egp(all.Where(p => p.RefundedAt != null && p.CreatedAt >= start && p.CreatedAt < end).Sum(p => (long)p.Amount))
            });
        });

        // public: a shop redeems its code. One code = one shop + one period.
        app.MapPost("/api/license/redeem", async (RedeemReq req, AppDb db, LicenseGuard license, CancellationToken ct) =>
        {
            if (license.Enforced)
            {
                // Installed shop: codes are redeemed at the CyberTime cloud and come back as a signed license.
                var shopName = await db.Shops.IgnoreQueryFilters().OrderBy(s => s.Id).Select(s => s.Name).FirstOrDefaultAsync(ct) ?? "محل";
                var err = await license.ActivateAsync((req.Code ?? "").Trim(), shopName, ct);
                if (err != null) return Results.Json(new { error = err }, statusCode: 409);
                await license.MirrorIntoAsync(db);
                var st = license.Current();
                return Results.Json(new { ok = true, plan = st.License?.Plan, expiresAt = Clock.Iso(st.License?.ExpiresAt), days = st.DaysLeft });
            }
            await using var tx=await db.Database.BeginTransactionAsync();
            await LicenseTransactions.LockAsync(db);
            var raw = (req.Code ?? "").Trim().ToUpperInvariant().Replace(" ", "");
            if (raw.Length < 8) return Results.Json(new { error = "الكود مش صحيح" }, statusCode: 400);
            var code = await db.ActivationCodes.FirstOrDefaultAsync(c => c.Code == raw);
            if (code == null) return Results.Json(new { error = "الكود مش موجود" }, statusCode: 404);
            if (code.RevokedAt != null) return Results.Json(new { error = "الكود ده ملغي" }, statusCode: 409);
            if (code.UsedAt != null) return Results.Json(new { error = "الكود ده مستخدم قبل كده" }, statusCode: 409);
            if (code.ValidUntil != null && code.ValidUntil < Clock.Now)
                return Results.Json(new { error = "الكود ده انتهت صلاحيته، خد كود جديد من صاحب السيستم" }, statusCode: 409);

            var shop = await db.Shops.IgnoreQueryFilters().FirstOrDefaultAsync(s => s.Id == code.ShopId);
            if (shop == null) return Results.Json(new { error = "المحل مش موجود" }, statusCode: 404);

            var tier=Plans.TierOr(code.Tier,shop.Plan);
            var used=await db.Devices.IgnoreQueryFilters().CountAsync(d=>d.ShopId==shop.Id && d.Active);
            if(used>Plans.DeviceLimitFor(tier)) return CustomerApi.Error("عدد الأجهزة أكبر من حد الباقة الجديدة",409);
            LicenseTransactions.ApplyCode(shop,code,Clock.Now);
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(new
            {
                ok = true, shop = shop.Name, plan = shop.Plan, billing = shop.Billing,
                days = code.Days, expiresAt = Clock.Iso(shop.ExpiresAt)
            });
        });

    }

    private static string NewActivationCode()
    {
        const string alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
        var bytes = System.Security.Cryptography.RandomNumberGenerator.GetBytes(16);
        var chars = bytes.Select(b => alphabet[b % alphabet.Length]).ToArray();
        return $"CYB-{new string(chars, 0, 4)}-{new string(chars, 4, 4)}-{new string(chars, 8, 4)}-{new string(chars, 12, 4)}";
    }

    /// <summary>Temporary password for a shop owner, easy to read over the phone.</summary>
    public static string NewPassword()
    {
        const string alphabet = "abcdefghjkmnpqrstuvwxyz23456789";
        var bytes = System.Security.Cryptography.RandomNumberGenerator.GetBytes(10);
        return new string(bytes.Select(b => alphabet[b % alphabet.Length]).ToArray());
    }

    private static IResult Forbid() => Results.Json(new { error = "الحاجة دي لمالك النظام بس" }, statusCode: 403);

    internal static string NewKey()
    {
        var raw = Convert.ToHexString(System.Security.Cryptography.RandomNumberGenerator.GetBytes(8));
        return $"{raw[..4]}-{raw[4..8]}-{raw[8..12]}-{raw[12..16]}";
    }
}
