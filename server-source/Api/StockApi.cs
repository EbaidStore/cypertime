using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api.Api;

public record SupplierReq(string? Name, string? Phone, string? Notes, bool? Active);
public record PurchaseLineReq(int? MenuItemId, int? Qty, decimal? UnitCost);
public record PurchaseReq(int? SupplierId, string? SupplierName, string? InvoiceNo, string? Note, decimal? Paid,
    List<PurchaseLineReq>? Lines, string? RequestId = null);
public record ReturnReq(int? MenuItemId, int? Qty, decimal? Amount, string? Reason, string? RequestId = null);
public record StockTakeLineReq(int? MenuItemId, int? CountedQty, int? ExpectedQty = null);
public record StockTakeReq(string? Note, List<StockTakeLineReq>? Lines);

/// <summary>
/// Stock depth for a shop: who supplies it, what it bought, what came back,
/// and a counted stocktake that corrects the count. Every change lands in StockMoves
/// so the item's stock always has a ledger behind it.
/// </summary>
public static class StockApi
{
    public static void Map(WebApplication app)
    {
        var g = app.MapGroup("/api/stock");

        g.MapGet("/suppliers", async (HttpContext ctx, AppDb db) =>
        {
            if (!ctx.Can(Perms.Stock)) return Forbid();
            var rows = await db.Suppliers.OrderBy(s => s.Name).ToListAsync();
            return Results.Json(rows.Select(s => new
            {
                id = s.Id, name = s.Name, phone = s.Phone, notes = s.Notes, active = s.Active,
                createdAt = Clock.Iso(s.CreatedAt)
            }));
        });

        g.MapPost("/suppliers", async (SupplierReq req, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.Can(Perms.Stock)) return Forbid();
            if (string.IsNullOrWhiteSpace(req.Name))
                return Results.Json(new { error = "اسم المورد مطلوب" }, statusCode: 400);
            var name = req.Name!.Trim();
            if (await db.Suppliers.AnyAsync(s => s.Name == name))
                return Results.Json(new { error = "فيه مورد بنفس الاسم" }, statusCode: 409);
            var supplier = new Supplier
            {
                Name = name,
                Phone = string.IsNullOrWhiteSpace(req.Phone) ? null : req.Phone!.Trim(),
                Notes = string.IsNullOrWhiteSpace(req.Notes) ? null : req.Notes!.Trim(),
                CreatedAt = Clock.Now
            };
            db.Suppliers.Add(supplier);
            await db.SaveChangesAsync();
            return Results.Json(new { ok = true, id = supplier.Id, name = supplier.Name });
        });

        g.MapPut("/suppliers/{id:int}", async (int id, SupplierReq req, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.Can(Perms.Stock)) return Forbid();
            var supplier = await db.Suppliers.FirstOrDefaultAsync(s => s.Id == id);
            if (supplier == null) return Results.Json(new { error = "المورد مش موجود" }, statusCode: 404);
            if (!string.IsNullOrWhiteSpace(req.Name)) supplier.Name = req.Name!.Trim();
            if (req.Phone != null) supplier.Phone = string.IsNullOrWhiteSpace(req.Phone) ? null : req.Phone.Trim();
            if (req.Notes != null) supplier.Notes = string.IsNullOrWhiteSpace(req.Notes) ? null : req.Notes.Trim();
            if (req.Active is bool active) supplier.Active = active;
            await db.SaveChangesAsync();
            return Results.Json(new { ok = true });
        });

        g.MapGet("/purchases", async (HttpContext ctx, AppDb db, int? take) =>
        {
            if (!ctx.Can(Perms.Stock)) return Forbid();
            var limit = Math.Clamp(take ?? 50, 1, 200);
            var rows = await db.Purchases.Include(p => p.Lines)
                .OrderByDescending(p => p.Id).Take(limit).ToListAsync();
            return Results.Json(rows.Select(p => new
            {
                id = p.Id,
                supplierId = p.SupplierId,
                supplier = p.SupplierName,
                invoiceNo = p.InvoiceNo,
                total = Money.Egp(p.Total),
                paid = Money.Egp(p.Paid),
                due = Money.Egp(p.Total - p.Paid),
                note = p.Note,
                at = Clock.Iso(p.CreatedAt),
                by = p.CreatedBy,
                lines = p.Lines.OrderBy(l => l.Id).Select(l => new
                {
                    menuItemId = l.MenuItemId, name = l.Name, qty = l.Qty,
                    unitCost = Money.Egp(l.UnitCost), total = Money.Egp(l.Total)
                })
            }));
        });

        // Receiving a purchase raises the stock and remembers the cost.
        g.MapPost("/purchases", async (PurchaseReq req, HttpContext ctx, AppDb db) =>
        {
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if (!ctx.Can(Perms.Stock)) return Forbid();
            var lines=req.Lines??new List<PurchaseLineReq>();
            if(lines.Any(l=>l.MenuItemId is not >0 || l.Qty is not (>=1 and <=100000) || l.UnitCost is not decimal cost || cost<0 || cost>10000 || decimal.Round(cost,2)!=cost))
                return CustomerApi.Error("راجع كميات وتكلفة المشتريات");
            if(req.RequestId!=null && !Guid.TryParse(req.RequestId,out _)) return CustomerApi.Error("معرّف الطلب غير صالح");
            if(await Idem.SeenAsync(db,req.RequestId,Idem.ForRequest("purchase",req with {RequestId=null}))) return Results.Json(new {ok=true,replayed=true});
            if(lines.Sum(l=>(decimal)l.Qty!.Value*l.UnitCost!.Value)>10000000m) return CustomerApi.Error("إجمالي الشراء يتجاوز الحد المسموح");
            if (lines.Count == 0)
                return Results.Json(new { error = "ضيف صنف واحد على الأقل بكمية" }, statusCode: 400);

            var ids = lines.Select(l => l.MenuItemId!.Value).Distinct().ToList();
            var items = await db.MenuItems.Where(m => ids.Contains(m.Id)).ToListAsync();
            if (items.Count != ids.Count)
                return Results.Json(new { error = "فيه صنف مش موجود في المنيو" }, statusCode: 400);

            Supplier? supplier = null;
            if (req.SupplierId is int sid && sid > 0)
            {
                supplier = await db.Suppliers.FirstOrDefaultAsync(s => s.Id == sid);
                if (supplier == null) return Results.Json(new { error = "المورد مش موجود" }, statusCode: 404);
            }
            var supplierName = supplier?.Name ?? (string.IsNullOrWhiteSpace(req.SupplierName) ? "مورد نقدي" : req.SupplierName!.Trim());

            var now = Clock.Now;
            var purchase = new Purchase
            {
                SupplierId = supplier?.Id,
                SupplierName = supplierName,
                InvoiceNo = string.IsNullOrWhiteSpace(req.InvoiceNo) ? null : req.InvoiceNo!.Trim(),
                Note = string.IsNullOrWhiteSpace(req.Note) ? null : req.Note!.Trim(),
                CreatedAt = now,
                CreatedBy = ctx.Current().FullName
            };

            foreach (var line in lines)
            {
                var item = items.First(m => m.Id == line.MenuItemId!.Value);
                var qty = Math.Clamp(line.Qty!.Value, 1, 100000);
                var unitCost = line.UnitCost is decimal c && c > 0 ? Money.ToPiastres(c) : 0;
                purchase.Lines.Add(new PurchaseLine
                {
                    MenuItemId = item.Id, Name = item.Name, Qty = qty,
                    UnitCost = unitCost, Total = unitCost * qty
                });
                purchase.Total += unitCost * qty;
            }
            if(req.Paid is decimal paid && (paid<0 || paid>Money.Egp(purchase.Total) || decimal.Round(paid,2)!=paid))
                return CustomerApi.Error("المدفوع لازم يكون بين صفر وإجمالي الشراء");
            purchase.Paid = req.Paid is decimal p ? Money.ToPiastres(p) : purchase.Total;
            foreach(var group in purchase.Lines.GroupBy(l=>l.MenuItemId))
                if((long)items.First(m=>m.Id==group.Key).Stock+group.Sum(l=>(long)l.Qty)>1000000)
                    return CustomerApi.Error("الكمية هتتجاوز الحد الأقصى للمخزون");

            db.Purchases.Add(purchase);
            await db.SaveChangesAsync();

            foreach (var line in purchase.Lines)
            {
                var item = items.First(m => m.Id == line.MenuItemId);
                item.Stock += line.Qty;
                db.StockMoves.Add(new StockMove
                {
                    MenuItemId = item.Id, ItemName = item.Name, Kind = "purchase", Qty = line.Qty,
                    UnitCost = line.UnitCost, RefId = purchase.Id, CreatedAt = now,
                    CreatedBy = purchase.CreatedBy, Note = purchase.SupplierName
                });
            }
            await db.SaveChangesAsync();
            await tx.CommitAsync();

            return Results.Json(new
            {
                ok = true, id = purchase.Id, total = Money.Egp(purchase.Total),
                paid = Money.Egp(purchase.Paid), due = Money.Egp(purchase.Total - purchase.Paid),
                supplier = purchase.SupplierName, lines = purchase.Lines.Count
            });
        });

        // A return: stock goes back to the supplier (or in the bin) and the money comes off.
        g.MapPost("/returns", async (ReturnReq req, HttpContext ctx, AppDb db) =>
        {
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if (!ctx.Can(Perms.Stock)) return Forbid();
            if (req.MenuItemId is not > 0 || req.Qty is not (>=1 and <=100000))
                return Results.Json(new { error = "اختار الصنف والكمية" }, statusCode: 400);
            if (req.Amount is decimal amountValue && (amountValue < 0 || amountValue > 10000000m || decimal.Round(amountValue,2) != amountValue))
                return CustomerApi.Error("راجع مبلغ المرتجع");
            if(req.RequestId!=null && !Guid.TryParse(req.RequestId,out _)) return CustomerApi.Error("معرّف المرتجع غير صالح");
            if(await Idem.SeenAsync(db,req.RequestId,Idem.ForRequest("return",req with {RequestId=null})))
                return Results.Json(new {ok=true,replayed=true});
            var item = await db.MenuItems.FirstOrDefaultAsync(m => m.Id == req.MenuItemId);
            if (item == null) return Results.Json(new { error = "الصنف مش موجود" }, statusCode: 404);
            var qty = Math.Clamp(req.Qty!.Value, 1, 100000);
            if (qty > item.Stock)
                return Results.Json(new { error = $"المخزون فيه {item.Stock} بس، مش هينفع ترجّع {qty}" }, statusCode: 409);

            var amount = req.Amount is decimal a && a > 0 ? Money.ToPiastres(a) : 0;
            var now = Clock.Now;
            item.Stock -= qty;
            db.StockMoves.Add(new StockMove
            {
                MenuItemId = item.Id, ItemName = item.Name, Kind = "return", Qty = -qty,
                UnitCost = qty == 0 ? 0 : amount / qty, CreatedAt = now,
                CreatedBy = ctx.Current().FullName,
                Note = string.IsNullOrWhiteSpace(req.Reason) ? "مرتجع" : req.Reason!.Trim()
            });
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(new { ok = true, stock = item.Stock, amount = Money.Egp(amount) });
        });

        g.MapGet("/takes", async (HttpContext ctx, AppDb db) =>
        {
            if (!ctx.Can(Perms.Stock)) return Forbid();
            var rows = await db.StockTakes.Include(t => t.Lines).OrderByDescending(t => t.Id).Take(50).ToListAsync();
            return Results.Json(rows.Select(t => new
            {
                id = t.Id, note = t.Note, at = Clock.Iso(t.CreatedAt), by = t.CreatedBy,
                lines = t.Lines.OrderBy(l => l.Id).Select(l => new
                {
                    menuItemId = l.MenuItemId, name = l.Name, systemQty = l.SystemQty,
                    countedQty = l.CountedQty, diff = l.CountedQty - l.SystemQty
                })
            }));
        });

        // Counting the shelf: whatever is counted becomes the stock, and the gap is written down.
        g.MapPost("/takes", async (StockTakeReq req, HttpContext ctx, AppDb db) =>
        {
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if (!ctx.Can(Perms.Stock)) return Forbid();
            var lines = req.Lines ?? new List<StockTakeLineReq>();
            if(lines.Any(l => l.MenuItemId is not > 0 || l.CountedQty is not (>=0 and <=1000000) || l.ExpectedQty is not (>=0 and <=1000000)))
                return CustomerApi.Error("راجع أعداد الجرد أو حدّث نسخة التطبيق");
            if(lines.Select(l=>l.MenuItemId).Distinct().Count()!=lines.Count)
                return CustomerApi.Error("لا تكرر الصنف في حركة الجرد");
            if (lines.Count == 0)
                return Results.Json(new { error = "املا عدد واحد على الأقل" }, statusCode: 400);

            var ids = lines.Select(l => l.MenuItemId!.Value).Distinct().ToList();
            var items = await db.MenuItems.Where(m => ids.Contains(m.Id)).ToListAsync();
            if (items.Count != ids.Count)
                return Results.Json(new { error = "فيه صنف مش موجود في المنيو" }, statusCode: 400);

            if(lines.Any(l => items.First(m=>m.Id==l.MenuItemId).Stock!=l.ExpectedQty))
                return CustomerApi.Error("المخزون اتغير أثناء العد. اقفل شاشة الجرد وافتحها تاني وراجع الكميات",409);
            var now = Clock.Now;
            var take = new StockTake
            {
                Note = string.IsNullOrWhiteSpace(req.Note) ? null : req.Note!.Trim(),
                CreatedAt = now, CreatedBy = ctx.Current().FullName
            };
            foreach (var line in lines)
            {
                var item = items.First(m => m.Id == line.MenuItemId!.Value);
                var counted = Math.Clamp(line.CountedQty!.Value, 0, 1000000);
                take.Lines.Add(new StockTakeLine
                {
                    MenuItemId = item.Id, Name = item.Name, SystemQty = item.Stock, CountedQty = counted
                });
            }
            db.StockTakes.Add(take);
            await db.SaveChangesAsync();

            var diffs = new List<object>();
            foreach (var line in take.Lines)
            {
                var item = items.First(m => m.Id == line.MenuItemId);
                var diff = line.CountedQty - line.SystemQty;
                if (diff == 0) continue;
                item.Stock = line.CountedQty;
                db.StockMoves.Add(new StockMove
                {
                    MenuItemId = item.Id, ItemName = item.Name, Kind = "stocktake", Qty = diff,
                    RefId = take.Id, CreatedAt = now, CreatedBy = take.CreatedBy, Note = take.Note
                });
                diffs.Add(new { name = item.Name, diff });
            }
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(new { ok = true, id = take.Id, changed = diffs.Count, diffs });
        });

        g.MapGet("/moves", async (HttpContext ctx, AppDb db, int? menuItemId, int? take) =>
        {
            if (!ctx.Can(Perms.Stock)) return Forbid();
            var limit = Math.Clamp(take ?? 100, 1, 500);
            var q = db.StockMoves.AsQueryable();
            if (menuItemId is > 0) q = q.Where(m => m.MenuItemId == menuItemId);
            var rows = await q.OrderByDescending(m => m.Id).Take(limit).ToListAsync();
            return Results.Json(rows.Select(m => new
            {
                id = m.Id, menuItemId = m.MenuItemId, name = m.ItemName, kind = m.Kind, qty = m.Qty,
                unitCost = Money.Egp(m.UnitCost), unitPrice = Money.Egp(m.UnitPrice),
                note = m.Note, at = Clock.Iso(m.CreatedAt), by = m.CreatedBy
            }));
        });

        // What the owner needs to see every morning: what is about to run out.
        g.MapGet("/low", async (HttpContext ctx, AppDb db) =>
        {
            if (!ctx.Can(Perms.Stock)) return Forbid();
            var items = await db.MenuItems.Where(m => m.Active && m.Stock <= m.LowStockAt)
                .OrderBy(m => m.Stock).ThenBy(m => m.Name).ToListAsync();
            var outOfStock = items.Count(m => m.Stock <= 0);
            return Results.Json(new
            {
                count = items.Count,
                outOfStock,
                items = items.Select(m => new
                {
                    id = m.Id, name = m.Name, category = m.Category, stock = m.Stock,
                    lowStockAt = m.LowStockAt, emoji = m.Emoji
                })
            });
        });
    }

    private static IResult Forbid() =>
        Results.Json(new { error = "المخزون ده لصاحب المحل أو موظف عنده صلاحية المخزون" }, statusCode: 403);
}
