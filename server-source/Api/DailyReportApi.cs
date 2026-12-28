using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;
namespace CyberCafe.Api.Api;

public static class DailyReportApi
{
    public static void Map(WebApplication app) =>
        app.MapGet("/api/reports/day", async (HttpContext ctx, AppDb db) =>
        {
            if(ctx.CurrentShop()==null || !ctx.Can(Perms.Revenue))
                return Results.Json(new {error="تقرير المحل اليومي يحتاج صلاحية الإيراد"},statusCode:403);
            var now=Clock.Now;
            var day=ShopClock.Day(now);
            var start=ShopClock.StartOfDay(day);
            var bills=await db.Invoices.Where(i=>i.IssuedAt>=start && i.IssuedAt<=now).OrderBy(i=>i.IssuedAt).ThenBy(i=>i.Id).ToListAsync();
            var open=await db.Sessions.Include(s=>s.Items).Where(s=>s.State=="running" || s.State=="paused" || s.State=="ended").ToListAsync();
            var shifts=await db.Shifts.Where(s=>s.OpenedAt<=now && (s.ClosedAt==null || s.ClosedAt>=start)).OrderBy(s=>s.OpenedAt).ToListAsync();
            var expenses=await db.ShiftExpenses.Where(x=>x.At>=start && x.At<=now).SumAsync(x=>(long)x.Amount);
            return Results.Json(new {
                day, shop=ctx.CurrentShop()!.Name, generatedAt=Clock.Iso(now),
                invoiceCount=bills.Count, sales=bills.Sum(x=>(long)x.Total)/100m,
                time=bills.Sum(x=>(long)x.TimeAmount)/100m, items=bills.Sum(x=>(long)x.ItemsAmount)/100m,
                deferred=bills.Where(x=>x.PaymentMethod=="deferred").Sum(x=>(long)x.Total)/100m,
                cash=bills.Where(x=>x.PaymentMethod=="cash").Sum(x=>(long)x.Total)/100m,
                expenses=expenses/100m,
                outstanding=open.Sum(x=>(long)SessionCalc.TimeCharge(x,now)+SessionCalc.ItemsTotal(x))/100m,
                invoices=bills.Select(i=>new {i.Number,i.DeviceName,i.CashierName,at=ShopClock.Local(i.IssuedAt).ToString("HH:mm"),total=Money.Egp(i.Total),i.PaymentMethod}),
                shifts=shifts.Select(s=>new {s.Cashier,openedAt=ShopClock.Local(s.OpenedAt).ToString("yyyy-MM-dd HH:mm"),closedAt=s.ClosedAt is long end?ShopClock.Local(end).ToString("yyyy-MM-dd HH:mm"):null,durationSeconds=Math.Max(0,Math.Min(now,s.ClosedAt??now)-s.OpenedAt)})
            });
        });
}
