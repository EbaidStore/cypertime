using System.Globalization;
using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;
namespace CyberCafe.Api.Api;

public record PayrollReq(string? Kind, decimal? Amount, string? Month, string? Method, string? Note, string? RequestId);
public static class PayrollApi
{
    public static void Map(WebApplication app)
    {
        var g=app.MapGroup("/api/payroll");
        g.MapGet("",async (HttpContext ctx,AppDb db)=> {
            if(!Allowed(ctx))return Denied();
            var users=await db.Users.Where(x=>(x.Role=="cashier"||db.PayrollMoves.Any(m=>m.UserId==x.Id))).OrderBy(x=>x.FullName).ToListAsync();
            var totals=await db.PayrollMoves.GroupBy(x=>x.UserId).Select(x=>new {id=x.Key,balance=x.Sum(m=>m.Kind=="salary" ? (long)m.Amount : -(long)m.Amount)}).ToDictionaryAsync(x=>x.id,x=>x.balance);
            return Results.Json(users.Select(x=>new {x.Id,x.FullName,x.Active,balance=totals.GetValueOrDefault(x.Id)/100m}));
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
