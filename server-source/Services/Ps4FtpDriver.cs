using System.Collections.Concurrent;
using System.Net;
using System.Text;
using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api.Services;

/// <summary>
/// Drives the in-game plugin directly over FTP, the way the lock has to work when no payload process
/// is running on the console (the robust path, matching how competitors do it): the server writes the
/// lock command and the TV panel to /data/cybertime on the PlayStation, and reads the plugin's
/// heartbeat back. The plugin needs nothing but GoldHEN loading it — no CyberTime payload required.
/// </summary>
public class Ps4FtpDriver : BackgroundService
{
    private readonly IServiceScopeFactory _scopes;
    private readonly ILogger<Ps4FtpDriver> _log;
    private readonly record struct Pushed(int Locked, int Rev, long FullAt);
    private readonly ConcurrentDictionary<int, Pushed> _state = new();
    private readonly ConcurrentDictionary<int, (string Ip, string Value)> _beats = new();

    public Ps4FtpDriver(IServiceScopeFactory scopes, ILogger<Ps4FtpDriver> log) { _scopes = scopes; _log = log; }

    protected override async Task ExecuteAsync(CancellationToken ct)
    {
        if (Environment.GetEnvironmentVariable("CYBERCAFE_FTP_DRIVER") == "0") return;
        while (!ct.IsCancellationRequested)
        {
            try { await Tick(ct); }
            catch (Exception ex) { _log.LogDebug(ex, "ps4 ftp driver tick"); }
            await Task.Delay(TimeSpan.FromSeconds(3), ct);
        }
    }

    private async Task Tick(CancellationToken ct)
    {
        using var scope = _scopes.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<AppDb>();
        var now = Clock.Now;
        var devices = await db.Devices.IgnoreQueryFilters()
            // A linked device (PairedAt set) with an IP is driven over FTP whether it paired through the
            // on-console HTTP service (Token set) or through the FTP-only link (no Token). The lock and bill
            // are decided here on the server and pushed as command files — no token needed for that.
            .Where(d => d.Active && d.RelayKey == null && !d.IsVirtual && d.Type == "ps4" && d.Ip != null && d.PairedAt != null && d.HeartbeatsEnabled)
            .ToListAsync(ct);
        foreach (var d in devices)
        {
            if (!LinkFtp.LocalIp(d.Ip, out var ip)) continue;
            db.TenantId = d.ShopId;
            var panel = await TvOverlay.ForDevice(db, d, now);
            var locked = panel != null;
            var rev = TvOverlay.Revision(panel);
            var prev = _state.TryGetValue(d.Id, out var p) ? p : new Pushed(-1, -1, 0);
            // Re-push everything every 15s too, so a console that rebooted and lost the files recovers on its own.
            var full = now - prev.FullAt >= 15;
            if (!full && locked == (prev.Locked == 1) && rev == prev.Rev)
            {
                if (d.Token == null) await ReadHeartbeat(ip, d, ct);
                continue;
            }
            if (FtpConsoleGateway.Transitioning(d.Id)) { if (d.Token == null) await ReadHeartbeat(ip, d, ct); continue; }
            try
            {
                await PushAsync(ip, d, panel, locked, now, ct);
                _state[d.Id] = new Pushed(locked ? 1 : 0, rev, full ? now : prev.FullAt);
            }
            catch (Exception ex) { _log.LogDebug(ex, "ps4 ftp push {Name}", d.Name); }
            if (d.Token == null) await ReadHeartbeat(ip, d, ct);
        }
        await db.SaveChangesAsync(ct);
    }

    private static async Task PushAsync(IPAddress ip, Device d, TvOverlay.Panel? panel, bool locked, long now, CancellationToken ct)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromSeconds(8));
        using var ch = new LinkFtp.Channel(ip, LinkFtp.FtpPortFor(d.Type));
        await ch.Connect(deadline.Token);
        try { await ch.Cmd("MKD /data", deadline.Token); } catch (IOException) { }
        try { await ch.Cmd("MKD /data/cybertime", deadline.Token); } catch (IOException) { }
        // "seq locked mode seconds flags" — the plugin reads locked and shows the panel when locked.
        var cmd = $"{now} {(locked ? 1 : 0)} 0 0 0\n";
        await ch.Store("/data/cybertime/ps4lock.cmd", Encoding.ASCII.GetBytes(cmd), deadline.Token);
        if (panel != null)
        {
            using var bmp = TvOverlay.Draw(panel);
            await ch.Store("/data/cybertime/overlay.bin", TvOverlay.Encode(bmp), deadline.Token);
            // Bill text for the in-game PlayStation notification (the safe, non-crashing message).
            var note = $"\u26D4 \u0644\u0627 \u064A\u0648\u062C\u062F \u0648\u0642\u062A \u2014 \u062A\u0648\u062C\u0647 \u0644\u0644\u0643\u0627\u0634\u064A\u0631 \u00B7 \u0627\u0644\u062D\u0633\u0627\u0628: {panel.TotalValue}";
            await ch.Store("/data/cybertime/notify.txt", Encoding.UTF8.GetBytes(note + "\n"), deadline.Token);
            // Drawn centered panel OFF by default. On a GPU-rendered game (e.g. PES 2019) the plugin's CPU-side
            // blit into the captured flip buffer does not reliably appear and can freeze the game's display —
            // which is what "اللعبة واقفة ومافيش رسم" was. The lock + the PlayStation notification carry the
            // message reliably with no freeze. Drawing a real centered panel over a GPU title needs the
            // competitor's video-out event-queue approach (on-device R&D), kept as separate future work.
            // Set CYBERCAFE_DRAW_PANEL=1 to re-enable the experimental blit.
            if (Environment.GetEnvironmentVariable("CYBERCAFE_DRAW_PANEL") == "1")
                await ch.Store("/data/cybertime/draw_panel", Encoding.ASCII.GetBytes("1\n"), deadline.Token);
            else
                try { await ch.Cmd("DELE /data/cybertime/draw_panel", deadline.Token); } catch (IOException) { }
        }
    }

    private async Task ReadHeartbeat(IPAddress ip, Device d, CancellationToken ct)
    {
        try
        {
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
            deadline.CancelAfter(TimeSpan.FromSeconds(6));
            using var ch = new LinkFtp.Channel(ip, LinkFtp.FtpPortFor(d.Type));
            await ch.Connect(deadline.Token);
            var hb = Encoding.ASCII.GetString(await ch.Read("/data/cybertime/heartbeat", 256, deadline.Token)).Trim();
            // The plugin writes a counter and monotonic timestamp each second. An old file
            // survives reboot/game exit, so only a CHANGE proves it is actually alive.
            if (hb.Length > 0)
            {
                var previous = _beats.TryGetValue(d.Id, out var old) ? old : ((string Ip, string Value)?)null;
                _beats[d.Id] = (ip.ToString(), hb);
                if (previous == null || previous.Value.Ip != ip.ToString() || previous.Value.Value == hb) return;
                var sample=PadPricing.ReadBeat(previous.Value.Value,hb);
                // Re-read rows under the checkout lock. Do not hold it across network I/O.
                using var scope=_scopes.CreateScope();
                var ledger=scope.ServiceProvider.GetRequiredService<AppDb>();
                ledger.TenantId=d.ShopId;
                await using var tx=await ledger.Database.BeginTransactionAsync(ct);
                await Api.ShiftApi.LockAsync(ledger);
                var device=await ledger.Devices.SingleOrDefaultAsync(x=>x.Id==d.Id && x.Active &&
                    !x.IsVirtual && x.Type=="ps4" && x.Ip==d.Ip && x.HeartbeatsEnabled &&
                    x.PairedAt==d.PairedAt && x.Token==null && x.RelayKey==null,ct);
                if(device==null) return;
                var live=await ledger.Sessions.FirstOrDefaultAsync(x=>x.DeviceId==d.Id && x.State=="running",ct);
                var at=Clock.Now;
                PadPricing.Apply(ledger,device,live,sample.Count,at,sample.Ready);
                device.LastHeartbeatAt=at;
                device.LastSeenAt=at;
                device.Online=true;
                device.InputLockState="plugin-ftp";
                device.InputLockReportedAt=at;
                await ledger.SaveChangesAsync(ct);
                await tx.CommitAsync(ct);
            }
        }
        catch (Exception ex) when (!ct.IsCancellationRequested) { _log.LogDebug(ex,"Controller status unavailable for device {Device}",d.Id); }
    }
}
