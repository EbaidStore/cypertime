using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;
using System.Security.Cryptography;

namespace CyberCafe.Api.Api;

public record RelayClaim(string Key, string Instance, bool Online, string? State, bool GameLive, int? Controllers, int? OverlayRevision, bool MultiReady=false);
public static class LanRelayApi
{
    // This lease elects one LAN writer per console. The relay is only a transport;
    // the server session and invoice records remain authoritative.
    public static bool IsRelay(Device d) => d.RelayKey != null;
    public static long? LastContact(Device d) => IsRelay(d) ? d.RelaySeenAt : d.LastHeartbeatAt;
    public static bool Connected(Device d, long now) =>
        d.PairedAt != null && d.HeartbeatsEnabled && LastContact(d) is long seen && now >= seen && now-seen <= 45;
    private static IResult Bad(string message, int status=409) => Results.Json(new {error=message}, statusCode:status);

    public static void Map(WebApplication app)
    {
        app.MapPost("/api/devices/{id:int}/link/relay", async (int id, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.IsOwner() || ctx.CurrentShop()==null) return Bad("للإدارة فقط",403);
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if(await RouterShiftApi.Busy(db)) return RouterShiftApi.Blocked();
            var d = await db.Devices.SingleOrDefaultAsync(x=>x.Id==id && x.Active);
            if (d==null || d.Type!="ps4" || d.IsVirtual || !LinkFtp.LocalIp(d.Ip,out _)) return Bad("راجع نوع الجهاز وعنوانه");
            if (await db.Sessions.AnyAsync(x=>x.DeviceId==id && (x.State=="running" || x.State=="paused" || x.State=="ended")))
                return Bad("اقفل الجلسة الحالية قبل إعادة الربط");
            if (await db.Devices.AnyAsync(x=>x.Id!=id && x.Active && x.Ip==d.Ip && x.RelayKey!=null))
                return Bad("العنوان مربوط بجهاز آخر");
            d.RelayKey = Convert.ToHexString(RandomNumberGenerator.GetBytes(24));
            d.RelaySeenAt=null; d.RelayWriterId=null; d.RelayWriterUntil=null; d.PairedAt=null; d.Token=null; d.TokenHint=null;
            d.LastHeartbeatAt=null; d.LastSeenAt=null; d.Online=false; d.HeartbeatsEnabled=true;
            d.InputLockState=null; d.InputLockReportedAt=null; d.Controllers=null; d.ControllersAt=null;
            await db.SaveChangesAsync(); await tx.CommitAsync();
            return Results.Json(new {key=d.RelayKey});
        });

        app.MapGet("/api/relay/devices",async (HttpContext ctx,AppDb db) =>
        {
            if(ctx.CurrentShop()==null || !ctx.Can(Perms.Sessions)) return Bad("غير مسموح",403);
            return Results.Json(await db.Devices.Where(d=>d.Active && !d.IsVirtual && d.Type=="ps4" && d.HeartbeatsEnabled && d.RelayKey!=null)
                .Select(d=>new {id=d.Id,ip=d.Ip,key=d.RelayKey}).ToListAsync());
        });

        app.MapPost("/api/relay/{id:int}/poll",async (int id,RelayClaim req,HttpContext ctx,AppDb db) =>
        {
            if(ctx.CurrentShop()==null || !ctx.Can(Perms.Sessions)) return Bad("غير مسموح",403);
            if(!Guid.TryParse(req.Instance,out _)) return Bad("معرّف اتصال غير صالح",400);
            await using var tx=await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if(await RouterShiftApi.Busy(db)) return Results.Json(new {writer=false});
            var d=await db.Devices.SingleOrDefaultAsync(x=>x.Id==id && x.Active && x.RelayKey!=null);
            if(d==null || !string.Equals(d.RelayKey,req.Key,StringComparison.Ordinal)) return Bad("الجهاز غير مربوط",403);
            if(!d.HeartbeatsEnabled)return Results.Json(new {writer=false});
            var now=Clock.Now;
            if(d.RelayWriterUntil > now && d.RelayWriterId != req.Instance) return Results.Json(new {writer=false});
            if(!req.Online)
            {
                if(d.RelayWriterId==req.Instance) {
                    d.RelaySeenAt=null; d.Online=false; d.RelayWriterUntil=null; d.RelayWriterId=null;
                    d.Controllers=null; d.ControllersAt=null; d.InputLockReportedAt=null;
                    d.LastError="الربط المحلي غير متاح";
                    await db.SaveChangesAsync(); await tx.CommitAsync();
                }
                return Results.Json(new {writer=false,locked=true});
            }
            if(d.RelayWriterId!=req.Instance) d.ControllersAt=null;
            d.RelayWriterId=req.Instance; d.RelayWriterUntil=now+15;
            d.PairedAt??=now; d.RelaySeenAt=now; d.LastSeenAt=now; d.Online=true; d.LastError=null;
            var active=await db.Sessions.Include(s=>s.Items).FirstOrDefaultAsync(s=>s.DeviceId==id && (s.State=="running" || s.State=="paused" || s.State=="ended"));
            if(active?.State=="running" && SessionCalc.Remaining(active,now)==0)
            {
                SessionCalc.End(active,active.StartedAt+active.PlannedMinutes*60L+active.PausedSeconds);
                SessionAudit.Add(db,active,"elapsed",ctx);
            }
            d.ConsoleState=active?.State=="running" ? "running" : active?.State=="paused" ? "paused" : "idle";
            var locked=active==null || active.State!="running" || SessionCalc.Remaining(active,now)<=0;
            if(req.GameLive)
            {

                // A changing state.log confirms the game-side plugin, not merely the FTP connection.
                if(req.State is "locked" or "unlocked") { d.InputLockState=req.State; d.InputLockReportedAt=now; d.PadLocked=req.State=="locked"?1:0; }
                PadPricing.Apply(db,d,active,req.State=="unlocked" ? req.Controllers : null,now,req.MultiReady);
                d.LastHeartbeatAt=now;
            }
            else { d.Controllers=null; d.ControllersAt=null; d.InputLockReportedAt=null; }
            var bill=active==null?0:SessionCalc.TimeCharge(active,now)+SessionCalc.ItemsTotal(active);
            await db.SaveChangesAsync(); await tx.CommitAsync();
            var panel=locked ? await TvOverlay.ForDevice(db,d,now) : null;
            var revision=TvOverlay.Revision(panel);
            string? overlay=null;
            if(panel!=null && revision!=req.OverlayRevision) {
                using var bmp=TvOverlay.Draw(panel);
                overlay=Convert.ToBase64String(TvOverlay.Encode(bmp));
            }
            return Results.Json(new {writer=true,locked,remainingSeconds=locked?0:SessionCalc.Remaining(active!,now),billPiastres=bill,overlayRevision=revision,overlay,leaseUntil=now+15});
        });
    }
}
