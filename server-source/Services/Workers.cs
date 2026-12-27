using System.Collections.Concurrent;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api.Services;

public record DiscoveredConsole(string Name, string Ip, int Port, string? TokenHint, string? Version, long LastSeen)
{
    public string Key => $"{Name}|{Ip}";
}

public class DiscoveryRegistry
{
    private readonly ConcurrentDictionary<string, DiscoveredConsole> _items = new();

    public void Upsert(DiscoveredConsole c) => _items[c.Key] = c;

    public IReadOnlyList<DiscoveredConsole> All(long now) =>
        _items.Values.Where(x => now - x.LastSeen < 120).OrderBy(x => x.Name).ToList();

    public DiscoveredConsole? Find(string name) =>
        _items.Values.FirstOrDefault(x => string.Equals(x.Name, name, StringComparison.OrdinalIgnoreCase));
}

public class DiscoveryService : BackgroundService
{
    private readonly DiscoveryRegistry _registry;
    private readonly ILogger<DiscoveryService> _log;
    private UdpClient? _udp;

    public DiscoveryService(DiscoveryRegistry registry, ILogger<DiscoveryService> log)
    {
        _registry = registry;
        _log = log;
    }

    protected override Task ExecuteAsync(CancellationToken stoppingToken)
    {
        try
        {
            _udp = new UdpClient();
            _udp.Client.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.ReuseAddress, true);
            _udp.Client.Bind(new IPEndPoint(IPAddress.Any, 34290));
            _udp.EnableBroadcast = true;
        }
        catch (Exception ex)
        {
            _log.LogWarning(ex, "UDP 34290 discovery unavailable; fixed IP pairing still works");
            _udp = null;
            return Task.CompletedTask;
        }

        _ = Task.Run(() => Loop(stoppingToken), stoppingToken);
        return Task.CompletedTask;
    }

    private async Task Loop(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            try
            {
                var packet = await _udp!.ReceiveAsync(ct);
                var text = Encoding.UTF8.GetString(packet.Buffer).Trim();
                if (text.Length == 0) continue;
                if (text == "PGUARD-DISCOVER") continue;

                using var doc = JsonDocument.Parse(text);
                var root = doc.RootElement;
                if (root.ValueKind != JsonValueKind.Object) continue;
                if (!root.TryGetProperty("service", out var svc) || svc.GetString() != "playtime-guard") continue;

                var name = root.TryGetProperty("name", out var n) ? n.GetString() ?? "PS" : "PS";
                var port = root.TryGetProperty("port", out var p) && p.TryGetInt32(out var pv) ? pv : 34288;
                var hint = root.TryGetProperty("tokenHint", out var h) ? h.GetString() : null;
                var version = root.TryGetProperty("version", out var v) ? v.GetString() : null;

                _registry.Upsert(new DiscoveredConsole(name, packet.RemoteEndPoint.Address.ToString(), port, hint, version, Clock.Now));
            }
            catch (OperationCanceledException) { break; }
            catch { /* keep listening */ }
        }
    }

    public void Probe()
    {
        if (_udp == null) return;
        var payload = Encoding.UTF8.GetBytes("PGUARD-DISCOVER");
        foreach (var target in new[] { "255.255.255.255", "127.0.0.1" })
        {
            try { _udp.Send(payload, payload.Length, new IPEndPoint(IPAddress.Parse(target), 34290)); }
            catch { }
        }
    }

    public override void Dispose()
    {
        try { _udp?.Dispose(); } catch { }
        base.Dispose();
    }
}

/// <summary>Marks consoles offline after 2 missed beats and raises the mid-session alarm.</summary>
public class MonitorWorker : BackgroundService
{
    private readonly IServiceScopeFactory _scopes;
    private readonly ILogger<MonitorWorker> _log;
    private readonly IWebHostEnvironment _env;
    private readonly ConsoleGateways _gw;
    private readonly ConcurrentDictionary<int, long> _relaunchAt = new();
    public const int RelaunchAfterSilence = 60;
    public const int RelaunchEvery = 90;
    // A console in rest mode (sleep) or a brief network blip stops heartbeats too. Don't cry "out of
    // control" (which now also rings a siren) until it has been silent this long, so short naps and
    // reconnects pass quietly. A genuinely gone/unplugged console still alarms within this window.
    public const int OfflineMidSessionGrace = 150;

    public MonitorWorker(IServiceScopeFactory scopes, ILogger<MonitorWorker> log, IWebHostEnvironment env, ConsoleGateways gw)
    {
        _scopes = scopes;
        _log = log;
        _env = env;
        _gw = gw;
    }

    /// <summary>A paired console that lost its payload (usually a reboot) gets the bundled payload again.
    /// The payload keeps its pairing file, so heartbeats resume without operator action.</summary>
    private void TryRelaunch(Device d, long now)
    {
        if (Environment.GetEnvironmentVariable("CYBERCAFE_AUTO_RELAUNCH") == "0") return;
        if (!LinkFtp.LocalIp(d.Ip, out var ip)) return;
        if (_relaunchAt.TryGetValue(d.Id, out var last) && now - last < RelaunchEvery) return;
        _relaunchAt[d.Id] = now;
        var path = PayloadLauncher.BundledElfPath(_env, d.Type);
        if (path == null) return;
        var name = d.Name;
        var type = d.Type;
        _ = Task.Run(async () =>
        {
            try
            {
                var res = await PayloadLauncher.LaunchAsync(ip, await File.ReadAllBytesAsync(path), null, CancellationToken.None, type);
                _log.LogInformation("Auto relaunch {Device}: {Result}", name, res.Sent ? $"sent to {res.Port}" : res.Error);
            }
            catch (Exception ex) { _log.LogWarning(ex, "Auto relaunch failed for {Device}", name); }
        });
    }

    private static async Task<bool> EndIfUnchanged(AppDb db, Session s, long at, long now, string reason, CancellationToken ct)
    {
        at = Math.Max(s.StartedAt, at);
        var paused = s.PausedSeconds + (s.PausedAt is long p ? (int)Math.Max(0, at - p) : 0);
        // Compare the state, device and timing fields to avoid clobbering a simultaneous transfer/extend/pause.
        var changed = await db.Sessions.IgnoreQueryFilters()
            .Where(x => x.Id == s.Id && x.DeviceId == s.DeviceId && x.State == s.State &&
                x.PlannedMinutes == s.PlannedMinutes && x.PausedSeconds == s.PausedSeconds &&
                x.PausedAt == s.PausedAt && x.Rate == s.Rate && x.RateFromElapsed == s.RateFromElapsed && x.EndedAt == null)
            .ExecuteUpdateAsync(x => x.SetProperty(y => y.State, "ended")
                .SetProperty(y => y.EndedAt, at).SetProperty(y => y.PausedAt, (long?)null)
                .SetProperty(y => y.PausedSeconds, paused).SetProperty(y => y.UpdatedAt, now), ct);
        if (changed > 0) SessionAudit.Add(db, s, reason);
        return changed > 0;
    }

    protected override async Task ExecuteAsync(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            try
            {
                using var scope = _scopes.CreateScope();
                var db = scope.ServiceProvider.GetRequiredService<AppDb>();
                var now = Clock.Now;
                var devices = await db.Devices.IgnoreQueryFilters().Where(d => d.Active).ToListAsync(ct);
                var openSessions = await db.Sessions.IgnoreQueryFilters()
                    .Where(s => s.State == "running" || s.State == "paused")
                    .ToListAsync(ct);

                foreach (var d in devices)
                {
                    var session = openSessions.FirstOrDefault(s => s.DeviceId == d.Id);
                    if (session?.State == "running" && SessionCalc.Remaining(session, now) == 0)
                    {
                        var end = session.StartedAt + session.PlannedMinutes * 60L + session.PausedSeconds;
                        if (await EndIfUnchanged(db, session, end, now, "elapsed", ct))
                        {
                            openSessions.Remove(session); session = null; d.PadLocked = 1;
                        }
                    }
                    if (d.IsVirtual || d.Type == "billiard")
                    {
                        d.Online = true;
                        d.LastSeenAt = now;
                        var vs = openSessions.FirstOrDefault(s => s.DeviceId == d.Id);
                        d.ConsoleState = vs == null ? "idle" : vs.State == "paused" ? "paused" : "running";
                        continue;
                    }

                    // Out-of-control rules: open new alarms, auto-resolve cleared ones.
                    {
                        var live = openSessions.FirstOrDefault(s => s.DeviceId == d.Id);
                        var issues = ControlWatch.Evaluate(d, live, now);
                        var openControl = await db.Alarms.IgnoreQueryFilters()
                            .Where(a => a.DeviceId == d.Id && a.ResolvedAt == null && ControlWatch.Types.Contains(a.Type)).ToListAsync(ct);
                        foreach (var issue in issues.Where(i => openControl.All(a => a.Type != i.Type)))
                        {
                            db.Alarms.Add(new Alarm { ShopId = d.ShopId, DeviceId = d.Id, DeviceName = d.Name, Type = issue.Type, Message = issue.Message, CreatedAt = now });
                            _log.LogWarning("Control alarm {Type} on {Device}", issue.Type, d.Name);
                        }
                        foreach (var a in openControl.Where(a => issues.All(i => i.Type != a.Type))) a.ResolvedAt = now;
                        var silentFor = now - (d.LastHeartbeatAt ?? d.PairedAt ?? now);
                        // Never restart a timer from a stale snapshot. The cashier must collect
                        // a stopped session; only relaunch an idle, fully paired HTTP payload.
                        if (live == null && d.PairedAt != null && d.Token != null && d.HeartbeatsEnabled && silentFor >= RelaunchAfterSilence)
                            TryRelaunch(d, now);
                    }

                    var wasOnline = d.Online;
                    var online = d.HeartbeatsEnabled && d.PairedAt != null && d.LastHeartbeatAt is long seen && now >= seen && now - seen <= 45;
                    d.Online = online;

                    var offlineFor = now - (d.LastHeartbeatAt ?? d.PairedAt ?? now);
                    if (!online && offlineFor >= OfflineMidSessionGrace)
                    {
                        var live = openSessions.FirstOrDefault(s => s.DeviceId == d.Id);
                        if (live != null)
                        {
                            // A transient Wi-Fi drop must not close a bill. Once the grace
                            // period passes, freeze it at the last confirmed heartbeat.
                            var cutoff = Math.Max(live.StartedAt, d.LastHeartbeatAt ?? d.LastSeenAt ?? live.StartedAt);
                            if (await EndIfUnchanged(db, live, Math.Min(now, cutoff), now, "device_offline", ct))
                            {
                                openSessions.Remove(live);
                                d.ConsoleState = "idle";
                                d.PadLocked = 1;
                            }
                            var exists = await db.Alarms.IgnoreQueryFilters().AnyAsync(a =>
                                a.DeviceId == d.Id && a.Type == Alarms.OfflineMidSession && a.ResolvedAt == null, ct);
                            if (!exists)
                            {
                                db.Alarms.Add(new Alarm
                                {
                                    ShopId = d.ShopId,
                                    DeviceId = d.Id,
                                    DeviceName = d.Name,
                                    Type = Alarms.OfflineMidSession,
                                    Message = $"الجهاز اختفى من الشبكة. الوقت يتوقف عند آخر نبضة مؤكدة بعد مهلة الانقطاع؛ راجع الحساب قبل التحصيل.",
                                    CreatedAt = now
                                });
                                _log.LogWarning("Console {Device} went offline mid-session", d.Name);
                            }
                        }
                    }
                    else if (online && !wasOnline)
                    {
                        var open = await db.Alarms.IgnoreQueryFilters()
                            .Where(a => a.DeviceId == d.Id && a.ResolvedAt == null && a.Type == Alarms.OfflineMidSession)
                            .ToListAsync(ct);
                        foreach (var a in open) a.ResolvedAt = now;
                    }
                }

                await db.SaveChangesAsync(ct);
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                _log.LogWarning(ex, "monitor tick failed");
            }

            try { await Task.Delay(1000, ct); } catch (OperationCanceledException) { break; }
        }
    }
}

/// <summary>Renews the console dead-man switch while a session is open.</summary>
public class LeaseWorker : BackgroundService
{
    private readonly IServiceScopeFactory _scopes;
    private readonly ConsoleGateways _gateways;
    private readonly ILogger<LeaseWorker> _log;

    public LeaseWorker(IServiceScopeFactory scopes, ConsoleGateways gateways, ILogger<LeaseWorker> log)
    {
        _scopes = scopes;
        _gateways = gateways;
        _log = log;
    }

    protected override async Task ExecuteAsync(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            try
            {
                using var scope = _scopes.CreateScope();
                var db = scope.ServiceProvider.GetRequiredService<AppDb>();
                var devices = await db.Devices.IgnoreQueryFilters().Where(d => d.Active && !d.IsVirtual).ToListAsync(ct);
                var open = await db.Sessions.IgnoreQueryFilters()
                    .Where(s => s.State == "running" || s.State == "paused")
                    .Select(s => s.DeviceId)
                    .ToListAsync(ct);

                foreach (var d in devices.Where(d => open.Contains(d.Id)))
                {
                    var leaseRow = await db.Settings.IgnoreQueryFilters()
                        .Where(x => x.ShopId == d.ShopId && x.Key == "leaseSeconds").Select(x => x.Value).FirstOrDefaultAsync(ct);
                    var leaseSeconds = int.TryParse(leaseRow, out var lsv) ? Math.Clamp(lsv,60,3600) : 300;
                    var res = await _gateways.For(d).LeaseAsync(d, leaseSeconds);
                    if (!res.Ok)
                    {
                        d.LastError = res.Error;
                        var exists = await db.Alarms.IgnoreQueryFilters().AnyAsync(a =>
                            a.DeviceId == d.Id && a.Type == Alarms.LeaseLost && a.ResolvedAt == null, ct);
                        if (!exists)
                        {
                            db.Alarms.Add(new Alarm
                            {
                                ShopId = d.ShopId,
                                DeviceId = d.Id,
                                DeviceName = d.Name,
                                Type = Alarms.LeaseLost,
                                Message = "تجديد الـ lease فشل. لو الجهاز ساب الشبكة الجلسة هتقفل لوحدها.",
                                CreatedAt = Clock.Now
                            });
                        }
                    }
                }

                await db.SaveChangesAsync(ct);
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                _log.LogWarning(ex, "lease tick failed");
            }

            try { await Task.Delay(20_000, ct); } catch (OperationCanceledException) { break; }
        }
    }
}
