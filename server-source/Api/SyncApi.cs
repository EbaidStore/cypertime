using Microsoft.EntityFrameworkCore;
using CyberCafe.Api.Services;
namespace CyberCafe.Api.Api;

public static class SyncApi
{
    public const int PageSize=200;
    // Shared frontier is the smallest full-page tail. Rows above it can repeat but cannot be skipped.
    public static int? NextAfter(params int?[] tails) =>
        tails.Any(x=>x.HasValue) ? tails.Where(x=>x.HasValue).Min() : null;

    public static void Map(WebApplication app)
    {
        app.MapGet("/api/sync/pull", async (long? since, int? afterId, long? until, HttpContext ctx, AppDb db) =>
        {
            if (ctx.CurrentShop()==null || !ctx.Can(Perms.Sessions)) return Results.StatusCode(403);
            var now=Clock.Now;
            var s=Math.Clamp(since??0,0,now);
            var watermark=Math.Clamp(until??now,s,now);
            var after=Math.Max(0,afterId??0);

            var devices=await db.Devices.Where(d=>d.Active).OrderBy(d=>d.SortOrder).ThenBy(d=>d.Id).ToListAsync();
            var sessions=await db.Sessions.Include(x=>x.Items)
                .Where(x=>x.State=="running"||x.State=="paused"||x.State=="ended").OrderBy(x=>x.Id).ToListAsync();
            var menu=await db.MenuItems.Where(x=>x.UpdatedAt>=s && x.UpdatedAt<=watermark && x.Id>after)
                .OrderBy(x=>x.Id).Take(PageSize+1)
                .Select(m=>new {m.Id,m.Name,m.Category,price=Money.Egp(m.Price),m.Stock,m.LowStockAt,m.Active,m.Emoji,m.SortOrder,m.UpdatedAt}).ToListAsync();
            var owner=ctx.IsOwner();
            var customers=await db.Customers.Where(c=>owner && c.UpdatedAt>=s && c.UpdatedAt<=watermark && c.Id>after)
                .OrderBy(c=>c.Id).Take(PageSize+1)
                .Select(c=>new {c.Id,c.Name,c.Phone,creditLimit=Money.Egp(c.CreditLimit),balance=Money.Egp(c.Balance),debt=Money.Egp(c.Debt),c.PrepaidSeconds,c.Points,c.UpdatedAt}).ToListAsync();
            // Never sync credentials, invitation codes, Wi-Fi vouchers or private settings.
            string[] allowed={"shopName","defaultMinutes","hourlyRate","powerAction"};
            var settings=await db.Settings.Where(x=>allowed.Contains(x.Key) && x.UpdatedAt>=s && x.UpdatedAt<=watermark)
                .Select(x=>new {x.Key,x.Value,x.UpdatedAt}).ToListAsync();
            var userId=ctx.Current().Id;
            var shifts=await db.Shifts.Where(x=>(owner||x.CashierId==userId) && x.UpdatedAt>=s && x.UpdatedAt<=watermark && x.Id>after)
                .OrderBy(x=>x.Id).Take(PageSize+1).ToListAsync();
            var next=NextAfter(menu.Count>PageSize ? menu[PageSize-1].Id:null,
                               customers.Count>PageSize ? customers[PageSize-1].Id:null,
                               shifts.Count>PageSize ? shifts[PageSize-1].Id:null);
            return Results.Json(new {
                ok=true, serverTime=now, cursor=next.HasValue?s:watermark, until=watermark, nextAfterId=next,
                devices=devices.Select(d=>Dto.Device(d,sessions.FirstOrDefault(x=>x.DeviceId==d.Id),now)),
                menu=menu.Take(PageSize),settings,customers=customers.Take(PageSize),shifts=shifts.Take(PageSize)
            });
        });
    }
}
