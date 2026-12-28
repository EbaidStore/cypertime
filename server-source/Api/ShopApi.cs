using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api.Api;

public static class ShopApi
{
    public static void Map(WebApplication app)
    {
        // ---------- menu / stock ----------
        app.MapGet("/api/menu", async (AppDb db) =>
        {
            var items = await db.MenuItems.OrderBy(m => m.SortOrder).ThenBy(m => m.Id).ToListAsync();
            return Results.Json(items.Select(Dto.MenuItem));
        });

        app.MapPost("/api/menu", async (MenuReq req, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.Can(Services.Perms.Menu)) return Forbid();
            if (string.IsNullOrWhiteSpace(req.Name))
                return Results.Json(new { error = "اسم الصنف مطلوب" }, statusCode: 400);
            if (req.Price is not decimal price || price <= 0)
                return Results.Json(new { error = "السعر لازم يكون أكبر من صفر" }, statusCode: 400);

            var max = await db.MenuItems.AnyAsync() ? await db.MenuItems.MaxAsync(m => m.SortOrder) : 0;
            var item = new MenuItem
            {
                Name = req.Name.Trim(),
                Category = string.IsNullOrWhiteSpace(req.Category) ? "مشروبات" : req.Category!.Trim(),
                Price = Money.ToPiastres(price),
                Stock = Math.Max(0, req.Stock ?? 0),
                LowStockAt = Math.Max(0, req.LowStockAt ?? 5),
                Emoji = string.IsNullOrWhiteSpace(req.Emoji) ? "🥤" : req.Emoji!,
                Image = string.IsNullOrWhiteSpace(req.Image) ? null : req.Image,
                SortOrder = max + 1
            };
            db.MenuItems.Add(item);
            await db.SaveChangesAsync();
            return Results.Json(Dto.MenuItem(item));
        });

        app.MapPut("/api/menu/{id:int}", async (int id, MenuReq req, HttpContext ctx, AppDb db) =>
        {
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if (!ctx.Can(Services.Perms.Menu)) return Forbid();
            var item = await db.MenuItems.FindAsync(id);
            if (item == null) return Results.Json(new { error = "الصنف مش موجود" }, statusCode: 404);

            if (!string.IsNullOrWhiteSpace(req.Name)) item.Name = req.Name!.Trim();
            if (!string.IsNullOrWhiteSpace(req.Category)) item.Category = req.Category!.Trim();
            if (req.Price is decimal price && price > 0) item.Price = Money.ToPiastres(price);
            if (req.Stock is int stock) item.Stock = Math.Max(0, stock);
            if (req.LowStockAt is int low) item.LowStockAt = Math.Max(0, low);
            if (req.Active is bool active) item.Active = active;
            if (!string.IsNullOrWhiteSpace(req.Emoji)) item.Emoji = req.Emoji!;
            if (req.Image != null) item.Image = req.Image.Length == 0 ? null : req.Image;
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(Dto.MenuItem(item));
        });

        app.MapPost("/api/menu/{id:int}/stock", async (int id, StockReq req, HttpContext ctx, AppDb db) =>
        {
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if (!ctx.Can(Perms.Menu)) return Forbid();
            var item = await db.MenuItems.FindAsync(id);
            if (item == null) return Results.Json(new { error = "الصنف مش موجود" }, statusCode: 404);

            if (req.Set is int set) item.Stock = Math.Max(0, set);
            else if (req.Delta is int delta) item.Stock = Math.Max(0, item.Stock + delta);
            else return Results.Json(new { error = "حدد الكمية" }, statusCode: 400);

            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(Dto.MenuItem(item));
        });

        app.MapDelete("/api/menu/{id:int}", async (int id, HttpContext ctx, AppDb db) =>
        {
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if (!ctx.Can(Services.Perms.Menu)) return Forbid();
            var item = await db.MenuItems.FindAsync(id);
            if (item == null) return Results.Json(new { error = "الصنف مش موجود" }, statusCode: 404);
            item.Active = false;
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(new { ok = true });
        });

        // ---------- invoices ----------
        app.MapGet("/api/invoices", async (string? day, int? limit, AppDb db) =>
        {
            var take = Math.Clamp(limit ?? 100, 1, 500);
            var q = db.Invoices.Include(i => i.Lines).AsQueryable();
            if (!string.IsNullOrWhiteSpace(day)) {
                if (!DateOnly.TryParseExact(day,"yyyy-MM-dd",System.Globalization.CultureInfo.InvariantCulture,System.Globalization.DateTimeStyles.None,out var date)) return Results.Json(new {error="تاريخ غير صحيح"},statusCode:400);
                var from = ShopClock.StartOfDay(day);
                var to = ShopClock.StartOfDay(date.AddDays(1).ToString("yyyy-MM-dd",System.Globalization.CultureInfo.InvariantCulture));
                q=q.Where(i=>i.IssuedAt>=from && i.IssuedAt<to);
            }
            var rows = await q.OrderByDescending(i => i.IssuedAt).Take(take).ToListAsync();
            return Results.Json(rows.Select(Dto.Invoice));
        });

        app.MapGet("/api/invoices/{id:int}", async (int id, AppDb db) =>
        {
            var inv = await db.Invoices.Include(i => i.Lines).FirstOrDefaultAsync(i => i.Id == id);
            if (inv == null) return Results.Json(new { error = "الفاتورة مش موجودة" }, statusCode: 404);
            return Results.Json(Dto.Invoice(inv));
        });

        // ---------- reports ----------
        app.MapGet("/api/reports/summary", async (HttpContext ctx, AppDb db) =>
        {
            var now = Clock.Now;
            var today = ShopClock.Day(now);
            var start = ShopClock.StartOfDay(today);
            var invoices = await db.Invoices.Where(i => i.IssuedAt >= start && i.IssuedAt <= now).ToListAsync();
            var open = await db.Sessions.Include(s=>s.Items).Where(s=>s.State=="running" || s.State=="paused" || s.State=="ended").ToListAsync();
            var pending = open.Sum(s=>(long)SessionCalc.TimeCharge(s,now)+SessionCalc.ItemsTotal(s));
            var devices = await db.Devices.Where(d => d.Active).ToListAsync();
            var active = await db.Sessions.CountAsync(s => s.State == "running" || s.State == "paused" || s.State == "ended");
            var alarms = await db.Alarms.CountAsync(a => a.ResolvedAt == null && !a.Acked);
            var low = await db.MenuItems.CountAsync(m => m.Active && m.Stock <= m.LowStockAt);
            var myId=ctx.Current().Id;
            var shift = await db.Shifts.FirstOrDefaultAsync(x=>x.CashierId==myId && x.ClosedAt==null);

            return Results.Json(new
            {
                day = today,
                shiftOpenedAt=Clock.Iso(shift?.OpenedAt),
                shiftDurationSeconds=shift==null?0:Math.Max(0,now-shift.OpenedAt),
                todayTotal = invoices.Sum(i => (long)i.Total)/100m,
                todayNonDeferred = invoices.Where(i=>i.PaymentMethod!="deferred").Sum(i=>(long)i.Total)/100m,
                todayDeferred = invoices.Where(i=>i.PaymentMethod=="deferred").Sum(i=>(long)i.Total)/100m,
                outstandingSessions = pending/100m,
                todayTime = Money.Egp(invoices.Sum(i => i.TimeAmount)),
                todayItems = Money.Egp(invoices.Sum(i => i.ItemsAmount)),
                todayInvoices = invoices.Count,
                todaySeconds = invoices.Sum(i => i.Seconds),
                activeSessions = active,
                devicesTotal = devices.Count,
                devicesOnline = devices.Count(d => d.Online),
                openAlarms = alarms,
                lowStock = low
            });
        });

        app.MapGet("/api/reports/revenue", async (int? days, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.Can(Services.Perms.Revenue)) return Forbid();
            var span = Math.Clamp(days ?? 7, 1, 60);
            var now = Clock.Now;
            var startDay = ShopClock.Day(now - (span - 1) * 86400L);
            var startUnix = ShopClock.StartOfDay(startDay);
            var rows = await db.Invoices.Where(i => i.IssuedAt >= startUnix).ToListAsync();

            var byDay = rows.GroupBy(i => i.Day).ToDictionary(g => g.Key, g => g.ToList());
            var series = new List<object>();
            for (var i = span - 1; i >= 0; i--)
            {
                var unix = now - i * 86400L;
                var day = ShopClock.Day(unix);
                var list = byDay.GetValueOrDefault(day) ?? new List<Invoice>();
                series.Add(new
                {
                    day,
                    label = ShopClock.Local(unix).ToString("ddd d/M", new System.Globalization.CultureInfo("ar-EG")),
                    total = Money.Egp(list.Sum(x => x.Total)),
                    time = Money.Egp(list.Sum(x => x.TimeAmount)),
                    items = Money.Egp(list.Sum(x => x.ItemsAmount)),
                    invoices = list.Count,
                    seconds = list.Sum(x => x.Seconds)
                });
            }

            return Results.Json(new
            {
                days = span,
                series,
                total = Money.Egp(rows.Sum(i => i.Total)),
                time = Money.Egp(rows.Sum(i => i.TimeAmount)),
                items = Money.Egp(rows.Sum(i => i.ItemsAmount)),
                invoices = rows.Count,
                seconds = rows.Sum(i => i.Seconds)
            });
        });

        // ---------- alarms ----------
        app.MapGet("/api/alarms", async (bool? open, int? limit, AppDb db) =>
        {
            var take = Math.Clamp(limit ?? 50, 1, 200);
            var q = db.Alarms.AsQueryable();
            if (open == true) q = q.Where(a => a.ResolvedAt == null);
            var rows = await q.OrderByDescending(a => a.CreatedAt).Take(take).ToListAsync();
            return Results.Json(rows.Select(Dto.Alarm));
        });

        app.MapPost("/api/alarms/{id:int}/ack", async (int id, AppDb db) =>
        {
            var a = await db.Alarms.FindAsync(id);
            if (a == null) return Results.Json(new { error = "التنبيه مش موجود" }, statusCode: 404);
            a.Acked = true;
            await db.SaveChangesAsync();
            return Results.Json(Dto.Alarm(a));
        });

        app.MapPost("/api/alarms/{id:int}/resolve", async (int id, AppDb db) =>
        {
            var a = await db.Alarms.FindAsync(id);
            if (a == null) return Results.Json(new { error = "التنبيه مش موجود" }, statusCode: 404);
            a.Acked = true;
            a.ResolvedAt ??= Clock.Now;
            await db.SaveChangesAsync();
            return Results.Json(Dto.Alarm(a));
        });

        // ---------- settings ----------
        app.MapGet("/api/settings", async (HttpContext ctx, AppDb db) =>
        {
            var map = await db.Settings.ToDictionaryAsync(s => s.Key, s => s.Value);
            var port = ctx.Request.Host.Port ?? 5080;
            return Results.Json(new
            {
                shopName = map.GetValueOrDefault("shopName", "سيبر تايم"),
                defaultMinutes = int.TryParse(map.GetValueOrDefault("defaultMinutes"), out var dm) ? dm : 60,
                powerAction = map.GetValueOrDefault("powerAction", "none"),
                autoLock = map.GetValueOrDefault("autoLock", "true") == "true",
                closeGame = map.GetValueOrDefault("closeGame", "true") == "true",
                lanIp = Net.LanIp(),
                port,
                agentUrl = AgentUrl(map.GetValueOrDefault("publicBaseUrl"), port),
                publicBaseUrl = map.GetValueOrDefault("publicBaseUrl", ""),
                leaseSeconds = int.TryParse(map.GetValueOrDefault("leaseSeconds"), out var ls) ? ls : 300,
                timezone = ShopClock.Tz.Id,
                version = "1.1.0"
            });
        });

        app.MapPut("/api/settings", async (SettingsReq req, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.IsOwner()) return Forbid();
            var map = await db.Settings.ToDictionaryAsync(s => s.Key, s => s);

            void Set(string key, string value)
            {
                if (map.TryGetValue(key, out var row)) row.Value = value;
                else db.Settings.Add(new Setting { Key = key, Value = value });
            }

            if (!string.IsNullOrWhiteSpace(req.ShopName)) Set("shopName", req.ShopName!.Trim());
            if (req.DefaultMinutes is int dm && dm > 0) Set("defaultMinutes", dm.ToString());
            if (req.PowerAction is "none" or "rest_mode" or "turn_off") Set("powerAction", req.PowerAction!);
            if (req.AutoLock is bool al) Set("autoLock", al ? "true" : "false");
            if (req.PublicBaseUrl != null) Set("publicBaseUrl", req.PublicBaseUrl.Trim().TrimEnd('/'));
            if (req.LeaseSeconds is int lease && lease >= 60 && lease <= 3600) Set("leaseSeconds", lease.ToString());
            if (req.CloseGame is bool cg) Set("closeGame", cg ? "true" : "false");
            await db.SaveChangesAsync();
            return Results.Json(new { ok = true });
        });
    }

    private static IResult Forbid() => Results.Json(new { error = "الحاجة دي للمالك بس" }, statusCode: 403);

    /// <summary>Public base URL wins when the server is hosted (no PC in the shop); LAN IP is the fallback.</summary>
    public static string AgentUrl(string? publicBaseUrl, int port) =>
        string.IsNullOrWhiteSpace(publicBaseUrl)
            ? $"http://{Net.LanIp()}:{port}/console/events"
            : $"{publicBaseUrl.Trim().TrimEnd('/')}/console/events";
}
