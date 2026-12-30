using System.Globalization;
using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;
namespace CyberCafe.Api.Api;

public record AttendanceReq(string? Date,string? Status);
public record PayrollReq(string? Kind, decimal? Amount, string? Month, string? Method, string? Note, string? RequestId);
public static class PayrollApi
{
    public static void Map(WebApplication app)
    {
        var g=app.MapGroup("/api/payroll");
        g.MapGet("",async (string? month,HttpContext ctx,AppDb db)=> {
            if(!Allowed(ctx))return Denied();
            var now=Clock.Now;
            var today=DateOnly.FromDateTime(ShopClock.Local(now).Date);
            var first=new DateOnly(today.Year,today.Month,1);
            if (month!=null && (!DateOnly.TryParseExact(month+"-01","yyyy-MM-dd",CultureInfo.InvariantCulture,DateTimeStyles.None,out first)
                || first>today || first.Year<2000)) return Fail("راجع الشهر");
            static string Day(DateOnly d)=> d.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
            var start=ShopClock.StartOfDay(Day(first));
            var end=Math.Min(now+1,ShopClock.StartOfDay(Day(first.AddMonths(1))));
            var prefix="attendance."+Day(first)[..7]+"-";
            var marks=await db.Settings.Where(x=>x.Key.StartsWith(prefix)).ToDictionaryAsync(x=>x.Key,x=>x.Value);
            var users=await db.Users.Where(x=>(x.Role=="cashier"||db.PayrollMoves.Any(m=>m.UserId==x.Id))).OrderBy(x=>x.FullName).ThenBy(x=>x.Id).ToListAsync();
            var totals=await db.PayrollMoves.GroupBy(x=>x.UserId).Select(x=>new {id=x.Key,balance=x.Sum(m=>m.Kind=="salary" ? (long)m.Amount : -(long)m.Amount)}).ToDictionaryAsync(x=>x.id,x=>x.balance);
            var ranges=(await db.Shifts.Where(x=>x.OpenedAt<end && (x.ClosedAt==null || x.ClosedAt>start))
                .Select(x=>new {x.CashierId,x.OpenedAt,x.ClosedAt}).ToListAsync()).ToLookup(x=>x.CashierId);
            var period=Day(first)[..7];
            var moves=(await db.PayrollMoves.Where(x=>x.Kind=="salary" ? x.Month==period : x.At>=start && x.At<end)
                .Select(x=>new {x.UserId,x.Amount,x.Kind}).ToListAsync()).ToLookup(x=>x.UserId);
            return Results.Json(users.Select(u=>{
                var days=new List<object>();
                int present=0,absent=0,leave=0;
                long seconds=0;
                for(var day=first;day.Month==first.Month && day<=today;day=day.AddDays(1)) {
                    var date=Day(day);
                    var a=ShopClock.StartOfDay(date);
                    var b=ShopClock.StartOfDay(Day(day.AddDays(1)));
                    if(b<=u.CreatedAt) continue;
                    var shifts=ranges[u.Id].Where(s=>s.OpenedAt<b && (s.ClosedAt??now+1)>a).ToArray();
                    var duration=shifts.Sum(s=>Math.Max(0L,Math.Min(s.ClosedAt??now,b)-Math.Max(a,s.OpenedAt)));
                    seconds+=duration;
                    var status=shifts.Length>0 ? "shift" : marks.GetValueOrDefault("attendance."+date+"."+u.Id,"unset");
                    if(status is "shift" or "present") present++;
                    if(status=="absent") absent++;
                    if(status=="leave") leave++;
                    days.Add(new {date,status,seconds=duration,
                        firstIn=shifts.Length==0?null:ShopClock.Local(Math.Max(a,shifts.Min(s=>s.OpenedAt))).ToString("HH:mm"),
                        lastOut=shifts.Length==0?null:shifts.Any(s=>s.ClosedAt==null)&&day==today?"مفتوحة":ShopClock.Local(Math.Min(b,shifts.Max(s=>s.ClosedAt??now))).ToString("HH:mm")});
                }
                decimal Amount(string kind)=>moves[u.Id].Where(x=>x.Kind==kind).Sum(x=>(long)x.Amount)/100m;
                return new {u.Id,u.FullName,u.Active,balance=totals.GetValueOrDefault(u.Id)/100m,
                    period,days,present,absent,leave,seconds,salary=Amount("salary"),advance=Amount("advance"),paid=Amount("payout")};
            }).ToList());
        });
        g.MapPost("/{id:int}/attendance",async (int id,AttendanceReq req,HttpContext ctx,AppDb db)=>{
            if(!Allowed(ctx))return Denied();
            if(req.Status is not ("present" or "absent" or "leave" or "unset") ||
               !DateOnly.TryParseExact(req.Date,"yyyy-MM-dd",CultureInfo.InvariantCulture,DateTimeStyles.None,out var day) ||
               day.Year<2000 || day>DateOnly.FromDateTime(ShopClock.Local(Clock.Now).Date)) return Fail("راجع التاريخ والحالة");
            await using var tx=await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            var a=ShopClock.StartOfDay(req.Date!);
            var b=ShopClock.StartOfDay(day.AddDays(1).ToString("yyyy-MM-dd",CultureInfo.InvariantCulture));
            if(!await db.Users.AnyAsync(x=>x.Id==id&&x.Role=="cashier"&&x.CreatedAt<b))return Fail("راجع الموظف وتاريخ الانضمام");
            if(await db.Shifts.AnyAsync(x=>x.CashierId==id && x.OpenedAt<b && (x.ClosedAt==null || x.ClosedAt>a)))
                return Fail("الحضور مسجل من الوردية",409);
            var key="attendance."+req.Date+"."+id;
            var row=await db.Settings.SingleOrDefaultAsync(x=>x.Key==key);
            if(row==null) db.Settings.Add(new Setting{Key=key,Value=req.Status!}); else row.Value=req.Status!;
            await db.SaveChangesAsync(); await tx.CommitAsync();
            return Results.Json(new {ok=true});
        });
        g.MapGet("/{id:int}",async (int id,HttpContext ctx,AppDb db)=> {
            if(!Allowed(ctx))return Denied();
            var user=await db.Users.SingleOrDefaultAsync(x=>x.Id==id&&(x.Role=="cashier"||db.PayrollMoves.Any(m=>m.UserId==x.Id)));
            if(user==null)return Fail("الموظف مش موجود",404);
            var q=db.PayrollMoves.Where(x=>x.UserId==id);
            var rows=await q.OrderByDescending(x=>x.Id).Take(100).ToListAsync();
            var balance=await q.SumAsync(x=>x.Kind=="salary"?(long)x.Amount:-(long)x.Amount);
            return Results.Json(new {user.FullName, balance=balance/100m, rows=rows.Select(x=>new {x.Kind,x.Method,x.Month,amount=Money.Egp(x.Amount),x.Note,x.By,at=Clock.Iso(x.At)})});
        });
        g.MapPost("/{id:int}",async (int id,PayrollReq req,HttpContext ctx,AppDb db)=> {
            if(!Allowed(ctx))return Denied();
            if(req.Kind is not ("salary" or "advance" or "payout") || req.Amount is not decimal n || n<0.01m || n>1000000m || decimal.Round(n,2)!=n || !Guid.TryParse(req.RequestId,out var key) || req.Note?.Length>240)
                return Fail("راجع نوع الحركة والمبلغ");
            var salary=req.Kind=="salary";
            if(salary && (!DateTime.TryParseExact(req.Month,"yyyy-MM",CultureInfo.InvariantCulture,DateTimeStyles.None,out _) || req.Method!=null) ||
                !salary && (req.Month!=null || req.Method is not ("cash" or "wallet"))) return Fail("راجع شهر المرتب أو طريقة الصرف");
            var requestId=key.ToString("D");var amount=Money.ToPiastres(n);
            await using var tx=await db.Database.BeginTransactionAsync();await ShiftApi.LockAsync(db);
            var prior=await db.PayrollMoves.SingleOrDefaultAsync(x=>x.RequestId==requestId);
            if(prior!=null)return prior.UserId==id&&prior.Kind==req.Kind&&prior.Amount==amount&&prior.Month==req.Month&&prior.Method==req.Method
                ? Results.Json(new {ok=true}) : Fail("الحركة دي اتسجلت ببيانات تانية",409);
            if(!await db.Users.AnyAsync(x=>x.Id==id&&(x.Role=="cashier"||db.PayrollMoves.Any(m=>m.UserId==x.Id))))return Fail("الموظف مش موجود",404);
            var q=db.PayrollMoves.Where(x=>x.UserId==id);
            if(salary && await q.AnyAsync(x=>x.Kind=="salary"&&x.Month==req.Month))return Fail("مرتب الشهر ده اتسجل قبل كده",409);
            if(req.Kind=="payout" && await q.SumAsync(x=>x.Kind=="salary"?(long)x.Amount:-(long)x.Amount)<amount)return Fail("المبلغ أكبر من المستحق. استخدم سلفة لو ده المقصود",409);
            var shift=salary ? null : await db.Shifts.SingleOrDefaultAsync(x=>x.ClosedAt==null);
            if(req.Method=="cash"&&shift==null)return Fail("افتح وردية قبل الصرف النقدي",409);
            db.PayrollMoves.Add(new PayrollMove {UserId=id,ShiftId=shift?.Id,Kind=req.Kind,Method=req.Method,Month=req.Month,Amount=amount,
                Note=req.Note?.Trim(),By=ctx.Current().FullName,At=Clock.Now,RequestId=requestId});
            await db.SaveChangesAsync();await tx.CommitAsync();return Results.Json(new {ok=true});
        });
    }
    static bool Allowed(HttpContext c)=>c.IsOwner()&&c.CurrentShop()!=null;
    static IResult Denied()=>Fail("المرتبات لصاحب المحل بس",403);
    static IResult Fail(string error,int status=400)=>Results.Json(new {error},statusCode:status);
}
