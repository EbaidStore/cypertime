using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;
namespace CyberCafe.Api.Api;

public record BookingReq(string? Customer, int? DeviceId, DateTimeOffset? StartAt, int? Minutes);
public static class BookingApi
{
    internal static Task<bool> Overlap(AppDb db,int deviceId,long start,long end,int? omit) => db.Bookings.AnyAsync(x=>x.DeviceId==deviceId && x.State=="reserved" && x.StartAt<end && x.EndAt>start && x.Id!=omit);
    public static void Map(WebApplication app)
    {
        var g=app.MapGroup("/api/bookings");
        g.MapGet("",async (HttpContext ctx,AppDb db)=>{
            if(!Allowed(ctx))return No();
            var now=Clock.Now;
            var data=await db.Bookings.Where(x=>x.State=="waiting" || x.State=="reserved" && x.EndAt>=now).OrderBy(x=>x.StartAt).ThenBy(x=>x.Id).Take(100).ToListAsync();
            var devices=await db.Devices.Where(x=>x.Active).OrderBy(x=>x.Name).Select(x=>new{x.Id,x.Name,x.DefaultMinutes}).ToListAsync();
            return Results.Json(new{items=data.Select(x=>new{x.Id,x.Customer,x.State,x.DeviceId,startAt=Clock.Iso(x.StartAt),endAt=Clock.Iso(x.EndAt),x.By}),devices});
        });
        g.MapPost("",async (BookingReq req,HttpContext ctx,AppDb db)=>{
            if(!Allowed(ctx))return No();
            var name=req.Customer?.Trim();
            if(string.IsNullOrEmpty(name)||name.Length>100)return Bad("اكتب اسم واحد للانتظار أو الحجز");
            var row=new Booking{Customer=name,CreatedAt=Clock.Now,By=ctx.Current().FullName};
            await using var tx=await db.Database.BeginTransactionAsync();await ShiftApi.LockAsync(db);
            if(await RouterShiftApi.Busy(db)) return RouterShiftApi.Blocked();
            if(req.DeviceId!=null||req.StartAt!=null||req.Minutes!=null){
                if(req.DeviceId is not int d||req.StartAt is not DateTimeOffset dt||req.Minutes is not (>=5 and <=600))return Bad("حدد الجهاز والمعاد والمدة");
                if(!await db.Devices.AnyAsync(x=>x.Id==d&&x.Active))return Bad("الجهاز مش موجود",404);
                var start=dt.ToUnixTimeSeconds();var end=start+req.Minutes.Value*60L;
                if(start<Clock.Now-60||start>Clock.Now+60*86400L)return Bad("اختار معاد خلال الستين يوم الجايين");
                if(await Overlap(db,d,start,end,null))return Bad("الجهاز محجوز في المعاد ده",409);
                var live=await db.Sessions.FirstOrDefaultAsync(x=>x.DeviceId==d&&(x.State=="running"||x.State=="paused"));
                if(live!=null && (live.State=="paused" || Clock.Now+SessionCalc.Remaining(live,Clock.Now)>start))return Bad("الجلسة الحالية ممكن تدخل على الحجز",409);
                row.DeviceId=d;row.StartAt=start;row.EndAt=end;row.State="reserved";
            }
            db.Bookings.Add(row);await db.SaveChangesAsync();await tx.CommitAsync();return Results.Json(new{row.Id});
        });
        g.MapPost("/{id:int}/cancel",async (int id,HttpContext ctx,AppDb db)=>{
            if(!Allowed(ctx))return No();
            await using var tx=await db.Database.BeginTransactionAsync();await ShiftApi.LockAsync(db);
            if(await RouterShiftApi.Busy(db)) return RouterShiftApi.Blocked();
            var row=await db.Bookings.SingleOrDefaultAsync(x=>x.Id==id&&(x.State=="reserved"||x.State=="waiting"));
            if(row==null)return Bad("الحجز مش موجود أو اتقفل",404);
            row.State="cancelled";await db.SaveChangesAsync();await tx.CommitAsync();return Results.Json(new{ok=true});
        });
    }
    static bool Allowed(HttpContext ctx)=>ctx.CurrentShop()!=null&&ctx.Can(Perms.Sessions);
    static IResult No()=>Bad("الحجوزات للكاشير المسؤول",403);
    static IResult Bad(string error,int status=400)=>Results.Json(new{error},statusCode:status);
}
