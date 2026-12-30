using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api.Api;

public record OpenShiftReq(decimal? OpeningCash);
public record ExpenseReq(decimal? Amount, string? Description, string? RequestId = null);
public record CountItemReq(string? Name, string? Kind, int? MenuItemId, int? Expected, bool? Active);
public record CountReq(int Id, int Actual, int Expected);
public record CloseShiftReq(decimal? ActualCash, string? Note, List<CountReq>? Counts, long? ExpectedCashPiastres);

public static class ShiftApi
{
    // Serialize cash-drawer operations across processes via the tenant row, inside a transaction.
    internal static Task LockAsync(AppDb db) => db.Database.ExecuteSqlInterpolatedAsync(
        $"UPDATE \"Shops\" SET \"Id\" = \"Id\" WHERE \"Id\" = {db.TenantId}");

    public static void Map(WebApplication app)
    {
        var g = app.MapGroup("/api/shifts");
        g.MapGet("", async (HttpContext ctx, AppDb db) =>
        {
            if (!CanOperate(ctx)) return Denied();
            var q = db.Shifts.AsQueryable();
            if (!ctx.IsOwner()) q = q.Where(x => x.CashierId == ctx.Current().Id || x.ClosedAt == null);
            var shifts = await q.OrderByDescending(x => x.Id).Take(50).ToListAsync();
            return Results.Json(shifts.Select(s => new { s.Id, s.Cashier, durationSeconds = Math.Max(0,(s.ClosedAt??Clock.Now)-s.OpenedAt), openedAt = Clock.Iso(s.OpenedAt), closedAt = Clock.Iso(s.ClosedAt),
                expectedCash = s.ExpectedCash / 100m, actualCash = s.ActualCash / 100m }));
        });

        g.MapGet("/{id:int}", async (int id, HttpContext ctx, AppDb db) =>
        {
            if (!CanOperate(ctx)) return Denied();
            var shift = await db.Shifts.SingleOrDefaultAsync(s => s.Id == id);
            if (shift == null) return Invalid("الوردية مش موجودة", 404);
            if (!CanManage(ctx, shift)) return Denied();
            var expenses = await db.ShiftExpenses.Where(x => x.ShiftId == id).OrderByDescending(x => x.Id).ToListAsync();
            var totals = shift.ClosedAt == null ? await Totals(db, shift) : (shift.CashSales ?? 0, shift.OtherSales ?? 0, shift.ExpenseTotal ?? 0);
            var expected = shift.ExpectedCash ?? shift.OpeningCash + totals.Item1 - totals.Item3;
            IEnumerable<object> counts;
            if (shift.ClosedAt == null)
                counts = (await Checklist(db)).Select(x => new { x.Id, x.Name, x.Kind, x.Expected });
            else
                counts = (await db.ShiftCounts.Where(x => x.ShiftId == id).OrderBy(x => x.Id).ToListAsync())
                    .Select(x => new { x.Id, x.Name, x.Kind, x.Expected, x.Actual, variance = x.Actual - x.Expected });
            return Results.Json(new { shift.Id, shift.Cashier, durationSeconds = Math.Max(0,(shift.ClosedAt??Clock.Now)-shift.OpenedAt), openedAt = Clock.Iso(shift.OpenedAt), closedAt = Clock.Iso(shift.ClosedAt), shift.ClosedBy, shift.CloseNote,
                openingCash = Money.Egp(shift.OpeningCash), expectedCash = expected / 100m, expectedCashPiastres = expected,
                actualCash = shift.ActualCash / 100m, cashVariance = (shift.ActualCash - expected) / 100m,
                cashSales = totals.Item1 / 100m, otherSales = totals.Item2 / 100m, expenseTotal = totals.Item3 / 100m,
                counts, expenses = expenses.Select(x => new { x.Id, x.Description, amount = Money.Egp(x.Amount), x.By, at = Clock.Iso(x.At) }) });
        });

        g.MapPost("/open", async (OpenShiftReq req, HttpContext ctx, AppDb db) =>
        {
            if (!CanOperate(ctx)) return Denied();
            if (!ValidMoney(req.OpeningCash)) return Invalid("اكتب مبلغ بداية الوردية بالجنيه");
            await using var tx = await db.Database.BeginTransactionAsync();
            await LockAsync(db);
            if (await db.Shifts.AnyAsync(s => s.ClosedAt == null)) return Invalid("فيه وردية مفتوحة بالفعل", 409);
            var shift = new Shift { Cashier = ctx.Current().FullName, CashierId = ctx.Current().Id,
                OpeningCash = Money.ToPiastres(req.OpeningCash!.Value), OpenedAt = Clock.Now };
            db.Shifts.Add(shift);
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(new { shift.Id });
        });

        g.MapPost("/{id:int}/expenses", async (int id, ExpenseReq req, HttpContext ctx, AppDb db) =>
        {
            if (!CanOperate(ctx)) return Denied();
            var description = req.Description?.Trim();
            if (!ValidMoney(req.Amount, 0.01m) || string.IsNullOrEmpty(description) || description.Length > 180)
                return Invalid("اكتب مبلغ المصروف وسبب واضح");
            await using var tx = await db.Database.BeginTransactionAsync();
            await LockAsync(db);
            var shift = await db.Shifts.SingleOrDefaultAsync(s => s.Id == id && s.ClosedAt == null);
            if (shift == null) return Invalid("الوردية مش مفتوحة", 409);
            if (!CanManage(ctx, shift)) return Denied();
            if(req.RequestId!=null && !Guid.TryParse(req.RequestId,out _)) return Invalid("معرّف العملية غير صالح");
            if(await Idem.SeenAsync(db,req.RequestId,Idem.ForRequest("expense:"+id,new {amount=Money.ToPiastres(req.Amount!.Value),description}))) return Results.Json(new {ok=true,replayed=true});
            db.ShiftExpenses.Add(new ShiftExpense { ShiftId = id, Amount = Money.ToPiastres(req.Amount!.Value),
                Description = description, At = Clock.Now, By = ctx.Current().FullName });
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(new { ok = true });
        });

        g.MapPost("/{id:int}/close", async (int id, CloseShiftReq req, HttpContext ctx, AppDb db) =>
        {
            if (!CanOperate(ctx)) return Denied();
            if (!ValidMoney(req.ActualCash) || req.Note?.Length > 300) return Invalid("اكتب النقدية الفعلية بالجنيه وملاحظة قصيرة");
            await using var tx = await db.Database.BeginTransactionAsync();
            await LockAsync(db);
            var shift = await db.Shifts.SingleOrDefaultAsync(s => s.Id == id && s.ClosedAt == null);
            if (shift == null) return Invalid("الوردية مش مفتوحة", 409);
            if (!CanManage(ctx, shift)) return Denied();
            if(await RouterShiftApi.Busy(db)) return RouterShiftApi.Blocked();
            var checklist = await Checklist(db);
            if (req.Counts == null || req.Counts.Count != checklist.Count || req.Counts.Select(x => x.Id).Distinct().Count() != checklist.Count || req.Counts.Any(x => x.Actual is < 0 or > 1000000))
                return Invalid("عدّ واكتب العدد الفعلي لكل بند قبل الإقفال (صفر لو مفيش)");
            var counts = req.Counts.ToDictionary(x => x.Id);
            if (checklist.Any(x => !counts.TryGetValue(x.Id, out var row) || row.Expected != x.Expected))
                return Invalid("قائمة الجرد أو المخزون اتغيروا. حدّث الوردية وراجع الأعداد", 409);
            var (cash, other, expenses) = await Totals(db, shift);
            var expectedCash = shift.OpeningCash + cash - expenses;
            if (req.ExpectedCashPiastres != expectedCash) return Invalid("النقدية المتوقعة اتغيرت. حدّث الوردية قبل الإقفال", 409);
            foreach (var item in checklist)
                db.ShiftCounts.Add(new ShiftCount { ShiftId = shift.Id, Name = item.Name, Kind = item.Kind, Expected = item.Expected, Actual = counts[item.Id].Actual });
            shift.ClosedAt = Clock.Now;
            shift.ClosedBy = ctx.Current().FullName;
            shift.ActualCash = Money.ToPiastres(req.ActualCash!.Value);
            shift.ExpectedCash = expectedCash;
            shift.CashSales = cash;
            shift.OtherSales = other;
            shift.ExpenseTotal = expenses;
            shift.CloseNote = req.Note?.Trim();
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(new { ok = true });
        });

        g.MapGet("/count-items", async (HttpContext ctx, AppDb db) =>
        {
            if (ctx.CurrentShop() == null || !ctx.IsOwner()) return Denied();
            return Results.Json(await db.CountItems.OrderBy(x => x.Id).Select(x => new { x.Id, x.Name, x.Kind, x.MenuItemId, x.Expected, x.Active }).ToListAsync());
        });
        g.MapPost("/count-items", (CountItemReq req, HttpContext ctx, AppDb db) => SaveCountItem(null, req, ctx, db));
        g.MapPut("/count-items/{id:int}", (int id, CountItemReq req, HttpContext ctx, AppDb db) => SaveCountItem(id, req, ctx, db));
    }

    private static async Task<IResult> SaveCountItem(int? id, CountItemReq req, HttpContext ctx, AppDb db)
    {
        if (ctx.CurrentShop() == null || !ctx.IsOwner()) return Denied();
        await using var tx = await db.Database.BeginTransactionAsync();
        await LockAsync(db);
        var item = id == null ? new CountItem() : await db.CountItems.SingleOrDefaultAsync(x => x.Id == id);
        if (item == null) return Invalid("البند مش موجود", 404);
        if (req.Active == false && id != null)
        {
            item.Active = false;
        }
        else
        {
            var name = req.Name?.Trim();
            if (string.IsNullOrEmpty(name) || name.Length > 90 || req.Kind is not ("controller" or "fridge" or "other"))
                return Invalid("اكتب اسم البند واختار نوعه");
            var fridge = req.Kind == "fridge";
            if (fridge && !await db.MenuItems.AnyAsync(x => x.Id == req.MenuItemId && x.Active)) return Invalid("اختار مشروب من الأصناف النشطة");
            if (!fridge && req.Expected is not (>= 0 and <= 1000000)) return Invalid("اكتب العدد المتوقع للبند");
            if (await db.CountItems.AnyAsync(x => x.Id != item.Id && x.Active && (x.Name == name || (fridge && x.MenuItemId == req.MenuItemId))))
                return Invalid("البند ده موجود بالفعل", 409);
            item.Name = name; item.Kind = req.Kind; item.MenuItemId = fridge ? req.MenuItemId : null;
            item.Expected = fridge ? 0 : req.Expected!.Value; item.Active = true;
            if (id == null) db.CountItems.Add(item);
        }
        await db.SaveChangesAsync();
        await tx.CommitAsync();
        return Results.Json(new { ok = true, item.Id });
    }

    private record CheckRow(int Id, string Name, string Kind, int Expected);
    private static async Task<List<CheckRow>> Checklist(AppDb db)
    {
        var items = await db.CountItems.Where(x => x.Active).OrderBy(x => x.Id).ToListAsync();
        var ids = items.Where(x => x.MenuItemId.HasValue).Select(x => x.MenuItemId!.Value).ToArray();
        var stock = await db.MenuItems.Where(x => ids.Contains(x.Id)).ToDictionaryAsync(x => x.Id, x => x.Stock);
        return items.Select(x => new CheckRow(x.Id, x.Name, x.Kind, x.MenuItemId is int id ? stock.GetValueOrDefault(id) : x.Expected)).ToList();
    }
    internal static async Task<(long, long, long)> Totals(AppDb db, Shift shift)
    {
        var rows = db.Invoices.Where(x => x.ShiftId == shift.Id);
        var cash = await rows.Where(x => x.PaymentMethod == "cash").SumAsync(x => (long)x.Total);
        var other = await rows.Where(x => x.PaymentMethod == "wallet").SumAsync(x => (long)x.Total);
        var receipts = db.CustomerMoves.Where(x => x.ShiftId == shift.Id && (x.Kind == "topup" || x.Kind == "hours" || x.Kind == "settle"));
        cash += await receipts.Where(x => x.Method == "cash").SumAsync(x => (long)x.Amount);
        other += await receipts.Where(x => x.Method == "wallet").SumAsync(x => (long)x.Amount);
        var expenses = await db.ShiftExpenses.Where(x => x.ShiftId == shift.Id).SumAsync(x => (long)x.Amount);
        expenses += await db.PayrollMoves.Where(x => x.ShiftId == shift.Id && x.Method == "cash" && (x.Kind == "advance" || x.Kind == "payout")).SumAsync(x => (long)x.Amount);
        return (cash, other, expenses);
    }
    private static bool ValidMoney(decimal? amount, decimal min = 0) => amount is decimal n && n >= min && n <= 10000000 && decimal.Round(n, 2) == n;
    private static bool CanOperate(HttpContext ctx) => ctx.CurrentShop() != null && ctx.Can(Perms.Invoices);
    private static bool CanManage(HttpContext ctx, Shift shift) => ctx.IsOwner() || ctx.Current().Id == shift.CashierId;
    private static IResult Denied() => Invalid("الوردية دي لصاحب المحل أو الكاشير المسؤول عنها", 403);
    private static IResult Invalid(string error, int status = 400) => Results.Json(new { error }, statusCode: status);
}
