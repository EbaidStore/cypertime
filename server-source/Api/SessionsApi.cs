using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api.Api;

public static class SessionsApi
{
    public static void Map(WebApplication app)
    {
        app.MapGet("/api/sessions/active", async (AppDb db, HttpContext ctx) =>
        {
            if (ctx.CurrentShop()==null || !ctx.Can(Perms.Sessions)) return Forbid();
            var now = Clock.Now;
            var sessions = await db.Sessions.Include(s => s.Items)
                .Where(s => s.State == "running" || s.State == "paused" || s.State == "ended")
                .OrderBy(s => s.StartedAt).ToListAsync();
            var devices = await db.Devices.ToDictionaryAsync(d => d.Id, d => d.Name);
            return Results.Json(sessions.Select(s => new
            {
                deviceName = devices.GetValueOrDefault(s.DeviceId, "?"),
                session = Dto.Session(s, now)
            }));
        });

        app.MapGet("/api/sessions/{id:int}", async (int id, AppDb db, HttpContext ctx) =>
        {
            if (ctx.CurrentShop()==null || !ctx.Can(Perms.Sessions)) return Forbid();
            var s = await db.Sessions.Include(x => x.Items).FirstOrDefaultAsync(x => x.Id == id);
            if (s == null) return NotFound();
            return Results.Json(Dto.Session(s, Clock.Now));
        });

        app.MapGet("/api/sessions/{id:int}/audit", async (int id, HttpContext ctx, AppDb db) => {
            if (!ctx.IsOwner()) return Forbid();
            if (!await db.Sessions.AnyAsync(x => x.Id == id)) return NotFound();
            var records = await db.SessionAudits.Where(x => x.SessionId == id).OrderByDescending(x => x.Id).Take(100).ToListAsync();
            return Results.Json(records.Select(x => new { x.Kind, x.Actor, x.Minutes, at = Clock.Iso(x.At) }));
        });

        app.MapPost("/api/devices/{id:int}/session", async (int id, StartReq req, HttpContext ctx, AppDb db, ConsoleGateways gw, Services.LicenseGuard license) =>
        {
            if (!ctx.Can(Services.Perms.Sessions)) return Forbid();
            if (license.Current() is { CanStartSessions: false } blocked)
                return Results.Json(new { error = blocked.Message, code = "license" }, statusCode: 402);
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if(await RouterShiftApi.Busy(db)) return RouterShiftApi.Blocked();
            // Same shift rule for fixed and open sessions, including first-run shops.
            if ((req.BookingId != null || await db.Shifts.AnyAsync()) &&
                !await db.Shifts.AnyAsync(x => x.ClosedAt == null && (ctx.IsOwner() || x.CashierId == ctx.Current().Id)))
                return CustomerApi.Error("افتح وردية باسم الكاشير قبل بدء الجلسة", 409);
            var d = await db.Devices.FindAsync(id);
            if (d == null || !d.Active) return NotFound();

            var existing = await db.Sessions.FirstOrDefaultAsync(s => s.DeviceId == id &&
                (s.State == "running" || s.State == "paused" || s.State == "ended"));
            if (existing != null)
                return Results.Json(new { error = "الجهاز عليه جلسة مفتوحة، اقفلها الأول" }, statusCode: 409);

            if (!d.IsVirtual && d.Type != "billiard" && !LanRelayApi.Connected(d, Clock.Now))
                return Results.Json(new { error = "الجهاز مش متصل بالشبكة. اتأكد إن البايلود شغال." }, statusCode: 409);

            var table = d.Type == "cafe";
            if (table && req.Rate != null) return CustomerApi.Error("الترابيزة للطلبات فقط");
            var openTime = table || req.OpenTime == true;
            var minutes = openTime ? SessionCalc.OpenTimeLimitMinutes : req.Minutes ?? d.DefaultMinutes;
            if (!openTime && (minutes is < 1 or > 600)) return CustomerApi.Error("المدة من دقيقة إلى 600 دقيقة");
            var label = table ? "طلبات" : string.IsNullOrWhiteSpace(req.PlayLabel) ? "عادي" : req.PlayLabel.Trim();
            var tier = table ? (int?)0 : SessionCalc.TierRate(d, label);
            if (tier == null || (!table && tier <= 0)) return CustomerApi.Error("نمط اللعب غير متاح؛ راجع أسعار الجهاز");
            if (req.Rate != null && !ctx.IsOwner()) return Forbid();
            if (req.Rate is decimal r && (r < 0.01m || r > 10000m || decimal.Round(r, 2) != r))
                return CustomerApi.Error("اكتب سعر ساعة صحيح بحد أقصى منزلتين عشريتين");
            var rate = req.Rate is decimal custom ? Money.ToPiastres(custom) : tier.Value;
            var now = Clock.Now;
            Booking? booking = null;
            if (req.BookingId is int bookingId)
            {
                booking = await db.Bookings.SingleOrDefaultAsync(x => x.Id == bookingId && (x.State == "waiting" || x.State == "reserved"));
                if (booking == null || booking.DeviceId is int assigned && assigned != id ||
                    booking.StartAt is long booked && booked > now + 900 || booking.EndAt is long end && end < now)
                    return CustomerApi.Error("الحجز ده مش متاح للجهاز أو الوقت الحالي", 409);
            }
            if (booking?.EndAt is long reservedEnd)
            {
                var allowed = (int)Math.Max(0,(reservedEnd-now)/60);
                if(allowed < 1) return CustomerApi.Error("وقت الحجز خلص",409);
                if(openTime) minutes = Math.Min(minutes, allowed);
                else if(minutes > allowed) return CustomerApi.Error("المدة دي أطول من الوقت المتبقي في الحجز",409);
            }
            if(openTime)
            {
                var next = await db.Bookings.Where(x=>x.DeviceId==id && x.State=="reserved" && x.Id!=req.BookingId && x.StartAt>now)
                    .OrderBy(x=>x.StartAt).Select(x=>x.StartAt).FirstOrDefaultAsync();
                if(next is long at) minutes=Math.Min(minutes,(int)((at-now)/60));
                if(minutes<1) return CustomerApi.Error("فيه حجز قريب للجهاز",409);
            }
            if (await BookingApi.Overlap(db, id, now, now + minutes * 60L, booking?.Id))
                return CustomerApi.Error("الجلسة هتدخل على حجز تاني. اختار مدة أقصر أو جهاز تاني", 409);
            if (req.Mode is not (null or "session") || req.Scope is not (null or "session"))
                return CustomerApi.Error("البايلود الحالي يدعم احتساب وقت الجلسة فقط");
            const string mode = "session", scope = "session";

            var lease = await db.Settings.Where(x => x.Key == "leaseSeconds").Select(x => x.Value).FirstOrDefaultAsync();
            var leaseSeconds = int.TryParse(lease, out var lsv) ? Math.Clamp(lsv, 60, 3600) : 300;
            var res = await gw.For(d).StartAsync(d, minutes, mode, scope, leaseSeconds, req.ClearBill ?? true);
            if (!res.Ok)
            {
                d.LastError = res.Error;
                await db.SaveChangesAsync();
                return Results.Json(new { error = res.Error }, statusCode: 502);
            }

            var session = new Session
            {
                DeviceId = d.Id,
                PlayerName = booking?.Customer ?? (string.IsNullOrWhiteSpace(req.PlayerName) ? null : req.PlayerName!.Trim()),
                StartedAt = Clock.Now,
                PlannedMinutes = minutes,
                OpenTime = openTime,
                Rate = rate,
                PlayLabel = label,
                Mode = mode,
                Scope = scope,
                State = "running",
                OpenedBy = ctx.Current().FullName
            };
            if (booking != null) booking.State = "seated";
            db.Sessions.Add(session);
            d.ConsoleState = "running";
            d.PadLocked = 0; d.InputLockReportedAt = null;
            d.Controllers = null; d.ControllersAt = null;
            d.LastError = null;
            try
            {
                await db.SaveChangesAsync();
                SessionAudit.Add(db, session, "start", ctx, minutes);
                await db.SaveChangesAsync();
                if (req.Rate != null) { SessionAudit.Add(db, session, "manual_rate", ctx); await db.SaveChangesAsync(); }
                await tx.CommitAsync();
            }
            catch
            {
                if(!d.IsVirtual && !LanRelayApi.IsRelay(d))
                    await gw.For(d).StopAsync(d,"none"); // best effort; caller receives failure, not a successful start
                throw;
            }
            return Results.Json(Dto.Session(session, Clock.Now));
        });

        app.MapPost("/api/sessions/{id:int}/extend", async (int id, ExtendReq req, HttpContext ctx, AppDb db, ConsoleGateways gw, Services.LicenseGuard license) =>
        {
            if (license.Current() is { CanStartSessions: false } blocked)
                return Results.Json(new { error = blocked.Message, code = "license" }, statusCode: 402);
            if (!ctx.Can(Services.Perms.Sessions)) return Forbid();
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            var s=await db.Sessions.Include(x=>x.Items).FirstOrDefaultAsync(x=>x.Id==id);
            if(s==null) return NotFound();
            if(req.RequestId!=null && !Guid.TryParse(req.RequestId,out _)) return CustomerApi.Error("معرّف العملية غير صالح");
            if(await Idem.SeenAsync(db,req.RequestId,Idem.ForRequest("extend",new {id, minutes=req.Minutes??15}))) return Results.Json(Dto.Session(s,Clock.Now));
            if(!SessionCalc.IsOpen(s)) return CustomerApi.Error("الجلسة مقفولة",409);
            if (s.OpenTime) return CustomerApi.Error("الوقت المفتوح لا يحتاج تمديدًا؛ أغلقه عند الانتهاء", 409);
            if (s.State == "ended" || SessionCalc.Remaining(s, Clock.Now) == 0) return CustomerApi.Error("وقت الجلسة خلص. اقفلها بالفاتورة", 409);
            var d = await db.Devices.FindAsync(s.DeviceId);
            if (d == null) return NotFound();

            var minutes = req.Minutes ?? 15;
            if (minutes < 1 || minutes > 600 || s.PlannedMinutes > 1440 - minutes) return CustomerApi.Error("اكتب مدة تمديد صحيحة");
            var now = Clock.Now;
            if (await BookingApi.Overlap(db, d.Id, now, now + SessionCalc.Remaining(s, now) + minutes * 60L, null))
                return CustomerApi.Error("التمديد هيدخل على حجز تاني", 409);
            var res = await gw.For(d).ExtendAsync(d, minutes);
            if (!res.Ok) return Results.Json(new { error = res.Error }, statusCode: 502);

            s.PlannedMinutes += minutes;
            SessionAudit.Add(db, s, "extend", ctx, minutes);
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(Dto.Session(s, Clock.Now));
        });

        app.MapPost("/api/sessions/{id:int}/pause", async (int id, HttpContext ctx, AppDb db, ConsoleGateways gw) =>
        {
            if (!ctx.Can(Services.Perms.Sessions)) return Forbid();
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if (!ctx.IsOwner())
                return Results.Json(new { error = "الإيقاف المؤقت لصاحب المحل بس" }, statusCode: 403);
            var s = await OpenSession(db, id);
            if (s == null) return NotFound();
            if (s.State != "running" || SessionCalc.Remaining(s,Clock.Now)==0)
                return Results.Json(new { error = "الجلسة مش شغالة، مفيش حاجة تتوقف" }, statusCode: 409);
            var d = await db.Devices.FindAsync(s.DeviceId);
            if (d == null) return NotFound();

            var res = await gw.For(d).PauseAsync(d);
            if (!res.Ok) return Results.Json(new { error = res.Error }, statusCode: 502);

            s.State = "paused"; d.InputLockReportedAt = null; d.ControllersAt=null;
            s.PausedAt = Clock.Now;
            SessionAudit.Add(db, s, "pause", ctx);
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(Dto.Session(s, Clock.Now));
        });

        app.MapPost("/api/sessions/{id:int}/resume", async (int id, HttpContext ctx, AppDb db, ConsoleGateways gw) =>
        {
            if (!ctx.Can(Services.Perms.Sessions)) return Forbid();
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            var s = await OpenSession(db, id);
            if (s == null) return NotFound();
            if (s.State != "paused")
                return Results.Json(new { error = "الجلسة مش موقوفة" }, statusCode: 409);
            var d = await db.Devices.FindAsync(s.DeviceId);
            if (d == null) return NotFound();

            var now = Clock.Now;
            if (SessionCalc.Remaining(s, now) <= 0) return CustomerApi.Error("وقت الجلسة خلص؛ حصّل الفاتورة",409);
            if(await BookingApi.Overlap(db,d.Id,now,now+SessionCalc.Remaining(s,now),null))
                return CustomerApi.Error("استئناف الجلسة هيدخل على حجز تاني",409);
            var res = await gw.For(d).ResumeAsync(d);
            if (!res.Ok) return Results.Json(new { error = res.Error }, statusCode: 502);

            now = Clock.Now;
            if (s.PausedAt is long paused) s.PausedSeconds += (int)Math.Max(0, now - paused);
            s.PausedAt = null;
            s.State = "running"; d.InputLockReportedAt = null; d.ControllersAt=null;
            SessionAudit.Add(db, s, "resume", ctx);
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(Dto.Session(s, Clock.Now));
        });

        app.MapPost("/api/sessions/{id:int}/items", async (int id, ItemReq req, HttpContext ctx, AppDb db) =>
        {
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if (!ctx.Can(Services.Perms.Items)) return Forbid();
            var s = await db.Sessions.Include(x => x.Items).FirstOrDefaultAsync(x => x.Id == id);
            if (s == null) return NotFound();
            if (req.RequestId != null && !Guid.TryParse(req.RequestId, out _))
                return CustomerApi.Error("معرّف طلب المشروب غير صالح");
            var op = Idem.ForRequest("session_item", new { id, req.MenuItemId, qty=req.Qty??1 });
            // A response can be lost after commit, even if the session has since been closed.
            if (await Idem.SeenAsync(db, req.RequestId, op))
                return Results.Json(Dto.Session(s, Clock.Now));
            if (!SessionCalc.IsOpen(s))
                return Results.Json(new { error = "الجلسة مقفولة أو مدمجة" }, statusCode: 409);
            var m = await db.MenuItems.FindAsync(req.MenuItemId ?? 0);
            if (m == null || !m.Active) return Results.Json(new { error = "الصنف مش موجود" }, statusCode: 404);

            var qty = req.Qty ?? 1;
            if (qty is < 1 or > 50) return CustomerApi.Error("الكمية من 1 إلى 50");
            if (m.Stock < qty)
                return Results.Json(new { error = $"مخزون {m.Name} مش كفاية (فاضل {m.Stock})" }, statusCode: 409);

            if (!SessionCalc.CanAddItems(s,m.Price,qty))
                return CustomerApi.Error("الإجمالي خارج الحدود المسموحة، راجع سعر الصنف والكمية",409);
            var line = s.Items.FirstOrDefault(i => i.MenuItemId == m.Id && i.UnitPrice == m.Price);
            if (line != null) line.Qty += qty;
            else
                s.Items.Add(new SessionItem
                {
                    MenuItemId = m.Id,
                    Name = m.Name,
                    UnitPrice = m.Price,
                    Qty = qty,
                    AddedAt = Clock.Now,
                    AddedBy = ctx.Current().FullName
                });

            m.Stock -= qty;
            // A drink sold on a session is stock leaving the shop: it goes in the ledger
            // so the stock number always has a history, whoever asks later.
            db.StockMoves.Add(new StockMove
            {
                MenuItemId = m.Id, ItemName = m.Name, Kind = "sale", Qty = -qty,
                UnitPrice = m.Price, Note = $"جلسة {s.Id}", RefId = s.Id,
                CreatedAt = Clock.Now, CreatedBy = ctx.Current().FullName
            });
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(Dto.Session(s, Clock.Now));
        });

        app.MapDelete("/api/sessions/{id:int}/items/{itemId:int}", async (int id, int itemId, HttpContext ctx, AppDb db) =>
        {
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if (!ctx.Can(Services.Perms.Items)) return Forbid();
            var s = await db.Sessions.Include(x => x.Items).FirstOrDefaultAsync(x => x.Id == id);
            if (s == null) return NotFound();
            if (!SessionCalc.IsOpen(s))
                return Results.Json(new { error = "الجلسة مقفولة أو مدمجة" }, statusCode: 409);

            var line = s.Items.FirstOrDefault(i => i.Id == itemId);
            if (line == null) return Results.Json(new { error = "الصنف مش على الجلسة" }, statusCode: 404);

            var m = await db.MenuItems.FindAsync(line.MenuItemId);
            if (m != null)
            {
                m.Stock += line.Qty;
                db.StockMoves.Add(new StockMove
                {
                    MenuItemId = m.Id, ItemName = m.Name, Kind = "sale", Qty = line.Qty,
                    UnitPrice = line.UnitPrice, Note = $"شيل من جلسة {s.Id}", RefId = s.Id,
                    CreatedAt = Clock.Now, CreatedBy = ctx.Current().FullName
                });
            }

            s.Items.Remove(line);
            db.SessionItems.Remove(line);
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(Dto.Session(s, Clock.Now));
        });

        app.MapPost("/api/sessions/{id:int}/close", async (int id, CloseReq req, HttpContext ctx, AppDb db, ConsoleGateways gw) =>
        {
            if (!ctx.Can(Services.Perms.Invoices)) return Forbid();
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            var s = await db.Sessions.Include(x => x.Items).FirstOrDefaultAsync(x => x.Id == id);
            if (s == null) return NotFound();
            if (s.State == "merged") return CustomerApi.Error($"الجلسة مدمجة مع جلسة {s.MergedIntoSessionId}؛ حصّل الجلسة الرئيسية فقط", 409);
            if (s.State == "closed")
            {
                var existing = await db.Invoices.Include(i => i.Lines).FirstOrDefaultAsync(i => i.Id == s.InvoiceId);
                return existing != null ? Results.Json(Dto.Invoice(existing)) : Results.Json(new { error = "الجلسة مقفولة بالفعل" }, statusCode: 409);
            }

            var shift = await db.Shifts.SingleOrDefaultAsync(x => x.ClosedAt == null);
            if (shift != null && shift.CashierId != ctx.Current().Id && !ctx.IsOwner())
                return Results.Json(new { error = "الوردية مفتوحة باسم كاشير تاني" }, statusCode: 409);
            if (shift == null && await db.Shifts.AnyAsync())
                return Results.Json(new { error = "افتح وردية قبل تحصيل الفاتورة" }, statusCode: 409);
            var d = await db.Devices.FindAsync(s.DeviceId);
            if (d == null) return NotFound();

            var now = Clock.Now;
            var method = req.PaymentMethod ?? "cash";
            if (method is not ("cash" or "wallet" or "prepaid" or "prepaid_hours" or "deferred"))
                return CustomerApi.Error("اختار طريقة دفع معروفة");
            if (await db.CafeOrders.AnyAsync(x => x.SessionId == id && x.State == "pending"))
                return CustomerApi.Error("راجع طلبات المشروبات المعلقة قبل إقفال الفاتورة", 409);
            var customer = req.CustomerId is int customerId ? await db.Customers.SingleOrDefaultAsync(x => x.Id == customerId) : null;
            if ((req.CustomerId != null || method is "prepaid" or "prepaid_hours" or "deferred") && customer == null)
                return CustomerApi.Error("اختار حساب عميل من المحل");
            var time = SessionCalc.TimeCharge(s, now);
            var items = SessionCalc.ItemsTotal(s);
            if ((req.ExpectedItemsPiastres is int expectedItems && expectedItems != items) ||
                (req.ExpectedDeviceId is int expectedDevice && expectedDevice != s.DeviceId) ||
                (req.ExpectedRatePiastres is int expectedRate && expectedRate != s.Rate))
                return Results.Json(new {error="بيانات الفاتورة اتغيرت. راجع الجهاز والسعر والمشروبات قبل التحصيل",code="bill_changed"},statusCode:409);
            var seconds = d.Type=="cafe" ? 0 : checked((int)SessionCalc.BillableSeconds(s, now));
            var usedSeconds = method == "prepaid_hours" ? seconds : 0;
            if (method == "prepaid_hours" && (customer!.PrepaidSeconds < usedSeconds || customer.Balance < items))
                return CustomerApi.Error("دقايق الباقة أو رصيد المشروبات مش كفاية", 409);
            if (method == "prepaid_hours") time = 0;
            if ((long)time + items > int.MaxValue) return CustomerApi.Error("راجع إجمالي الفاتورة قبل التحصيل",409);
            var total = checked(time + items);
            if (method == "prepaid" && customer!.Balance < total) return CustomerApi.Error("الرصيد المدفوع مش كفاية", 409);
            if (method == "deferred" && (customer!.CreditLimit <= 0 || customer.Debt + total > customer.CreditLimit))
                return CustomerApi.Error("الفاتورة بتعدّي حد الآجل للعميل", 409);
            var offlineClose = !d.IsVirtual && d.Type!="billiard" && !LanRelayApi.Connected(d,now);
            if(offlineClose && req.ConfirmOfflineClose!=true)
                return Results.Json(new {error="الجهاز غير متصل ولا يمكن تأكيد قفل اللعب. أكّد الإغلاق بعد التأكد أنه متوقف.",code="offline_close_confirmation"},statusCode:409);
            if (s.State != "ended" && !offlineClose)
            {
                var powerAction = req.PowerAction is "none" or "rest_mode" or "turn_off" ? req.PowerAction! : "none";
                var res = await gw.For(d).StopAsync(d, powerAction);
                if (!res.Ok && !d.IsVirtual)
                    return Results.Json(new { error = "الجهاز مش راضي يقفل الجلسة. اتأكد إنه متصل وحاول تاني." }, statusCode: 502);
            }
            SessionCalc.End(s, now);
            s.State = "closed";

            var invoice = new Invoice
            {
                SessionId = s.Id,
                ShiftId = shift?.Id,
                CustomerId = customer?.Id,
                PrepaidSeconds = usedSeconds,
                DeviceId = d.Id,
                DeviceName = d.Name,
                IssuedAt = now,
                Day = ShopClock.Day(now),
                Seconds = seconds,
                TimeAmount = time,
                ItemsAmount = items,
                Total = time + items,
                PaymentMethod = method,
                CashierName = ctx.Current().FullName,
                PlayerName = s.PlayerName
            };

            var minutes = (int)Math.Round(seconds / 60.0);
            var duration = $"{seconds / 3600:00}:{seconds / 60 % 60:00}:{seconds % 60:00}";
            if (d.Type != "cafe") invoice.Lines.Add(new InvoiceLine
            {
                Description = $"وقت لعب {duration} - {d.Name}",
                Qty = 1,
                UnitPrice = time,
                Total = time
            });
            foreach (var item in s.Items)
                invoice.Lines.Add(new InvoiceLine
                {
                    Description = item.Name,
                    Qty = item.Qty,
                    UnitPrice = item.UnitPrice,
                    Total = item.UnitPrice * item.Qty
                });

            db.Invoices.Add(invoice);
            await db.SaveChangesAsync();

            if (customer != null)
            {
                int points = total / 1000;  // one point per EGP 10 of eligible, settled sales
                if (method == "deferred") { customer.Debt += total; points = 0; }
                else if (method is "prepaid" or "prepaid_hours") customer.Balance -= total;
                customer.PrepaidSeconds -= usedSeconds;
                customer.Points += points;
                db.CustomerMoves.Add(new CustomerMove { CustomerId = customer.Id, InvoiceId = invoice.Id, ShiftId = shift?.Id,
                    Kind = method == "deferred" ? "deferred" : "purchase", Method = method, Amount = total, Seconds = usedSeconds,
                    Points = points, At = now, By = ctx.Current().FullName });
            }
            SessionAudit.Add(db, s, offlineClose ? "close_offline_confirmed_by_cashier" : "close", ctx);
            invoice.Number = $"INV-{ShopClock.Local(now):yyyyMMdd}-{invoice.Id:D4}";
            s.InvoiceId = invoice.Id;
            d.ConsoleState = "idle";
            if(d.IsVirtual) d.PadLocked = 1;
            d.InputLockReportedAt = null;
            await db.SaveChangesAsync();

            await tx.CommitAsync();
            if (!d.IsVirtual && !offlineClose && !LanRelayApi.IsRelay(d) && d.Type != "billiard")
            {
                // The bill on the TV: the player sees exactly what the cashier charged.
                var bill = $"فاتورة {d.Name}: {minutes} دقيقة = {TvOverlay.Egp(time)}" +
                           (items > 0 ? $" + طلبات {TvOverlay.Egp(items)}" : "") + $" | الإجمالي {TvOverlay.Egp(time + items)}. شكرًا لزيارتك";
                var target = new Device { Id = d.Id, Name = d.Name, Ip = d.Ip, Port = d.Port, Token = d.Token };
                _ = Task.Run(() => gw.Http.NotifyAsync(target, bill));
            }
            var full = await db.Invoices.Include(i => i.Lines).FirstAsync(i => i.Id == invoice.Id);
            return Results.Json(Dto.Invoice(full));
        });
    }

    private static async Task<Session?> OpenSession(AppDb db, int id)
    {
        var s = await db.Sessions.Include(x => x.Items).FirstOrDefaultAsync(x => x.Id == id);
        if (s == null || !SessionCalc.IsOpen(s)) return null;
        return s;
    }

    private static IResult NotFound() => Results.Json(new { error = "الجلسة مش موجودة" }, statusCode: 404);
    private static IResult Forbid() => Results.Json(new { error = "مش مسموح بالصلاحية دي" }, statusCode: 403);
}
