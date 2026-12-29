using System.Security.Cryptography;
using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api.Api;

public record CafeGuestReq(string? Pass, int? MenuItemId, int? Qty, string? RequestId);
public record CafeDecisionReq(bool? Accept);

public static class CafeApi
{
    public static void Map(WebApplication app)
    {
        app.MapPost("/api/cafe/passes/{id:int}", async (int id, HttpContext ctx, AppDb db) => {
            if (ctx.CurrentShop() == null || !ctx.Can(Perms.Items)) return Denied();
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if (!await Active(db, id).AnyAsync()) return Closed();
            var pass = Convert.ToHexString(RandomNumberGenerator.GetBytes(24)).ToLowerInvariant();
            var hash = Hash(pass);
            var expiry = Clock.Now + 1800;
            await db.CafePasses.Where(x => x.SessionId == id).ExecuteDeleteAsync();
            db.CafePasses.Add(new CafePass { SessionId = id, Hash = hash, ExpiresAt = expiry });
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(new { pass, expiresAt = Clock.Iso(expiry) });
        });

        // Deliberately never exposes any customer/account/console details or credentials.
        app.MapPost("/api/cafe/guest", async (CafeGuestReq req, AppDb db, HttpContext ctx) => {
            ctx.Response.Headers.CacheControl = "no-store";
            if (req.Pass is not { Length: 48 } || !req.Pass.All(Uri.IsHexDigit)) return Closed();
            var hash = Hash(req.Pass);
            var pass = await db.CafePasses.IgnoreQueryFilters().AsNoTracking().FirstOrDefaultAsync(x => x.Hash == hash && x.ExpiresAt > Clock.Now);
            if (pass == null) return Closed();
            db.TenantId = pass.ShopId;
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            var now = Clock.Now;
            if (!await db.CafePasses.AsNoTracking().AnyAsync(x => x.Hash == hash && x.ExpiresAt > now) ||
                !await db.Shops.AnyAsync(x => x.Status == "active" && (x.ExpiresAt == 0 || x.ExpiresAt > now)) ||
                !await Active(db, pass.SessionId).AnyAsync()) return Closed();
            if (req.MenuItemId == null)
            {
                var list = await db.MenuItems.Where(x => x.Active && x.Stock > 0).OrderBy(x => x.SortOrder)
                    .Select(x => new { x.Id, x.Name, price = x.Price / 100m }).Take(200).ToListAsync();
                var session = await Active(db, pass.SessionId).Include(x => x.Items).SingleAsync();
                var device = await db.Devices.Where(x => x.Id == session.DeviceId).Select(x => x.Name).SingleOrDefaultAsync();
                var time = SessionCalc.TimeCharge(session, now);
                var drinks = SessionCalc.ItemsTotal(session);
                return Results.Json(new { items = list, player = new { device, remainingSeconds = SessionCalc.Remaining(session, now),
                    paused = session.State == "paused", time = Money.Egp(time), drinks = Money.Egp(drinks), bill = (time + (long)drinks) / 100m } });
            }
            if (req.Qty is not (>= 1 and <= 5) || !Guid.TryParse(req.RequestId, out var key))
                return Fail("اختار الصنف والكمية من 1 لـ5");
            var requestId = key.ToString("D");
            var previous = await db.CafeOrders.FirstOrDefaultAsync(x => x.SessionId == pass.SessionId && x.RequestId == requestId);
            if (previous != null) return previous.MenuItemId == req.MenuItemId && previous.Qty == req.Qty
                ? Results.Json(new { previous.Id, previous.State }) : Fail("الطلب ده كان مسجل ببيانات تانية", 409);
            if (await db.CafeOrders.CountAsync(x => x.SessionId == pass.SessionId && x.State == "pending") >= 5)
                return Fail("فيه طلبات معلقة. استنى الكاشير يرد عليها", 409);
            var item = await db.MenuItems.FirstOrDefaultAsync(x => x.Id == req.MenuItemId && x.Active);
            if (item == null || item.Stock < req.Qty) return Fail("الكمية دي مش متاحة دلوقتي", 409);
            var order = new CafeOrder { SessionId = pass.SessionId, MenuItemId = item.Id, Name = item.Name, Price = item.Price,
                Qty = req.Qty.Value, At = now, RequestId = requestId };
            db.CafeOrders.Add(order);
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(new { order.Id, order.State });
        });

        app.MapGet("/api/cafe/orders", async (HttpContext ctx, AppDb db) => {
            if (ctx.CurrentShop() == null || !ctx.Can(Perms.Items)) return Denied();
            var rows = await (from o in db.CafeOrders where o.State == "pending"
                join s in db.Sessions on o.SessionId equals s.Id
                join d in db.Devices on s.DeviceId equals d.Id
                orderby o.Id select new { o.Id, o.Name, o.Qty, o.SessionId, Device = d.Name, price = o.Price / 100m }).Take(100).ToListAsync();
            return Results.Json(rows);
        });

        app.MapPost("/api/cafe/orders/{id:int}/decision", async (int id, CafeDecisionReq req, HttpContext ctx, AppDb db) => {
            if (ctx.CurrentShop() == null || !ctx.Can(Perms.Items)) return Denied();
            if (req.Accept == null) return Fail("اختار قبول أو رفض الطلب");
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            var order = await db.CafeOrders.SingleOrDefaultAsync(x => x.Id == id);
            if (order == null) return Fail("الطلب مش موجود", 404);
            var state = req.Accept.Value ? "accepted" : "rejected";
            if (order.State != "pending") return order.State == state ? Results.Json(new { order.State }) : Fail("الطلب اتراجع قبل كده", 409);
            if (req.Accept.Value)
            {
                var s = await db.Sessions.Include(x => x.Items).SingleOrDefaultAsync(x => x.Id == order.SessionId && (x.State == "running" || x.State == "paused" || x.State == "ended"));
                if (s == null) return Closed();
                var m = await db.MenuItems.SingleOrDefaultAsync(x => x.Id == order.MenuItemId && x.Active);
                if (m == null || m.Stock < order.Qty) return Fail("المخزون مش كفاية. ارفض الطلب", 409);
                if (!SessionCalc.CanAddItems(s,order.Price,order.Qty))
                    return Fail("راجع مبلغ الطلب قبل القبول",409);
                // Separate rows preserve the price locked when the player submitted the order.
                s.Items.Add(new SessionItem { MenuItemId = m.Id, Name = order.Name, UnitPrice = order.Price, Qty = order.Qty,
                    AddedAt = Clock.Now, AddedBy = ctx.Current().FullName });
                m.Stock -= order.Qty;
                db.StockMoves.Add(new StockMove { MenuItemId = m.Id, ItemName = m.Name, Kind = "sale", Qty = -order.Qty,
                    UnitPrice = order.Price, RefId = s.Id, Note = "طلب من قائمة QR", CreatedAt = Clock.Now, CreatedBy = ctx.Current().FullName });
            }
            order.State = state; order.By = ctx.Current().FullName;
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(new { order.State });
        });
    }
    private static IQueryable<Session> Active(AppDb db, int id) => db.Sessions.Where(x => x.Id == id && (x.State == "running" || x.State == "paused"));
    private static string Hash(string pass) => Convert.ToHexString(SHA256.HashData(Convert.FromHexString(pass)));
    private static IResult Fail(string error, int status = 400) => Results.Json(new { error }, statusCode: status);
    private static IResult Denied() => Fail("طلبات المشروبات للكاشير المسؤول", 403);
    private static IResult Closed() => Fail("القائمة دي انتهت. اطلب كود جديد من الكاشير", 404);
}
