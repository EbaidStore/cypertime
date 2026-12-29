using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api.Api;

public static class ShopApi
{
    private static bool ValidPrice(decimal price) =>
        price >= 0.01m && price <= 10000m && decimal.Round(price,2) == price;
    private static void AdjustStock(AppDb db, MenuItem item, int quantity, HttpContext ctx, string note)
    {
        var diff = quantity-item.Stock;
        if(diff==0) return;
        item.Stock=quantity;
        db.StockMoves.Add(new StockMove {MenuItemId=item.Id,ItemName=item.Name,Kind="adjust",Qty=diff,Note=note,CreatedAt=Clock.Now,CreatedBy=ctx.Current().FullName});
    }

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
            if (req.Price is not decimal price || !ValidPrice(price))
                return CustomerApi.Error("السعر من قرش حتى ١٠ آلاف جنيه وبحد أقصى منزلتين عشريتين");
            if (req.Stock is <0 or >1000000 || req.LowStockAt is <0 or >1000000)
                return CustomerApi.Error("راجع كمية المخزون وحد التنبيه");
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);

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
            if(item.Stock>0)
            {
                db.StockMoves.Add(new StockMove {MenuItemId=item.Id,ItemName=item.Name,Kind="adjust",Qty=item.Stock,
                    Note="رصيد افتتاحي",CreatedAt=Clock.Now,CreatedBy=ctx.Current().FullName});
                await db.SaveChangesAsync();
            }
            await tx.CommitAsync();
            return Results.Json(Dto.MenuItem(item));
        });

        app.MapPut("/api/menu/{id:int}", async (int id, MenuReq req, HttpContext ctx, AppDb db) =>
        {
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if (!ctx.Can(Services.Perms.Menu)) return Forbid();
            var item = await db.MenuItems.FindAsync(id);
            if (item == null) return Results.Json(new { error = "الصنف مش موجود" }, statusCode: 404);

            if (req.Price is decimal proposed && !ValidPrice(proposed))
                return CustomerApi.Error("راجع سعر الصنف وحدد منزلتين عشريتين بحد أقصى");
            if (req.Stock is <0 or >1000000 || req.LowStockAt is <0 or >1000000)
                return CustomerApi.Error("راجع كمية المخزون وحد التنبيه");
            if (req.Stock.HasValue && req.ExpectedStock is int expected && item.Stock != expected)
                return CustomerApi.Error("الكمية اتغيرت أثناء التعديل. افتح الصنف من جديد قبل الحفظ",409);
            if (!string.IsNullOrWhiteSpace(req.Name)) item.Name = req.Name!.Trim();
            if (!string.IsNullOrWhiteSpace(req.Category)) item.Category = req.Category!.Trim();
            if (req.Price is decimal price && price > 0) item.Price = Money.ToPiastres(price);
            if (req.Stock is int stock) AdjustStock(db, item, Math.Max(0, stock), ctx, "تعديل الصنف");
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

            if (req.Set is int set && set is >= 0 and <= 1000000) AdjustStock(db,item,set,ctx,"تسوية المخزون");
            else if (req.Delta is int delta && (long)item.Stock+delta is >= 0 and <= 1000000) AdjustStock(db,item,item.Stock+delta,ctx,"تعديل الكمية");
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
        app.MapGet("/api/invoices", async (string? day, int? limit, int? beforeId, HttpContext ctx, AppDb db) =>
        {
            if (ctx.CurrentShop() == null || !(ctx.Can(Perms.Invoices) || ctx.Can(Perms.Revenue))) return Forbid();
            var take = Math.Clamp(limit ?? 100, 1, 500);
            var q = db.Invoices.Include(i => i.Lines).AsQueryable();
<<<<<<< Updated upstream
            if (!string.IsNullOrWhiteSpace(day)) q = q.Where(i => i.Day == day);
            var rows = await q.OrderByDescending(i => i.IssuedAt).Take(take).ToListAsync();
=======
            if (!string.IsNullOrWhiteSpace(day)) {
                if (!DateOnly.TryParseExact(day,"yyyy-MM-dd",System.Globalization.CultureInfo.InvariantCulture,System.Globalization.DateTimeStyles.None,out var date) || date == DateOnly.MinValue || date == DateOnly.MaxValue) return Results.Json(new {error="تاريخ غير صحيح"},statusCode:400);
                var from = ShopClock.StartOfDay(day);
                var to = ShopClock.StartOfDay(date.AddDays(1).ToString("yyyy-MM-dd",System.Globalization.CultureInfo.InvariantCulture));
                q=q.Where(i=>i.IssuedAt>=from && i.IssuedAt<to);
            }
            if (beforeId is > 0) q = q.Where(i => i.Id < beforeId);
            var rows = await q.OrderByDescending(i => i.Id).Take(take).ToListAsync();
>>>>>>> Stashed changes
            return Results.Json(rows.Select(Dto.Invoice));
        });

        app.MapGet("/api/invoices/{id:int}", async (int id, HttpContext ctx, AppDb db) =>
        {
            if (ctx.CurrentShop() == null || !(ctx.Can(Perms.Invoices) || ctx.Can(Perms.Revenue))) return Forbid();
            var inv = await db.Invoices.Include(i => i.Lines).FirstOrDefaultAsync(i => i.Id == id);
            if (inv == null) return Results.Json(new { error = "الفاتورة مش موجودة" }, statusCode: 404);
            return Results.Json(Dto.Invoice(inv));
        });

        // ---------- reports ----------
        app.MapGet("/api/reports/summary", async (AppDb db) =>
        {
            var now = Clock.Now;
            var today = ShopClock.Day(now);
<<<<<<< Updated upstream
            var invoices = await db.Invoices.Where(i => i.Day == today).ToListAsync();
=======
            var start = ShopClock.StartOfDay(today);
            if (ctx.CurrentShop()==null) return Forbid();
            var canSeeRevenue = ctx.Can(Perms.Revenue);
            var invoices = canSeeRevenue
                ? await db.Invoices.AsNoTracking().Where(i => i.IssuedAt >= start && i.IssuedAt <= now).ToListAsync()
                : new List<Invoice>();
            var open = await db.Sessions.Include(s=>s.Items).Where(s=>s.State=="running" || s.State=="paused" || s.State=="ended").ToListAsync();
            var pending = open.Sum(s=>(long)SessionCalc.TimeCharge(s,now)+SessionCalc.ItemsTotal(s));
>>>>>>> Stashed changes
            var devices = await db.Devices.Where(d => d.Active).ToListAsync();
            var active = open.Count(s => (s.State == "running" || s.State == "paused") && SessionCalc.Remaining(s, now) > 0);
            var uncollected = open.Count - active;
            var alarms = await db.Alarms.CountAsync(a => a.ResolvedAt == null && !a.Acked);
            var low = await db.MenuItems.CountAsync(m => m.Active && m.Stock <= m.LowStockAt);

            return Results.Json(new
            {
                day = today,
<<<<<<< Updated upstream
                todayTotal = Money.Egp(invoices.Sum(i => i.Total)),
                todayTime = Money.Egp(invoices.Sum(i => i.TimeAmount)),
                todayItems = Money.Egp(invoices.Sum(i => i.ItemsAmount)),
                todayInvoices = invoices.Count,
                todaySeconds = invoices.Sum(i => i.Seconds),
=======
                shiftOpenedAt=Clock.Iso(shift?.OpenedAt),
                shiftDurationSeconds=shift==null?0:Math.Max(0,now-shift.OpenedAt),
                todayTotal = !canSeeRevenue ? (decimal?)null : invoices.Sum(i => (long)i.Total)/100m,
                todayNonDeferred = !canSeeRevenue ? (decimal?)null : invoices.Where(i=>i.PaymentMethod!="deferred").Sum(i=>(long)i.Total)/100m,
                todayDeferred = !canSeeRevenue ? (decimal?)null : invoices.Where(i=>i.PaymentMethod=="deferred").Sum(i=>(long)i.Total)/100m,
                outstandingSessions = pending/100m,
                todayTime = !canSeeRevenue ? (decimal?)null : Money.Egp(invoices.Sum(i => (long)i.TimeAmount)),
                todayItems = !canSeeRevenue ? (decimal?)null : Money.Egp(invoices.Sum(i => (long)i.ItemsAmount)),
                todayInvoices = !canSeeRevenue ? (int?)null : invoices.Count,
                todaySeconds = !canSeeRevenue ? (long?)null : invoices.Sum(i => (long)i.Seconds),
>>>>>>> Stashed changes
                activeSessions = active,
                uncollectedSessions = uncollected,
                devicesTotal = devices.Count,
                devicesOnline = devices.Count(d => d.Type == "billiard" || (d.IsVirtual || d.Type == "pc" ? d.Online : LanRelayApi.Connected(d, now))),
                openAlarms = alarms,
                lowStock = low
            });
        });

        app.MapGet("/api/reports/revenue", async (int? days, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.Can(Services.Perms.Revenue)) return Forbid();
            var span = Math.Clamp(days ?? 7, 1, 60);
            var now = Clock.Now;
            var localDay = ShopClock.Local(now).Date;
            var startDay = localDay.AddDays(1-span).ToString("yyyy-MM-dd");
            var startUnix = ShopClock.StartOfDay(startDay);
            var rows = await db.Invoices.Where(i => i.IssuedAt >= startUnix && i.IssuedAt <= now).ToListAsync();

            var byDay = rows.GroupBy(i => ShopClock.Day(i.IssuedAt)).ToDictionary(g => g.Key, g => g.ToList());
            var series = new List<object>();
            for (var i = span - 1; i >= 0; i--)
            {
                var date = localDay.AddDays(-i);
                var day = date.ToString("yyyy-MM-dd");
                var list = byDay.GetValueOrDefault(day) ?? new List<Invoice>();
                series.Add(new
                {
                    day,
                    label = date.ToString("ddd d/M", new System.Globalization.CultureInfo("ar-EG")),
                    total = Money.Egp(list.Sum(x => (long)x.Total)),
                    time = Money.Egp(list.Sum(x => (long)x.TimeAmount)),
                    items = Money.Egp(list.Sum(x => (long)x.ItemsAmount)),
                    invoices = list.Count,
                    seconds = list.Sum(x => (long)x.Seconds)
                });
            }

            return Results.Json(new
            {
                days = span,
                series,
                total = Money.Egp(rows.Sum(i => (long)i.Total)),
                time = Money.Egp(rows.Sum(i => (long)i.TimeAmount)),
                items = Money.Egp(rows.Sum(i => (long)i.ItemsAmount)),
                invoices = rows.Count,
                seconds = rows.Sum(i => (long)i.Seconds)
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

        app.MapPost("/api/alarms/{id:int}/ack", async (int id, HttpContext ctx, AppDb db) =>
        {
            if(ctx.CurrentShop()==null || !ctx.Can(Perms.Sessions)) return Forbid();
            var a = await db.Alarms.FindAsync(id);
            if (a == null) return Results.Json(new { error = "التنبيه مش موجود" }, statusCode: 404);
            a.Acked = true;
            await db.SaveChangesAsync();
            return Results.Json(Dto.Alarm(a));
        });

        app.MapPost("/api/alarms/{id:int}/resolve", async (int id, HttpContext ctx, AppDb db) =>
        {
            if(ctx.CurrentShop()==null || !ctx.IsOwner()) return Forbid();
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
