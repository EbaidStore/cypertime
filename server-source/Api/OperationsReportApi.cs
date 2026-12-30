using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;
namespace CyberCafe.Api.Api;

public static class OperationsReportApi
{
    public static void Map(WebApplication app)=>app.MapGet("/api/reports/operations",async (int? days,HttpContext ctx,AppDb db)=> {
        if(ctx.CurrentShop()==null || !ctx.Can(Perms.Revenue))return Results.Json(new {error="التقارير لصاحب المحل أو المسؤول عنها"},statusCode:403);
        var span=Math.Clamp(days??7,1,60);
        var today=DateOnly.FromDateTime(ShopClock.Local(Clock.Now).Date);
        var from=today.AddDays(1-span).ToString("yyyy-MM-dd",System.Globalization.CultureInfo.InvariantCulture);
        var start=ShopClock.StartOfDay(from);
        var bills=await db.Invoices.Where(x=>x.IssuedAt>=start).Select(x=>new {x.Total,x.ItemsAmount,x.TimeAmount,x.Seconds,x.IssuedAt,x.DeviceName,x.DeviceId,x.PaymentMethod,x.DeferredPaid}).ToListAsync();
        var expenses=await db.ShiftExpenses.Where(x=>x.At>=start).SumAsync(x=>(long)x.Amount);
        var salaries=await db.PayrollMoves.Where(x=>x.At>=start&&x.Kind=="salary").SumAsync(x=>(long)x.Amount);
        var purchases=await db.Purchases.Where(x=>x.CreatedAt>=start).SumAsync(x=>(long)x.Total);
        decimal? drawer = null;
        var shift = await db.Shifts.SingleOrDefaultAsync(x=>x.ClosedAt==null);
        if (shift != null && (ctx.IsOwner() || (ctx.Can(Perms.Invoices) && ctx.Current().Id==shift.CashierId))) {
            var (cashSales, _, costs) = await ShiftApi.Totals(db,shift);
            drawer = (shift.OpeningCash + cashSales - costs)/100m;
        }
        var gross=bills.Sum(x=>(long)x.Total);
        var hour=bills.GroupBy(x=>ShopClock.Local(x.IssuedAt).Hour).OrderByDescending(x=>x.Count()).ThenBy(x=>x.Key).Select(x=>new {hour=x.Key,invoices=x.Count()});
        var devices=bills.GroupBy(x=>x.DeviceId).Select(x=>new {name=x.OrderByDescending(y=>y.IssuedAt).First().DeviceName,seconds=x.Sum(y=>(long)y.Seconds),
            total=x.Sum(y=>(long)y.Total)/100m,time=x.Sum(y=>(long)y.TimeAmount)/100m}).OrderByDescending(x=>x.total);
        var openDebt=await db.Customers.SumAsync(x=>x.Debt);
        var shortages=await db.MenuItems.CountAsync(x=>x.Active&&x.Stock<=x.LowStockAt);
        return Results.Json(new {from,through=today.ToString("yyyy-MM-dd",System.Globalization.CultureInfo.InvariantCulture), sales=gross/100m,
            play=bills.Sum(x=>(long)x.TimeAmount)/100m, food=bills.Sum(x=>(long)x.ItemsAmount)/100m,
            cash=bills.Where(x=>x.PaymentMethod=="cash").Sum(x=>(long)x.Total)/100m,
            wallet=bills.Where(x=>x.PaymentMethod=="wallet").Sum(x=>(long)x.Total)/100m,
            deferred=bills.Where(x=>x.PaymentMethod=="deferred").Sum(x=>(long)x.Total)/100m,
            prepaid=bills.Where(x=>x.PaymentMethod=="prepaid" || x.PaymentMethod=="prepaid_hours").Sum(x=>(long)x.Total)/100m,
            drawer, invoiceCount=bills.Count,
            postedExpenses=expenses/100m, accruedPay=salaries/100m, stockPurchases=purchases/100m,
            operatingEstimate=(gross-expenses-salaries-purchases)/100m,openDebt=openDebt/100m,shortages,devices,hour});
    });
}
