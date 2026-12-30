using CyberCafe.Api.Services;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api.Api;

public static class ConsoleApi
{
    public static void Map(WebApplication app)
    {
        app.MapGet("/api/health", () => Results.Json(new
        {
            ok = CyberCafe.Api.BootStatus.DbOk,
            service = "cybercafe",
            version = "1.8.3",
            staffJoinRevision = AuthApi.StaffJoinRevision,
            time = Clock.Now,
            dbOk = CyberCafe.Api.BootStatus.DbOk,
            dbError = CyberCafe.Api.BootStatus.DbOk ? null : "Database initialization failed; see server log"
        },statusCode: CyberCafe.Api.BootStatus.DbOk ? 200 : 503));

        // Latest app version for a platform (android/windows). Anonymous: every client checks on startup.
        app.MapGet("/api/app/version", async (string? platform, AppDb db) =>
        {
            var p = (platform ?? "android").Trim().ToLowerInvariant();
            if (p != "android" && p != "windows") p = "android";
            var rows = await db.Settings.IgnoreQueryFilters()
                .Where(s => s.ShopId == CyberCafe.Api.AppRelease.Scope && s.Key.StartsWith("app." + p + "."))
                .ToListAsync();
            string Get(string k) => rows.FirstOrDefault(r => r.Key == "app." + p + "." + k)?.Value ?? "";
            int.TryParse(Get("build"), out var build);
            int.TryParse(Get("min"), out var min);
            return Results.Json(new
            {
                platform = p,
                version = Get("ver"),
                build,
                url = Get("url"),
                notes = Get("notes"),
                minBuild = min,
                hasUpdate = build > 0
            });
        });

        // The panel the PlayStation draws over the game while there is no paid time (CTO1 image).
        app.MapGet("/console/overlay", async (HttpContext ctx, AppDb db) =>
        {
            var auth = ctx.Request.Headers.Authorization.ToString();
            var token = auth.StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase) ? auth[7..].Trim() : "";
            if (token.Length == 0) return Results.StatusCode(401);
            var device = await db.Devices.IgnoreQueryFilters().FirstOrDefaultAsync(d => d.Token == token && d.Active);
            if (device == null) return Results.StatusCode(401);
            db.TenantId = device.ShopId;
            var panel = await TvOverlay.ForDevice(db, device, Clock.Now);
            ctx.Response.Headers["X-Overlay-Rev"] = TvOverlay.Revision(panel).ToString();
            if (panel == null) return Results.NoContent();
            using var bmp = TvOverlay.Draw(panel);
            return Results.Bytes(TvOverlay.Encode(bmp), "application/octet-stream");
        });

        // "Device check" for the cashier: what is actually running on the console, in plain words.
        app.MapGet("/api/devices/{id:int}/diagnostics", async (int id, AppDb db, ConsoleGateways gw, IWebHostEnvironment env) =>
        {
            var d = await db.Devices.FirstOrDefaultAsync(x => x.Id == id);
            if (d == null) return Results.NotFound();
            var checks = new List<object>();
            void Add(string name, bool? ok, string detail) => checks.Add(new { name, ok, detail });
            if (d.Type=="ps4" && !d.IsVirtual)
            {
                var fresh=d.HeartbeatsEnabled && d.LastHeartbeatAt is long last &&
                    Clock.Now>=last && Clock.Now-last<=PadPricing.MaxGap && d.Controllers is >=0 and <=4;
                Add("عدد الدراعات",fresh ? true : null,fresh ? $"الدراعات المتصلة حاليًا: {d.Controllers}" :
                    "مفيش قراءة حديثة. اتأكد إن الجلسة شغالة واللعبة مفتوحة ونسخة العدّ موجودة.");
                var configured=d.MultiRate is >0 && d.MultiRate>d.HourlyRate;
                Add("سعر المالتي",configured ? true : null,configured ?
                    $"{Money.Label(d.MultiRate!.Value)} ج.م/ساعة بعد ثبات ٣ أو ٤ دراعات لمدة ١٠ ثواني" :
                    "حدد سعر مالتي أعلى من السنجل لتفعيل التحويل التلقائي.");
            }
            if (LanRelayApi.IsRelay(d))
            {
                var now=Clock.Now;
                Add("اتصال شبكة المحل",LanRelayApi.Connected(d,now),"الربط من تطبيق المحل على نفس الواي فاي؛ لا يحتاج لعبة مفتوحة");
                Add("نبضة البلجن داخل اللعبة",d.LastHeartbeatAt is long beat && now-beat<=45 && now>=beat,"افتح لعبة لتأكيد القفل وعدّ الدراعات. مؤقت الجلسة مستقل عن اللعبة");
                Add("حالة قفل الدراع",null,InputLockReport.Fresh(d,now));
                return Results.Json(new {device=d.Name,checks});
            }
            var health = await gw.Http.HealthAsync(d);
            var version = PayloadLauncher.VersionOf(health);
            Add("البايلود شغال على الجهاز", health.Ok, health.Ok ? (version ?? "") : (health.Error ?? "مش بيرد"));
            if (health.Ok)
                Add("نسخة البايلود محدّثة", version == PayloadLauncher.BundledVersion,
                    version == PayloadLauncher.BundledVersion ? version! : $"على الجهاز {version} والمطلوب {PayloadLauncher.BundledVersion}: دوس «ربط تلقائي»");
            var status = health.Ok ? await gw.Http.StatusAsync(d) : null;
            if (status?.Ok == true && status.Body is { ValueKind: JsonValueKind.Object } b &&
                b.TryGetProperty("enforcement", out var e) && e.ValueKind == JsonValueKind.Object)
            {
                var games = e.TryGetProperty("games", out var g) && g.TryGetInt32(out var gn) ? gn : 0;
                bool P(string k) => e.TryGetProperty("plugin", out var p) && p.TryGetProperty(k, out var v) && v.ValueKind == JsonValueKind.True;
                var log = e.TryGetProperty("pluginLog", out var l) ? l.GetString() ?? "" : "";
                bool P2(string k) => e.TryGetProperty(k, out var v) && v.ValueKind == JsonValueKind.True;
                if (d.Type == "ps4")
                {
                    Add("البلجن متسطّب في GoldHEN", P("installed"), "/data/GoldHEN/plugins/cybertime_input.prx");
                    Add("البلجن مفعّل لكل الألعاب", P("enabled"), "/data/GoldHEN/plugins.ini");
                    Add("لعبة مفتوحة دلوقتي", games > 0, games > 0 ? $"{games}" : "افتح لعبة عشان نكمّل الفحص");
                    if (games > 0)
                        Add("البلجن شغال جوه اللعبة", P("live"), P("live") ? "قفل الدراع والفاتورة على الشاشة شغالين"
                            : "مش شغال: فعّل Plugins من إعدادات GoldHEN، واقفل اللعبة وافتحها تاني");
                    Add("بلجن الاختبار (من قالب GoldHEN الرسمي) اشتغل", P2("testPlugin"),
                        P2("testPlugin") ? "GoldHEN بيشغّل البلجنات على الجهاز ده" : "لسه ما اشتغلش: اقفل اللعبة وافتحها تاني بعد «ربط تلقائي»");
                    string S(string k) => e.TryGetProperty(k, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() ?? "" : "";
                    var view = S("fsView");
                    Add("البايلود شايف ملفات الجهاز الحقيقية", view == "real" ? true : view == "sandboxed" ? false : null,
                        view == "real" ? "أيوه" : view == "sandboxed" ? "لأ: البايلود شغال في نسخة معزولة، فاللي بيكتبه مش بيوصل لـ GoldHEN" : "مش معروف");
                    Add("ملف plugins.ini زي ما البايلود شايفه", null, S("goldhenIni"));
                    Add("ملفات فولدر البلجنات", null, S("goldhenPlugins"));
                    Add("آخر حاجة كتبها البلجن", log.Length > 0 ? true : null, log.Length > 0 ? log : "البلجن ما اشتغلش في أي لعبة لحد دلوقتي");
                }
                else Add("ألعاب شغالة", games > 0, $"{games}");
            }
            else if (health.Ok) Add("قراءة حالة الجهاز", false, status?.Error ?? "التوكن غلط: دوس «ربط تلقائي»");
            // The real file system over GoldHEN FTP (not sandboxed) vs. what the payload sees.
            if (d.Type == "ps4" && LinkFtp.LocalIp(d.Ip, out var ftpIp))
            {
                var real = await LinkFtp.RealViewAsync(ftpIp, CancellationToken.None);
                bool installTried = false, installOk = false; string? installErr = null;
                if (real.Connected)
                {
                    // Provision or repair over FTP: install the plugin when it is missing (empty plugins folder /
                    // no plugins.ini), and rewrite plugins.ini clean when it drifted. This makes "فحص الجهاز"
                    // enough to set the plugin up even when the device was never paired through the HTTP service.
                    bool missing = real.Ini == null || !real.Ini.Contains("cybertime_input.prx");
                    bool drifted = real.Ini != null && real.Ini.Replace("\r", "").TrimEnd('\n') + "\n" != LinkFtp.MergePluginsIni(real.Ini);
                    if (missing || drifted)
                    {
                        var prxPath = PayloadLauncher.BundledPluginPath(env);
                        if (prxPath == null) installErr = "ملف البلجن مش موجود مع السيرفر (server/payload/cybertime_input.prx)";
                        else
                        {
                            installTried = true;
                            try { var ins = await LinkFtp.InstallPluginAsync(ftpIp, await File.ReadAllBytesAsync(prxPath, CancellationToken.None), CancellationToken.None); installOk = ins.Installed; installErr = ins.Error; }
                            catch (Exception ex) { installErr = ex.Message; }
                        }
                        if (installOk) real = await LinkFtp.RealViewAsync(ftpIp, CancellationToken.None);
                    }
                }
                if (!real.Connected) Add("FTP بتاع GoldHEN (الملفات الحقيقية)", false, "FTP مش بيرد: فعّل FTP Server من GoldHEN عشان نكمّل الفحص");
                else
                {
                    // The decisive line: did writing the plugin over FTP actually work on this console?
                    if (installTried) Add("تثبيت البلجن عبر FTP دلوقتي", installOk, installOk ? "اتكتب على الجهاز ✓ — اقفل اللعبة وافتحها" : "فشل الكتابة: " + (installErr ?? "سبب غير معروف"));
                    string Flat(string? t) => t == null ? "(الملف مش موجود)" : string.Join(" | ", t.Replace("\r", "").Split('\n', StringSplitOptions.RemoveEmptyEntries));
                    Add("Plugin Loader مفعّل في config.ini الحقيقي", real.LoaderEnabled,
                        real.LoaderEnabled ? "GoldHEN هيحمّل البلجنات" : "مش مفعّل: ده سبب إن ولا بلجن بيشتغل. «ربط تلقائي» بيفعّله — لو فضل لأ، GoldHEN عندك مش بيحفظ الإعداد");
                    var realHas = real.Ini?.Contains("cybertime_input.prx") == true;
                    Add("plugins.ini الحقيقي فيه بلجن سيبر تايم", realHas, Flat(real.Ini));
                    var files = string.Join(", ", real.Plugins.Replace("\r", "").Split('\n', StringSplitOptions.RemoveEmptyEntries).Select(Path.GetFileName));
                    Add("فولدر البلجنات الحقيقي فيه ملفاتنا", files.Contains("cybertime_input.prx"), files.Length > 0 ? files : "(فاضي أو مش موجود)");
                    Add("بلجن الاختبار اشتغل (من الملفات الحقيقية)", real.TestLoaded != null, real.TestLoaded?.Trim() ?? "لأ");
                    if (real.PluginLog != null) Add("سجل البلجن الحقيقي", true, Flat(real.PluginLog).Length > 300 ? Flat(real.PluginLog)[^300..] : Flat(real.PluginLog));
                }
            }
            return Results.Json(new { device = d.Name, checks });
        });

        // Staff preview of exactly what the TV shows (logged-in users only: /api is behind auth).
        app.MapGet("/api/devices/{id:int}/overlay.png", async (int id, AppDb db) =>
        {
            var device = await db.Devices.FirstOrDefaultAsync(d => d.Id == id);
            if (device == null) return Results.NotFound();
            var panel = await TvOverlay.ForDevice(db, device, Clock.Now);
            if (panel == null) return Results.NoContent();
            using var bmp = TvOverlay.Draw(panel);
            return Results.Bytes(TvOverlay.Png(bmp), "image/png");
        });

        app.MapPost("/console/events", async (HttpContext ctx, AppDb db, ILoggerFactory logs, ConsoleGateways gw) =>
        {
            var log = logs.CreateLogger("heartbeat");
            JsonDocument doc;
            try
            {
                doc = await JsonDocument.ParseAsync(ctx.Request.Body);
            }
            catch
            {
                return Results.Json(new { error = "bad json" }, statusCode: 400);
            }

            using (doc)
            {
                var root = doc.RootElement;
                string? reportedName = null;
                if (root.TryGetProperty("status", out var status) && status.ValueKind == JsonValueKind.Object &&
                    status.TryGetProperty("deviceName", out var dn))
                    reportedName = dn.GetString();

                var ip = ctx.Connection.RemoteIpAddress?.ToString();
                if (ip == "::1") ip = "127.0.0.1";

                // Hosted setup: the console is not on the shop LAN any more, so the token is the identity.
                string? token = null;
                var auth = ctx.Request.Headers.Authorization.ToString();
                if (auth.StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase)) token = auth[7..].Trim();
                if (string.IsNullOrEmpty(token)) token = ctx.Request.Headers["X-Guard-Token"].ToString();
                if (string.IsNullOrEmpty(token) && root.TryGetProperty("token", out var tk)) token = tk.GetString();

                Device? device = null;
                if (!string.IsNullOrWhiteSpace(token))
                    device = await db.Devices.IgnoreQueryFilters().FirstOrDefaultAsync(d => d.Token == token && d.Active);

                if (device == null)
                {
                    log.LogInformation("Heartbeat from unpaired console {Ip} ({Name})", ip, reportedName);
                    return Results.Json(new { ok = false, paired = false }, statusCode: 401);
                }

                db.TenantId = device.ShopId;
                await using var tx = await db.Database.BeginTransactionAsync();
                await ShiftApi.LockAsync(db);
                await db.Entry(device).ReloadAsync();
                if (!device.Active || device.Token != token) return Results.Json(new { ok = false, paired = false }, statusCode: 401);
                // A beat that was already in flight when the operator cut the link must not
                // bring the device back online or refresh its heartbeat timestamp.
                if (!device.HeartbeatsEnabled) return Results.Json(new { ok = true, paired = true, dormant = true });
                var now = Clock.Now;
                // Do not write on every beat: the timer comes from startedAt, so a beat only has to
                // keep the device fresh. Persist at most once every 15s unless something actually changed.
                var changed = !device.Online || device.LastError != null;
                var staleBy = now - (device.LastHeartbeatAt ?? 0);
                device.LastSeenAt = now;
                device.Online = true;
                device.LastError = null;

                // Separate real input-hook reports from timer events and virtual devices.
                var report = root.TryGetProperty("status", out var reportedStatus) ? InputLockReport.Read(reportedStatus) : InputLockReport.Read(default);
                if (device.InputLockState != report.State) { device.InputLockState=report.State; changed=true; }
                device.InputLockReportedAt=now;
                if (root.TryGetProperty("status", out var st) && st.ValueKind == JsonValueKind.Object)
                {
                    if (st.TryGetProperty("state", out var state) && state.ValueKind == JsonValueKind.String)
                    {
                        var next = state.GetString() ?? device.ConsoleState;
                        if (next != device.ConsoleState) { device.ConsoleState = next; changed = true; }
                    }
                    if (st.TryGetProperty("lockInput", out var lockInput) &&
                        (lockInput.ValueKind == JsonValueKind.True || lockInput.ValueKind == JsonValueKind.False))
                    {
                        var pad = lockInput.GetBoolean() ? 1 : 0;
                        if (pad != device.PadLocked) { device.PadLocked = pad; changed = true; }
                    }
                }

                if (root.TryGetProperty("events", out var events) && events.ValueKind == JsonValueKind.Array)
                {
                    foreach (var evt in events.EnumerateArray())
                    {
                        var type = evt.TryGetProperty("type", out var t) ? t.GetString() ?? "" : "";
                        if (type.Length == 0) continue;
                        var detail = evt.TryGetProperty("detail", out var det) ? det.GetString() : null;
                        await ApplyEvent(db, device, type, detail, now);
                        changed = true;
                    }
                }

                // A fresh controller count can promote a running session to multi.
                int? pads = root.TryGetProperty("status", out var pst) && pst.ValueKind == JsonValueKind.Object &&
                            pst.TryGetProperty("controllers", out var pc) && pc.ValueKind == JsonValueKind.Number && pc.TryGetInt32(out var pn) ? pn : null;
                var running = await db.Sessions.FirstOrDefaultAsync(x => x.DeviceId == device.Id && x.State == "running");
                var beforePads = device.Controllers;
                var beforeSince = device.ControllersAt;
                bool? ready = pst.ValueKind==JsonValueKind.Object && pst.TryGetProperty("multiReady",out var mr) &&
                    mr.ValueKind is JsonValueKind.True or JsonValueKind.False ? mr.GetBoolean() : null;
                var tier = PadPricing.Apply(db,device,running,device.PadLocked==0 && ready!=null ? pads : null,now,ready==true);
                device.LastHeartbeatAt = now;
                if (device.Controllers != beforePads || device.ControllersAt != beforeSince ||
                    device.ControllersAt!=null || (device.Controllers!=null && staleBy>=5)) changed=true;
                if (tier != null && running != null)
                {
                    changed = true;
                    var target = new Device { Id = device.Id, Name = device.Name, Ip = device.Ip, Port = device.Port, Token = device.Token };
                    var text = $"سيبر تايم: {pads} دراعات - اللعب بقى {tier.Label} بسعر {TvOverlay.Egp(tier.Rate)} في الساعة";
                    _ = Task.Run(() => gw.Http.NotifyAsync(target, text));
                }

                // An outdated payload keeps the old behaviour: tell the shop to re-link (which replaces it).
                if (root.TryGetProperty("status", out var vst) && vst.ValueKind == JsonValueKind.Object &&
                    vst.TryGetProperty("version", out var ver) && ver.ValueKind == JsonValueKind.String &&
                    ver.GetString() != PayloadLauncher.BundledVersion &&
                    !await db.Alarms.AnyAsync(a => a.DeviceId == device.Id && a.Type == "payload_outdated" && a.ResolvedAt == null))
                {
                    db.Alarms.Add(new Alarm { DeviceId = device.Id, DeviceName = device.Name, Type = "payload_outdated", CreatedAt = now,
                        Message = $"البايلود على الجهاز قديم ({ver.GetString()}): التجميد والفاتورة على الشاشة مش هيشتغلوا. افتح الجهاز ودوس «ربط تلقائي» عشان يتحدّث." });
                    changed = true;
                }
                else if (root.TryGetProperty("status", out var vst2) && vst2.ValueKind == JsonValueKind.Object &&
                    vst2.TryGetProperty("version", out var ver2) && ver2.GetString() == PayloadLauncher.BundledVersion &&
                    await db.Alarms.FirstOrDefaultAsync(a => a.DeviceId == device.Id && a.Type == "payload_outdated" && a.ResolvedAt == null) is { } stale)
                { stale.ResolvedAt = now; changed = true; }

                // PS4: a game is running but the CyberTime plugin is not inside it. The payload freezes that
                // game instead (so play is still blocked), but the bill cannot be drawn: tell the shop why.
                if (root.TryGetProperty("status", out var est) && est.ValueKind == JsonValueKind.Object &&
                    est.TryGetProperty("platform", out var plat) && plat.GetString() == "ps4" &&
                    est.TryGetProperty("enforcement", out var enf) && enf.ValueKind == JsonValueKind.Object &&
                    enf.TryGetProperty("games", out var gamesEl) && gamesEl.TryGetInt32(out var gamesN) &&
                    enf.TryGetProperty("plugin", out var plug) && plug.ValueKind == JsonValueKind.Object &&
                    plug.TryGetProperty("live", out var liveEl))
                {
                    var missing = gamesN > 0 && liveEl.ValueKind == JsonValueKind.False;
                    var openAlarm = await db.Alarms.FirstOrDefaultAsync(a => a.DeviceId == device.Id && a.Type == "plugin_missing" && a.ResolvedAt == null);
                    if (missing && openAlarm == null)
                    {
                        db.Alarms.Add(new Alarm { DeviceId = device.Id, DeviceName = device.Name, Type = "plugin_missing", CreatedAt = now,
                            Message = "البلجن مش شغال جوه اللعبة، فالجهاز هيتجمّد بدل ما يقفل الدراع ويعرض الفاتورة. فعّل Plugins من إعدادات GoldHEN، واقفل اللعبة وافتحها تاني." });
                        changed = true;
                    }
                    else if (!missing && gamesN > 0 && openAlarm != null) { openAlarm.ResolvedAt = now; changed = true; }
                }

                var live = await db.Sessions.AnyAsync(x => x.DeviceId == device.Id && (x.State == "running" || x.State == "paused"));
                if ((device.ConsoleState == "running" && !live) && !await db.Alarms.AnyAsync(a => a.DeviceId == device.Id && a.Type == "play_without_session" && a.ResolvedAt == null))
                {
                    db.Alarms.Add(new Alarm { DeviceId = device.Id, DeviceName = device.Name, Type = "play_without_session", Message = "الجهاز أبلغ إنه شغال من غير جلسة مسجلة", CreatedAt = now });
                    changed = true;
                }
                if (changed || staleBy >= 15)
                    await db.SaveChangesAsync();

                await tx.CommitAsync();
                var hb = await DevicesApi.HeartbeatMs(db);
                if (device.MultiRate is >0 && running!=null) hb=Math.Min(5000,hb);
                // overlayRev tells the payload when the TV panel (bill / no time) changed, so it re-fetches it.
                var overlayRev = TvOverlay.Revision(await TvOverlay.ForDevice(db, device, now));
                return Results.Json(new { ok = true, leaseSeconds = 300, intervalMs = hb, serverTime = now, overlayRev });
            }
        });
    }

    private static async Task ApplyEvent(AppDb db, Device device, string type, string? detail, long now)
    {
        db.ConsoleEvents.Add(new ConsoleEvent { ShopId = device.ShopId, DeviceId = device.Id, Type = type, Detail = detail, At = now });

        var open = await db.Sessions.IgnoreQueryFilters().FirstOrDefaultAsync(s => s.DeviceId == device.Id &&
            (s.State == "running" || s.State == "paused"));

        switch (type)
        {
            case "session_expired":
            case "session_stop":
                if (open != null)
                {
                    open.State = "ended";
                    if (open.PausedAt is long paused) open.PausedSeconds += (int)Math.Max(0, now - paused);
                    open.PausedAt = null;
                    open.EndedAt = type == "session_expired" ? Math.Min(now, open.StartedAt + open.PlannedMinutes * 60L + open.PausedSeconds) : now;
                    SessionAudit.Add(db, open, type == "session_expired" ? "elapsed" : "device_stop");
                    if (type == "session_stop" && SessionCalc.Remaining(open, now) > 0 && !await db.Alarms.AnyAsync(a => a.DeviceId == device.Id && a.Type == "early_stop" && a.ResolvedAt == null))
                        db.Alarms.Add(new Alarm { DeviceId = device.Id, DeviceName = device.Name, Type = "early_stop", Message = "الجهاز أبلغ إن الجلسة وقفت قبل ميعادها. راجع الفاتورة", CreatedAt = now });
                }
                device.ConsoleState = "idle";
                device.PadLocked = 1;
                break;
            case "session_start":
                device.ConsoleState = "running";
                break;
            case "session_pause":
                if (open?.State == "running") { open.State = "paused"; open.PausedAt = now; SessionAudit.Add(db, open, "device_pause"); }
                device.ConsoleState = "paused";
                break;
            case "session_resume":
                if (open != null && open.State == "paused")
                {
                    if (open.PausedAt is long p) open.PausedSeconds += (int)Math.Max(0, now - p);
                    open.PausedAt = null;
                    open.State = "running";
                    SessionAudit.Add(db, open, "device_resume");
                }
                device.ConsoleState = "running";
                break;
            case "lock_on":
                device.PadLocked = 1;
                break;
            case "lock_off":
                device.PadLocked = 0;
                break;
            case "lease_lost":
                db.Alarms.Add(new Alarm
                {
                    ShopId = device.ShopId,
                    DeviceId = device.Id,
                    DeviceName = device.Name,
                    Type = Alarms.LeaseLost,
                    Message = "الجهاز فصل الجلسة لوحده لأن الـ lease خلص (الشبكة قطعت أو السيستم وقف).",
                    CreatedAt = now
                });
                if (open != null)
                {
                    open.State = "ended";
                    if (open.PausedAt is long paused) open.PausedSeconds += (int)Math.Max(0, now - paused);
                    open.PausedAt = null;
                    open.EndedAt = now;
                    SessionAudit.Add(db, open, "lease_lost");
                }
                device.ConsoleState = "idle";
                device.PadLocked = 1;
                break;
        }
    }
}
