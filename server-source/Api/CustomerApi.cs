using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api.Api;

public record CustomerReq(string? Name, string? Phone, decimal? CreditLimit);
public record CustomerMoveReq(string? RequestId, string? Kind, decimal? Amount, int? Minutes, int? InvoiceId, string? Method);

public static class CustomerApi
{
    internal static bool CanUse(HttpContext ctx) => ctx.CurrentShop() != null && ctx.Can(Perms.Invoices);
    internal static IResult Error(string text, int status = 400) => Results.Json(new { error = text }, statusCode: status);
    internal static IResult Forbidden() => Error("مش مسموح بحسابات العملاء", 403);
    private static object View(Customer c) => new { c.Id, c.Name, c.Phone, c.Points, balance = c.Balance / 100m,
        debt = c.Debt / 100m, creditLimit = Money.Egp(c.CreditLimit), prepaidMinutes = c.PrepaidSeconds / 60m };
    public static void Map(WebApplication app)
    {
        var g = app.MapGroup("/api/customers");
        g.MapGet("", async (string? q, AppDb db, HttpContext ctx) => {
            if (!CanUse(ctx)) return Forbidden();
            var query = db.Customers.AsQueryable();
            var term = q?.Trim();
            if (!string.IsNullOrEmpty(term)) query = query.Where(x => x.Name.Contains(term) || (x.Phone != null && x.Phone.Contains(term)));
            var rows = await query.OrderBy(c => c.Name).ThenBy(c => c.Id).Take(100).ToListAsync();
            return Results.Json(rows.Select(View));
        });
        g.MapGet("/{id:int}", async (int id, AppDb db, HttpContext ctx) => {
            if (!CanUse(ctx)) return Forbidden();
            var c = await db.Customers.SingleOrDefaultAsync(x => x.Id == id);
            if (c == null) return Error("العميل مش موجود", 404);
            var deferred = await db.Invoices.Where(i => i.CustomerId == id && i.PaymentMethod == "deferred" && i.DeferredPaid < i.Total)
                .OrderBy(i => i.Id).Select(i => new { i.Id, i.Number, total = i.Total / 100m, remaining = (i.Total - i.DeferredPaid) / 100m }).Take(100).ToListAsync();
            var moves = await db.CustomerMoves.Where(x => x.CustomerId == id).OrderByDescending(x => x.Id).Take(50).ToListAsync();
            return Results.Json(new { customer = View(c), deferred, moves = moves.Select(m => new { m.Id, m.Kind, m.Method, m.Points,
                amount = m.Amount / 100m, minutes = m.Seconds / 60m, m.By, at = Clock.Iso(m.At) }) });
        });
        g.MapPost("", (CustomerReq req, AppDb db, HttpContext ctx) => Save(null, req, db, ctx));
        g.MapPut("/{id:int}", (int id, CustomerReq req, AppDb db, HttpContext ctx) => Save(id, req, db, ctx));
        g.MapPost("/{id:int}/moves", async (int id, CustomerMoveReq req, AppDb db, HttpContext ctx) => {
            if (!CanUse(ctx)) return Forbidden();
            if (!Guid.TryParse(req.RequestId, out var key) || req.Kind is not ("topup" or "hours" or "settle") ||
                req.Method is not ("cash" or "wallet") || !Valid(req.Amount, req.Kind == "hours" ? 0 : 0.01m)) return Error("راجع بيانات التحصيل والمبلغ");
            var amount = Money.ToPiastres(req.Amount!.Value);
            var requestId = key.ToString("D");
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            var c = await db.Customers.SingleOrDefaultAsync(x => x.Id == id);
            if (c == null) return Error("العميل مش موجود", 404);
            var old = await db.CustomerMoves.SingleOrDefaultAsync(x => x.RequestId == requestId);
            if (old != null)
                return old.CustomerId == id && old.Kind == req.Kind && old.Amount == amount && old.Method == req.Method && old.InvoiceId == req.InvoiceId && old.Seconds == (req.Minutes ?? 0) * 60L
                    ? Results.Json(View(c)) : Error("العملية دي متسجلة ببيانات تانية", 409);
            var shift = await db.Shifts.SingleOrDefaultAsync(x => x.ClosedAt == null);
            if (shift == null || (shift.CashierId != ctx.Current().Id && !ctx.IsOwner())) return Error("افتح وردية باسم الكاشير قبل التحصيل", 409);
            if (req.Kind == "hours" && !ctx.IsOwner()) return Forbidden();
            if (req.Kind != "hours" && req.Minutes != null || req.Kind != "settle" && req.InvoiceId != null) return Error("بيانات التحصيل مش صحيحة");
            if (req.Kind == "hours" && req.Minutes is not (>= 1 and <= 60000)) return Error("اكتب عدد دقايق صحيح للباقة");
            if (req.Kind == "settle") {
                var invoice = await db.Invoices.SingleOrDefaultAsync(x => x.Id == req.InvoiceId && x.CustomerId == id && x.PaymentMethod == "deferred");
                if (invoice == null) return Error("الفاتورة الآجلة دي مش للعميل", 404);
                if (amount > invoice.Total - invoice.DeferredPaid) return Error("المبلغ أكبر من باقي الفاتورة", 409);
                invoice.DeferredPaid += amount;
                c.Debt -= amount;
            }
            if (req.Kind == "topup") c.Balance += amount;
            var seconds = (req.Minutes ?? 0) * 60L;
            if (req.Kind == "hours") c.PrepaidSeconds += seconds;
            db.CustomerMoves.Add(new CustomerMove { CustomerId = id, InvoiceId = req.InvoiceId, Kind = req.Kind, ShiftId = shift.Id,
                Method = req.Method, Amount = amount, Seconds = seconds, By = ctx.Current().FullName, At = Clock.Now, RequestId = requestId });
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(View(c));
        });
    }
    private static async Task<IResult> Save(int? id, CustomerReq req, AppDb db, HttpContext ctx)
    {
        if (!CanUse(ctx) || (id != null && !ctx.IsOwner())) return Forbidden();
        var name = req.Name?.Trim();
        if (string.IsNullOrEmpty(name) || name.Length > 100 || req.Phone?.Length > 40 || !Valid(req.CreditLimit ?? 0)) return Error("راجع الاسم والتليفون وحد الآجل");
        if (!ctx.IsOwner() && req.CreditLimit > 0) return Forbidden();
        await using var tx = await db.Database.BeginTransactionAsync();
        await ShiftApi.LockAsync(db);
        var c = id == null ? new Customer() : await db.Customers.SingleOrDefaultAsync(x => x.Id == id);
        if (c == null) return Error("العميل مش موجود", 404);
        c.Name = name; c.Phone = string.IsNullOrWhiteSpace(req.Phone) ? null : req.Phone.Trim();
        c.CreditLimit = Money.ToPiastres(req.CreditLimit ?? 0);
        if (id == null) db.Customers.Add(c);
        await db.SaveChangesAsync();
        await tx.CommitAsync();
        return Results.Json(View(c));
    }
    private static bool Valid(decimal? amount, decimal min = 0) => amount is decimal n && n >= min && n <= 1000000 && decimal.Round(n,2) == n;
}
