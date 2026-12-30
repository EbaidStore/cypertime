using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;
namespace CyberCafe.Api.Api;

public record TransferSessionReq(int TargetDeviceId);
public record MergeSessionReq(int TargetSessionId);
public record PlayRateReq(decimal HourlyRate, string? PlayLabel);

/// <summary>All transitions are tenant-scoped and transactional. Only virtual/manual devices
/// are allowed, because physical payload stop/start cannot be committed atomically with a DB write.</summary>
public static class AdvancedSessionsApi
{
    static IResult Bad(string error, int code = 409) => Results.Json(new { error }, statusCode: code);
    static bool Active(Session s, long now) => (s.State is "running" or "paused") && SessionCalc.Remaining(s, now) > 0;
    static bool Allowed(HttpContext ctx) => ctx.CurrentShop() != null && ctx.Can(Perms.Sessions);
    static async Task<bool> ShiftAllowed(AppDb db, HttpContext ctx) => !await db.Shifts.AnyAsync() || await db.Shifts.AnyAsync(s => s.ClosedAt == null && (ctx.IsOwner() || s.CashierId == ctx.Current().Id));
    public static void Map(WebApplication app)
    {
        app.MapPost("/api/sessions/{id:int}/transfer", async (int id, TransferSessionReq req, AppDb db, HttpContext ctx, ConsoleGateways gw) => {
            if (!Allowed(ctx)) return Bad("مش مسموح بنقل الجلسة", 403);
            await using var tx = await db.Database.BeginTransactionAsync(); await ShiftApi.LockAsync(db);
            if (!await ShiftAllowed(db, ctx)) return Bad("افتح وردية باسم الكاشير أولًا");
            var s = await db.Sessions.Include(x => x.Items).SingleOrDefaultAsync(x => x.Id == id);
            var now = Clock.Now; if (s == null || !Active(s, now)) return Bad("الجلسة مش متاحة للنقل");
            if (s.DeviceId == req.TargetDeviceId) return Bad("اختار جهاز تاني");
            var source = await db.Devices.FindAsync(s.DeviceId); var target = await db.Devices.FindAsync(req.TargetDeviceId);
            if (source == null || target == null || !target.Active) return Bad("الجهاز الجديد مش متاح");
            if ((source.Type=="cafe") != (target.Type=="cafe")) return Bad("انقل طلبات الترابيزة لترابيزة تانية فقط");
            if (LanRelayApi.IsRelay(source) != LanRelayApi.IsRelay(target) && !source.IsVirtual && !target.IsVirtual) return Bad("اربط الجهازين بنفس نظام التحكم قبل النقل");
            if (await db.Sessions.AnyAsync(x => x.DeviceId == target.Id && (x.State == "running" || x.State == "paused" || x.State == "ended"))) return Bad("الجهاز الجديد عليه جلسة مفتوحة");
            if (await BookingApi.Overlap(db, target.Id, now, now + SessionCalc.Remaining(s, now), null)) return Bad("الجهاز الجديد عنده حجز يتعارض مع الجلسة");
            if (await db.CafeOrders.AnyAsync(x => x.SessionId == s.Id && x.State == "pending")) return Bad("راجع طلبات الكافيه المعلقة أولًا");
            // Real console target must take over enforcement before we move the session, so the customer can
            // play on it. Start it with the time left; if that console can't be reached, nothing moves.
            if (!target.IsVirtual && target.Type != "billiard")
            {
                if (!LanRelayApi.Connected(target, now))
                    return Bad("الجهاز الجديد مش متصل بالشبكة، اتأكد إنه شغال");
                var remainMin = (int)Math.Max(1, (SessionCalc.Remaining(s, now) + 59) / 60);
                var leaseSetting = await db.Settings.Where(x => x.Key == "leaseSeconds").Select(x => x.Value).FirstOrDefaultAsync();
                var leaseSeconds = int.TryParse(leaseSetting, out var lsv) ? Math.Clamp(lsv, 60, 3600) : 300;
                var startRes = await gw.For(target).StartAsync(target, remainMin, s.Mode, s.Scope, leaseSeconds, true);
                if (!startRes.Ok) return Results.Json(new { error = $"مش قادر أبدأ على الجهاز الجديد: {startRes.Error}" }, statusCode: 502);
                if (s.State == "paused" && !(await gw.For(target).PauseAsync(target)).Ok)
                {
                    await gw.For(target).StopAsync(target, "none");
                    return Bad("تعذر إيقاف الجهاز الجديد؛ النقل لم يتم", 502);
                }
            }
            if (!source.IsVirtual)
            {
                var stop = await gw.For(source).StopAsync(source, "none");
                if (!stop.Ok)
                {
                    if (!target.IsVirtual && target.Type != "billiard") await gw.For(target).StopAsync(target, "none");
                    return Bad("تعذر قفل الجهاز القديم؛ النقل لم يتم", 502);
                }
            }
            // Keep the agreed tariff on transfer; rate changes require a separate audited owner action.
            source.InputLockReportedAt = target.InputLockReportedAt = null;
            source.Controllers = target.Controllers = null;
            source.ControllersAt = target.ControllersAt = null;
            int from = s.DeviceId; s.DeviceId = target.Id; source.ConsoleState = "idle"; source.PadLocked = 1; target.ConsoleState = s.State; target.PadLocked = s.State == "paused" ? 1 : 0;
            SessionAudit.Add(db, s, $"transfer:{from}->{target.Id}", ctx); await db.SaveChangesAsync(); await tx.CommitAsync();
            return Results.Json(Dto.Session(s, Clock.Now));
        });
        app.MapPost("/api/sessions/{id:int}/rate", async (int id, PlayRateReq req, AppDb db, HttpContext ctx) => {
            if (!Allowed(ctx)) return Bad("تغيير نمط اللعب غير مسموح", 403);
            var label = req.PlayLabel?.Trim(); if (string.IsNullOrWhiteSpace(label) || label.Length > 40 || req.HourlyRate is < 0.01m or > 10000m || decimal.Round(req.HourlyRate, 2) != req.HourlyRate) return Bad("راجع اسم نمط اللعب وسعر الساعة", 400);
            await using var tx = await db.Database.BeginTransactionAsync(); await ShiftApi.LockAsync(db);
            if (!await ShiftAllowed(db, ctx)) return Bad("افتح وردية أولًا");
            var s = await db.Sessions.Include(x => x.Items).SingleOrDefaultAsync(x => x.Id == id); var now = Clock.Now;
            if (s == null || !Active(s, now)) return Bad("الجلسة مش متاحة للتعديل");
            var device = await db.Devices.FindAsync(s.DeviceId); if (device == null) return Bad("الجهاز غير موجود");
            if (device.Type=="cafe") return Bad("الترابيزة للطلبات فقط");
            int newRate = Money.ToPiastres(req.HourlyRate); int previousRate = s.Rate;
            if (!ctx.IsOwner() && SessionCalc.TierRate(device, label) != newRate)
                return Bad("اختار سعرًا مسجلاً في الجهاز؛ السعر المخصص لصاحب المحل فقط", 403);
            device.ControllersAt=null;
            SessionCalc.ChangeRate(s, now, newRate, label); SessionAudit.Add(db, s, $"rate:{previousRate}->{newRate}:{label}", ctx);
            await db.SaveChangesAsync(); await tx.CommitAsync(); return Results.Json(Dto.Session(s, Clock.Now));
        });
        app.MapPost("/api/sessions/{id:int}/merge", async (int id, MergeSessionReq req, AppDb db, HttpContext ctx) => {
            if (!Allowed(ctx) || !ctx.Can(Perms.Invoices)) return Bad("دمج الحسابات يحتاج صلاحية الفواتير", 403);
            if (id == req.TargetSessionId) return Bad("اختار جلسة مختلفة");
            await using var tx = await db.Database.BeginTransactionAsync(); await ShiftApi.LockAsync(db);
            if (!await ShiftAllowed(db, ctx)) return Bad("افتح وردية باسم الحساب أولًا");
            var source = await db.Sessions.Include(x => x.Items).SingleOrDefaultAsync(x => x.Id == id);
            var target = await db.Sessions.Include(x => x.Items).SingleOrDefaultAsync(x => x.Id == req.TargetSessionId);
            var now = Clock.Now;
            if (source == null || target == null || !SessionCalc.IsOpen(source) || !Active(target, now)) return Bad("الجلسة المصدر لازم تكون غير محصلة والهدف شغال أو متوقف مؤقتًا");
            if (source.DeviceId == target.DeviceId) return Bad("لا يمكن دمج جلسات نفس الجهاز");
            var from = await db.Devices.FindAsync(source.DeviceId); var to = await db.Devices.FindAsync(target.DeviceId);
            if ((from?.Type=="cafe") != (to?.Type=="cafe")) return Bad("مينفعش دمج وقت لعب مع ترابيزة طلبات");
            if (from?.IsVirtual != true || to?.IsVirtual != true) return Bad("الدمج متاح حاليًا بين الأجهزة اليدوية فقط");
            if (await db.CafeOrders.AnyAsync(x => (x.SessionId == source.Id || x.SessionId == target.Id) && x.State == "pending")) return Bad("راجع طلبات الكافيه المعلقة قبل الدمج");
            long combined = SessionCalc.BillableSeconds(source, now) + target.PlannedMinutes * 60L + target.MergedSeconds;
            if (!SessionCalc.CanMergeItems(source,target) || combined > 7 * 86400L || (long)SessionCalc.TimeCharge(source, now) + SessionCalc.TimeCharge(target, now) > 100000000) return Bad("الحساب المدمج أكبر من حدود الأمان. حصّل الفواتير منفصلة");
            target.MergedSeconds += SessionCalc.BillableSeconds(source, now); target.MergedTimeCharge = checked(target.MergedTimeCharge + SessionCalc.TimeCharge(source, now));
            foreach (var line in source.Items.ToList()) { source.Items.Remove(line); target.Items.Add(line); line.SessionId = target.Id; }
            source.EndedAt ??= now; source.State = "merged"; source.MergedIntoSessionId = target.Id; from.ConsoleState = "idle"; from.PadLocked = 1;
            SessionAudit.Add(db, source, $"merged-into:{target.Id}", ctx); SessionAudit.Add(db, target, $"merged-from:{source.Id}", ctx);
            await db.SaveChangesAsync(); await tx.CommitAsync(); return Results.Json(Dto.Session(target, Clock.Now));
        });
    }
}
