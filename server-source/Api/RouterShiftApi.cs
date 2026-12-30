using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;
using System.Text.Json;
namespace CyberCafe.Api.Api;

// An exclusive, pre-authorised drawer. Only a single immutable batch releases it.
// The tenant-scoped setting survives a restart. No relay keys in the reservation.
public static class RouterShiftApi
{
    const string Slot = "routerShiftV1";
    public record Begin(Guid Ticket);
    public record Product(int Id,string Name,int Price,int Stock);
    public record Price(int Id,string Name,string Type,int Single,int? Double,int? Multi,int DefaultMinutes);
    public record Permit(Guid Ticket,int ShiftId,int UserId,long Since,long Until,Price[] Devices,Product[] Menu);
    public record Sale(int DeviceId,long Start,int Minutes,bool Open,string Label,long? PaidAt,int Total,
                       Dictionary<int,int>? Items,long? MultiAt);
    public record Batch(Guid Ticket,int ShiftId,List<Sale>? Sales);
    static IResult Fail(string error,int status=409) => Results.Json(new {error},statusCode:status);
    public static Task<bool> Busy(AppDb db) => db.Settings.AnyAsync(x=>x.Key==Slot);
    public static IResult Blocked() => Fail("المحل شغال على الراوتر. زامن من جهاز الوردية الأول.");
    static bool Allowed(HttpContext c) => c.CurrentShop()!=null && c.Can(Perms.Sessions) && c.Can(Perms.Invoices);
    static bool Eligible(Device d) => d.Active && (d.IsVirtual || d.Type is "billiard" or "pingpong" or "foosball" or "racing" or "cafe" ||
        (d.Type=="ps4" && d.PairedAt!=null && d.HeartbeatsEnabled && d.RelayKey!=null));
    public static void Map(WebApplication app)
    {
        app.MapPost("/api/router/begin",async (Begin req,HttpContext ctx,AppDb db,LicenseGuard license) => {
            if(!Allowed(ctx) || req.Ticket==Guid.Empty) return Fail("راجع صلاحيات الجلسات والفواتير",403);
            if(!license.Current().CanStartSessions) return Fail("راجع اشتراك المحل",402);
            await using var tx=await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            var uid=ctx.Current().Id;
            var shift=await db.Shifts.SingleOrDefaultAsync(s=>s.ClosedAt==null && s.CashierId==uid);
            if(shift==null) return Fail("افتح وردية باسمك الأول");
            var existing=await db.Settings.SingleOrDefaultAsync(x=>x.Key==Slot);
            var now=Clock.Now;
            var ds=(await db.Devices.Where(d=>d.Active).OrderBy(d=>d.SortOrder).ThenBy(d=>d.Id).ToListAsync()).Where(Eligible).ToArray();
            var links=ds.Where(d=>!d.IsVirtual && d.Type=="ps4").Select(d=>new {id=d.Id,ip=d.Ip,key=d.RelayKey}).ToArray();
            Permit grant;
            if(existing!=null) {
                grant=JsonSerializer.Deserialize<Permit>(existing.Value)!;
                if(grant.UserId!=uid || grant.ShiftId!=shift.Id || grant.Ticket!=req.Ticket) return Blocked();
            } else {
                if(await db.IdempotencyKeys.AnyAsync(x=>x.RequestId==req.Ticket.ToString("D"))) return Fail("التسليم مسجّل بالفعل");
                if(links.Length==0) return Fail("اربط PS4 بالمحل وأكّد الاتصال قبل تجهيز وضع الراوتر");
                if(await db.Sessions.AnyAsync(s=>s.State=="running" || s.State=="paused" || s.State=="ended"))
                    return Fail("ابدأ وضع الراوتر قبل فتح أي جلسة وبعد تحصيل الجلسات السابقة");
                var until=now+12*3600;
                if(await db.Bookings.AnyAsync(x=>x.State=="reserved" && x.StartAt<until && x.EndAt>now))
                    return Fail("فيه حجز مؤكد خلال فترة العمل المحلي");
                var menu=ctx.Can(Perms.Items)?await db.MenuItems.Where(m=>m.Active && m.Stock>0)
                    .Select(m=>new Product(m.Id,m.Name,m.Price,m.Stock)).ToArrayAsync():Array.Empty<Product>();
                grant=new(req.Ticket,shift.Id,uid,now,until,
                    ds.Select(d=>new Price(d.Id,d.Name,d.Type,d.HourlyRate,d.DoubleRate,d.MultiRate,d.DefaultMinutes)).ToArray(),menu);
                db.Settings.Add(new Setting{Key=Slot,Value=JsonSerializer.Serialize(grant)});
                foreach(var d in ds.Where(d=>d.RelayKey!=null)){
                    d.RelayWriterId=null; d.RelayWriterUntil=null; d.RelaySeenAt=null; d.Online=false;
                }
                await db.SaveChangesAsync();
            }
            await tx.CommitAsync();
            return Results.Json(new {grant,links,now,shopId=db.TenantId});
        });
        app.MapPost("/api/router/{id:int}/standby",async (int id,HttpContext ctx,AppDb db) => {
            if(!ctx.IsOwner())return Fail("خمول الجهاز للمدير فقط",403);
            await using var tx=await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if(await Busy(db))return Blocked();
            var d=await db.Devices.SingleOrDefaultAsync(x=>x.Id==id && x.Active && x.Type=="ps4" && !x.IsVirtual && x.RelayKey!=null);
            if(d==null || d.PairedAt==null)return Fail("راجع الربط المحلي");
            if(await db.Sessions.AnyAsync(x=>x.DeviceId==id && (x.State=="running"||x.State=="paused"||x.State=="ended")))
                return Fail("حصّل الجلسة الأول");
            d.HeartbeatsEnabled=false; d.RelaySeenAt=null; d.RelayWriterId=null;
            d.RelayWriterUntil=null; d.Online=false; d.InputLockReportedAt=null; d.Controllers=null;
            db.ConsoleEvents.Add(new ConsoleEvent{ShopId=d.ShopId,DeviceId=id,Type="heartbeats_off",Detail=ctx.Current().FullName,At=Clock.Now});
            await db.SaveChangesAsync();await tx.CommitAsync();
            return Results.Json(new {id,ip=d.Ip,key=d.RelayKey});
        });
        app.MapPost("/api/router/{id:int}/wake",async (int id,HttpContext ctx,AppDb db)=>{
            if(!ctx.IsOwner())return Fail("إعادة الاتصال للمدير فقط",403);
            await using var tx=await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if(await Busy(db))return Blocked();
            var d=await db.Devices.SingleOrDefaultAsync(x=>x.Id==id && x.Active && x.Type=="ps4" && !x.IsVirtual && x.RelayKey!=null);
            if(d==null || d.HeartbeatsEnabled)return Fail("راجع حالة الربط وحدّث القائمة");
            d.HeartbeatsEnabled=true;
            db.ConsoleEvents.Add(new ConsoleEvent{ShopId=d.ShopId,DeviceId=id,Type="heartbeats_on",Detail=ctx.Current().FullName,At=Clock.Now});
            await db.SaveChangesAsync();await tx.CommitAsync();
            return Results.Json(new {ok=true});
        });
        app.MapPost("/api/router/finish",Finish);
    }

    static async Task<IResult> Finish(Batch req,HttpContext ctx,AppDb db)
    {
        if(!Allowed(ctx)) return Fail("راجع صلاحيات الحساب",403);
        if(req.Ticket==Guid.Empty || req.Sales==null || req.Sales.Count>1000) return Fail("راجع كشف الوردية",400);
        await using var tx=await db.Database.BeginTransactionAsync();
        await ShiftApi.LockAsync(db);
        var who=ctx.Current();
        var digest=Idem.ForRequest("router_settle",new {who.Id,req});
        if(await Idem.SeenAsync(db,req.Ticket.ToString("D"),digest))
            return Results.Json(new {ok=true,ticket=req.Ticket,replayed=true});
        var row=await db.Settings.SingleOrDefaultAsync(x=>x.Key==Slot);
        if(row==null) return Fail("مفيش وردية محجوزة للمزامنة");
        var p=JsonSerializer.Deserialize<Permit>(row.Value)!;
        if(p.UserId!=who.Id || p.Ticket!=req.Ticket || p.ShiftId!=req.ShiftId ||
            !await db.Shifts.AnyAsync(s=>s.Id==req.ShiftId && s.ClosedAt==null && s.CashierId==who.Id)) return Blocked();
        var now=Clock.Now;
        if(await db.Sessions.AnyAsync(s=>s.State=="running" || s.State=="paused" || s.State=="ended"))
            return Fail("فيه جلسات متعارضة. احتفظ بالكشف وراجع المدير.");
        var devices=await db.Devices.ToDictionaryAsync(d=>d.Id);
        var menu=await db.MenuItems.ToDictionaryAsync(m=>m.Id);
        var ends=new Dictionary<int,long>();
        foreach(var sale in req.Sales) {
            if(sale==null || !devices.TryGetValue(sale.DeviceId,out var d))return Fail("راجع رقم الجهاز");
            var price=p.Devices.SingleOrDefault(v=>v.Id==d.Id);
            if(price==null || !Eligible(d) || sale.Start<p.Since || sale.Start>=p.Until || sale.Start>now+60 ||
                sale.Start<ends.GetValueOrDefault(d.Id) || sale.Minutes is <1 or >1440 ||
                (!sale.Open && sale.Minutes>600) || (sale.Open && sale.Minutes!=1440) ||
                (sale.PaidAt is long paid && (paid<sale.Start || paid>now+60 || paid>p.Until)))
                return Fail("راجع وقت الجلسة أو تداخل الحسابات");
            if(sale.PaidAt==null && (!ctx.Can(Perms.Sessions) || now>=p.Until || sale.Start>now || sale.Start+sale.Minutes*60<=now))return Fail("حصّل الجلسات المنتهية قبل المزامنة");
            ends[d.Id]=sale.PaidAt??long.MaxValue;
            var rate=sale.Label switch {"عادي"=>price.Single,"زوجي"=>price.Double,"مالتي"=>price.Multi,"طلبات" when d.Type=="cafe"=>0,_=>null};
            if(rate==null || (d.Type!="cafe" && rate<=0) || (d.Type=="cafe" && sale.Label!="طلبات"))return Fail("راجع سعر الجهاز");
            var at=sale.PaidAt??now;
            var s=new Session{DeviceId=d.Id,StartedAt=sale.Start,PlannedMinutes=sale.Minutes,OpenTime=sale.Open,
                PlayLabel=sale.Label,Rate=rate.Value,OpenedBy=who.FullName,State="running"};
            if(sale.MultiAt is long upgrade) {
                if(d.Type!="ps4" || price.Multi is not int multi || multi<=rate.Value || upgrade<sale.Start ||
                    upgrade>at || upgrade>=sale.Start+sale.Minutes*60) return Fail("توقيت المالتي غير صحيح");
                SessionCalc.ChangeRate(s,upgrade,multi,"مالتي");
            }
            db.Sessions.Add(s);
            await db.SaveChangesAsync();
            long extra=0;
            foreach(var (id,q) in sale.Items??new Dictionary<int,int>()) {
                var m=p.Menu.SingleOrDefault(x=>x.Id==id);
                if(m==null || q<1 || q>m.Stock || !menu.TryGetValue(id,out var current) || current.Stock<q)
                    return Fail("مخزون المشروبات مش كفاية. راجع المخزن وأعد المزامنة.");
                extra+=(long)q*m.Price;
                if(extra>100000000) return Fail("قيمة الطلبات كبيرة");
                current.Stock-=q;
                s.Items.Add(new SessionItem{MenuItemId=id,Name=m.Name,UnitPrice=m.Price,Qty=q,AddedAt=at,AddedBy=who.FullName});
                db.StockMoves.Add(new StockMove{MenuItemId=id,ItemName=m.Name,Kind="sale",Qty=-q,UnitPrice=m.Price,
                    Note=$"جلسة محلية {s.Id}",RefId=s.Id,CreatedAt=at,CreatedBy=who.FullName});
            }
            if(sale.PaidAt!=null) {
                SessionCalc.End(s,at);
                s.State="closed";
                var time=SessionCalc.TimeCharge(s,at);
                var seconds=(int)SessionCalc.BillableSeconds(s,at);
                if(sale.Total!=time+extra)return Fail("مبلغ التحصيل مختلف عن الوقت والأسعار المحفوظة");
                var bill=new Invoice{SessionId=s.Id,ShiftId=p.ShiftId,DeviceId=d.Id,DeviceName=price.Name,IssuedAt=at,
                    Day=ShopClock.Day(at),Seconds=seconds,TimeAmount=time,ItemsAmount=(int)extra,Total=sale.Total,
                    PaymentMethod="cash",CashierName=who.FullName};
                if(d.Type!="cafe")bill.Lines.Add(new InvoiceLine{Description=$"وقت لعب محلي - {price.Name}",Qty=1,UnitPrice=time,Total=time});
                foreach(var item in s.Items) bill.Lines.Add(new InvoiceLine{Description=item.Name,Qty=item.Qty,UnitPrice=item.UnitPrice,Total=item.Qty*item.UnitPrice});
                db.Invoices.Add(bill);
                await db.SaveChangesAsync();
                bill.Number=$"INV-{ShopClock.Local(at):yyyyMMdd}-{bill.Id:D4}";
                s.InvoiceId=bill.Id;
            }
            SessionAudit.Add(db,s,sale.PaidAt==null?"router_running":"router_cash",ctx);
            await db.SaveChangesAsync();
        }
        db.Settings.Remove(row);
        await db.SaveChangesAsync();
        await tx.CommitAsync();
        return Results.Json(new {ok=true,ticket=req.Ticket});
    }
}
