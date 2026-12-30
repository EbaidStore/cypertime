using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api.Api;

public static class DevicesApi
{
    /// <summary>Refuses a new console when the shop already has as many as its plan allows.</summary>
    private static async Task<string?> LimitReached(AppDb db, HttpContext ctx)
    {
        var shop = ctx.CurrentShop();
        if (shop == null) return null;
        var limit = shop.DeviceLimit > 0 ? shop.DeviceLimit : 10;
        var used = await db.Devices.CountAsync(d => d.Active);
        if (used < limit) return null;
        return $"المحل وصل للحد الأقصى في خطته ({limit} جهاز). امسح جهاز مش مستخدم أو كلم صاحب السيستم يرقّي الخطة.";
    }

    private static bool Station(string? t) => t is "pc" or "ps4" or "ps5" or "billiard" or "racing" or "pingpong" or "cafe" or "foosball";
    private static bool Manual(string? t) => t is "billiard" or "racing" or "pingpong" or "cafe" or "foosball";
    private static bool ValidRate(decimal? value, bool optional = false) =>
        value is not decimal v || (v >= (optional ? 0m : 0.01m) && v <= 10000m && decimal.Round(v, 2) == v);
    private static bool ValidTiers(decimal single, decimal? dbl, decimal? multi) =>
        (dbl is null or 0 || dbl >= single) && (multi is null or 0 || multi >= (dbl is > 0 ? dbl.Value : single));
    private static async Task<bool> ReserveName(AppDb db, string name, int except = 0)
    {
        if (await db.Devices.AnyAsync(x => x.Id != except && x.Active && x.Name == name)) return false;
        // The existing unique DB index includes inactive rows. Free their old name without
        // deleting the device ID or changing the names already captured in invoices.
        var retired = await db.Devices.Where(x => x.Id != except && !x.Active && x.Name == name).ToListAsync();
        foreach (var item in retired) item.Name = $"[archived:{item.Id}:{Guid.NewGuid():N}]";
        if (retired.Count > 0) await db.SaveChangesAsync();
        return true;
    }

    public static void Map(WebApplication app)
    {
        app.MapGet("/api/devices", async (AppDb db) =>
        {
            var now = Clock.Now;
            var devices = await db.Devices.Where(d => d.Active)
                .OrderBy(d => d.SortOrder).ThenBy(d => d.Id).ToListAsync();
            var sessions = await db.Sessions.Include(s => s.Items)
                .Where(s => s.State == "running" || s.State == "paused" || s.State == "ended")
                .ToListAsync();
            return Results.Json(devices.Select(d =>
                Dto.Device(d, sessions.FirstOrDefault(s => s.DeviceId == d.Id), now)));
        });

        app.MapGet("/api/devices/{id:int}", async (int id, AppDb db) =>
        {
            var d = await db.Devices.FindAsync(id);
            if (d == null) return NotFound();
            var s = await db.Sessions.Include(x => x.Items)
                .FirstOrDefaultAsync(x => x.DeviceId == id &&
                    (x.State == "running" || x.State == "paused" || x.State == "ended"));
            var events = await db.ConsoleEvents.Where(e => e.DeviceId == id)
                .OrderByDescending(e => e.At).Take(20).ToListAsync();
            return Results.Json(new
            {
                device = Dto.Device(d, s, Clock.Now),
                events = events.Select(e => new { type = e.Type, detail = e.Detail, at = Clock.Iso(e.At) })
            });
        });

        // The local agent reports which consoles it sees alive on the shop LAN. We refresh their
        // heartbeat so the cloud dashboard shows them connected; devices left out go stale on their own.
        app.MapPost("/api/agent/report", async (AgentReportReq req, HttpContext ctx, AppDb db) =>
        {
            if (ctx.CurrentShop() == null) return Forbid();
            var reports = req.Devices ?? new List<AgentDeviceReport>();
            if (reports.Count == 0) return Results.Json(new { ok = true, updated = 0, serverTime = Clock.Now });
            var now = Clock.Now;
            var ids = reports.Select(r => r.Id).Distinct().ToList();
            var devices = await db.Devices.Where(d => ids.Contains(d.Id) && d.Active).ToListAsync();
            var byId = reports.GroupBy(r => r.Id).ToDictionary(g => g.Key, g => g.Last());
            var updated = 0;
            foreach (var d in devices)
            {
                if (d.IsVirtual || !byId.TryGetValue(d.Id, out var r)) continue;
                // A phone probe is advisory, not an authenticated payload heartbeat. In particular,
                // an off-site phone must never erase the last real heartbeat of a working console.
                if (r.Online) { d.LastSeenAt = now; updated++; }
            }
            if (updated > 0) await db.SaveChangesAsync();
            return Results.Json(new { ok = true, updated, serverTime = now });
        });

        app.MapPost("/api/devices", async (DeviceReq req, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.Can(Services.Perms.Devices)) return Forbid();
            if (string.IsNullOrWhiteSpace(req.Name) || req.Name.Trim().Length > 80)
                return CustomerApi.Error("اسم الجهاز مطلوب (حتى 80 حرف)");
            if (req.SortOrder is < 0 or > 100000) return CustomerApi.Error("ترتيب الجهاز غير صحيح");
            if (req.Type != null && !Station(req.Type)) return CustomerApi.Error("نوع الجهاز غير معروف");
            if (!ValidRate(req.HourlyRate, req.Type=="cafe") || !ValidRate(req.DoubleRate, true) || !ValidRate(req.MultiRate, true) || req.DefaultMinutes is < 1 or > 600)
                return CustomerApi.Error("راجع الأسعار والمدة الافتراضية");
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if(await RouterShiftApi.Busy(db)) return RouterShiftApi.Blocked();
            if(!ValidTiers(req.HourlyRate??25m,req.DoubleRate,req.MultiRate)) return CustomerApi.Error("سعر المالتي والزوجي لازم يكون زي السنجل أو أعلى");
            var name = req.Name.Trim();
            if (!await ReserveName(db, name))
                return Results.Json(new { error = "فيه جهاز بنفس الاسم" }, statusCode: 409);
            var overLimit = await LimitReached(db, ctx);
            if (overLimit != null) return Results.Json(new { error = overLimit, code = "device_limit" }, statusCode: 409);

            var maxOrder = await db.Devices.AnyAsync() ? await db.Devices.MaxAsync(d => d.SortOrder) : 0;
            var device = new Device
            {
                Name = name,
                Type = req.Type ?? "ps4",
                Ip = req.Ip?.Trim(),
                Port = req.Port,
                Token = req.Token?.Trim(),
                TokenHint = string.IsNullOrWhiteSpace(req.Token) ? null : req.Token!.Trim()[..Math.Min(4, req.Token!.Trim().Length)],
                IsVirtual = Manual(req.Type) || (req.IsVirtual ?? false),
                HourlyRate = req.Type=="cafe" ? 0 : req.HourlyRate is decimal r ? Money.ToPiastres(r) : 2500,
                DoubleRate = !Manual(req.Type) && req.DoubleRate is decimal dr && dr > 0 ? Money.ToPiastres(dr) : null,
                MultiRate = !Manual(req.Type) && req.MultiRate is decimal mr && mr > 0 ? Money.ToPiastres(mr) : null,
                DefaultMinutes = req.DefaultMinutes ?? 60,
                Notes = req.Notes,
                SortOrder = req.SortOrder ?? maxOrder + 1
            };
            db.Devices.Add(device);
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(Dto.Device(device, null, Clock.Now));
        });

        app.MapPut("/api/devices/{id:int}", async (int id, DeviceReq req, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.Can(Services.Perms.Devices)) return Forbid();
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if(await RouterShiftApi.Busy(db)) return RouterShiftApi.Blocked();
            var d = await db.Devices.FindAsync(id);
            if (d == null || !d.Active) return NotFound();
            if (req.SortOrder is < 0 or > 100000) return CustomerApi.Error("ترتيب الجهاز غير صحيح");
            if (req.Type != null && !Station(req.Type)) return CustomerApi.Error("نوع الجهاز غير معروف");
            if (!ValidRate(req.HourlyRate, req.Type=="cafe") || !ValidRate(req.DoubleRate, true) || !ValidRate(req.MultiRate, true) || req.DefaultMinutes is < 1 or > 600)
                return CustomerApi.Error("راجع الأسعار والمدة الافتراضية");
            if(!ValidTiers(req.HourlyRate??Money.Egp(d.HourlyRate),req.DoubleRate??(d.DoubleRate is int dr?Money.Egp(dr):null),req.MultiRate??(d.MultiRate is int mr?Money.Egp(mr):null))) return CustomerApi.Error("راجع ترتيب أسعار اللعب");
            if(req.Active==true && !d.Active) return CustomerApi.Error("أضف الجهاز من شاشة الأجهزة");
            bool hasOpen = await db.Sessions.AnyAsync(x => x.DeviceId == id && (x.State == "running" || x.State == "paused" || x.State == "ended"));
            if (hasOpen && ((req.Type != null && req.Type != d.Type) || (req.Ip != null && req.Ip.Trim()!=d.Ip) || (req.Port != null && req.Port!=d.Port) || (req.Token != null && req.Token.Trim()!=d.Token) || (req.IsVirtual is bool virtualValue && virtualValue != d.IsVirtual) || req.Active == false))
                return CustomerApi.Error("حصّل الجلسة أولاً قبل تغيير نوع الجهاز أو الربط", 409);
            if (req.Name != null)
            {
                var name = req.Name.Trim();
                if (name.Length is < 1 or > 80) return CustomerApi.Error("اسم الجهاز مطلوب (حتى 80 حرف)");
                if (!await ReserveName(db, name, d.Id)) return CustomerApi.Error("فيه جهاز بنفس الاسم", 409);
                d.Name = name;
            }
            if ((req.Type != null && req.Type != d.Type) || (req.Ip != null && req.Ip.Trim() != d.Ip) || (req.Port != null && req.Port != d.Port) || (req.Token != null && req.Token.Trim() != d.Token) || (req.IsVirtual is bool iv && iv != d.IsVirtual))
            {
                d.RelayKey=null; d.RelaySeenAt=null; d.PairedAt=null; d.Online=false; d.LastHeartbeatAt=null; d.LastSeenAt=null; d.InputLockReportedAt=null;
            }
            if (d.Type=="cafe" && req.Type is not (null or "cafe") && req.HourlyRate is not > 0)
                return CustomerApi.Error("حدد سعر الساعة للجهاز");
            if (req.Type != null) d.Type = req.Type;
            if (req.Ip != null) d.Ip = string.IsNullOrWhiteSpace(req.Ip) ? null : req.Ip.Trim();
            if (req.Port is int p && p > 0) d.Port = p;
            if (req.HourlyRate is decimal rate && rate > 0) d.HourlyRate = Money.ToPiastres(rate);
            if (req.DoubleRate is decimal dbl) d.DoubleRate = dbl > 0 ? Money.ToPiastres(dbl) : null;
            if (req.MultiRate is decimal multi) d.MultiRate = multi > 0 ? Money.ToPiastres(multi) : null;
            if (req.DefaultMinutes is int dm && dm > 0) d.DefaultMinutes = dm;
            if (req.SortOrder is int order) d.SortOrder = order;
            if (req.IsVirtual is bool v) d.IsVirtual = v;
            if (Manual(d.Type)) {
                d.IsVirtual = true;
                d.DoubleRate = d.MultiRate = null;
                if (d.Type == "cafe") d.HourlyRate = 0;
            }
            if(req.Active==false && await db.Bookings.AnyAsync(x=>x.DeviceId==id && x.State=="reserved" && x.EndAt>Clock.Now)) return CustomerApi.Error("راجع الحجوزات القادمة قبل تعطيل الجهاز",409);
            if (req.Active is bool a) d.Active = a;
            if (req.Notes != null) d.Notes = req.Notes;
            if (req.Token != null)
            {
                d.Token = string.IsNullOrWhiteSpace(req.Token) ? null : req.Token.Trim();
                d.TokenHint = d.Token == null ? null : d.Token[..Math.Min(4, d.Token.Length)];
            }
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            var open = await db.Sessions.Include(x => x.Items).FirstOrDefaultAsync(x => x.DeviceId == id && (x.State == "running" || x.State == "paused" || x.State == "ended"));
            return Results.Json(Dto.Device(d, open, Clock.Now));
        });

        app.MapDelete("/api/devices/{id:int}", async (int id, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.Can(Services.Perms.Devices)) return Forbid();
            await using var tx=await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if(await RouterShiftApi.Busy(db)) return RouterShiftApi.Blocked();
            var d = await db.Devices.FindAsync(id);
            if (d == null) return NotFound();
            var open = await db.Sessions.AnyAsync(s => s.DeviceId == id &&
                (s.State == "running" || s.State == "paused" || s.State == "ended"));
            if (open) return Results.Json(new { error = "فيه جلسة مفتوحة على الجهاز، اقفلها الأول" }, statusCode: 409);
            if(await db.Bookings.AnyAsync(x=>x.DeviceId==id && x.State=="reserved" && x.EndAt>Clock.Now)) return CustomerApi.Error("راجع الحجوزات القادمة قبل حذف الجهاز",409);
            d.Active = false;
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(new { ok = true });
        });

        app.MapPost("/api/devices/pair-found", async (PairFoundReq req, HttpContext ctx, AppDb db, ConsoleGateways gw, IWebHostEnvironment env) =>
        {
            if (!ctx.Can(Services.Perms.Devices)) return Forbid();
            if (string.IsNullOrWhiteSpace(req.Ip))
                return Results.Json(new { error = "محتاج عنوان الجهاز" }, statusCode: 400);

            var ip = req.Ip.Trim();
            var port = req.Port is int pp && pp > 0 ? pp : 34288;
            var name = string.IsNullOrWhiteSpace(req.Name) ? "PS4" : req.Name!.Trim();
            var token = string.IsNullOrWhiteSpace(req.Token) ? FtpToken.Read(ip) : req.Token!.Trim();
            if (string.IsNullOrWhiteSpace(token))
                return Results.Json(new { error = "مش قادر أقرا التوكن من الجهاز. اكتبه بإيدك من lan.json." }, statusCode: 400);

            var device = await db.Devices.FirstOrDefaultAsync(d => d.Name == name);
            if (device == null)
            {
                var overLimit = await LimitReached(db, ctx);
                if (overLimit != null) return Results.Json(new { error = overLimit, code = "device_limit" }, statusCode: 409);
                device = new Device { Name = name, Type = "ps4", HourlyRate = 2500, DefaultMinutes = 60, SortOrder = 99 };
                db.Devices.Add(device);
            }
            device.Ip = ip;
            device.Port = port;
            device.Token = token;
            device.TokenHint = token[..Math.Min(4, token.Length)];
            device.IsVirtual = false;
            device.Active = true;
            await db.SaveChangesAsync();

            // Push the payload binary first, then tell it where to send heartbeats.
            var payload = PayloadDeploy.Deploy(ip, env);

            var deviceRes = await gw.For(device).SetDeviceAsync(device, name);
            if (!deviceRes.Ok) { device.LastError = deviceRes.Error; await db.SaveChangesAsync(); return Results.Json(new { error = deviceRes.Error }, statusCode: 502); }

            var hb = await HeartbeatMs(db);
            var publicBase = await db.Settings.Where(x => x.Key == "publicBaseUrl").Select(x => x.Value).FirstOrDefaultAsync();
            var agentRes = await gw.For(device).SetAgentAsync(device, ShopApi.AgentUrl(publicBase, ctx.Request.Host.Port ?? 5080), hb, true);
            if (!agentRes.Ok) { device.LastError = agentRes.Error; await db.SaveChangesAsync(); return Results.Json(new { error = agentRes.Error }, statusCode: 502); }

            var health = await gw.For(device).HealthAsync(device);
            if (!health.Ok)
            {
                device.LastError = health.Error;
                await db.SaveChangesAsync();
                return Results.Json(new { error = "البايلود مش شغال على الجهاز: " + health.Error }, statusCode: 502);
            }

            device.PairedAt = Clock.Now;
            device.Online = true;
            device.HeartbeatsEnabled = true;
            device.LastSeenAt = Clock.Now;
            device.LastError = null;
            await db.SaveChangesAsync();
            return Results.Json(new { ok = true, id = device.Id, payload, device = Dto.Device(device, null, Clock.Now) });
        });

        app.MapPost("/api/devices/{id:int}/pair", async (int id, PairReq req, HttpContext ctx, AppDb db, ConsoleGateways gw, IWebHostEnvironment env) =>
        {
            if (!ctx.Can(Services.Perms.Devices)) return Forbid();
            var d = await db.Devices.FindAsync(id);
            if (d == null) return NotFound();

            if (!string.IsNullOrWhiteSpace(req.Ip)) d.Ip = req.Ip.Trim();
            if (req.Port is int p && p > 0) d.Port = p;
            if (d.Port is null or 0) d.Port = 34288;
            if (!string.IsNullOrWhiteSpace(req.Token))
            {
                d.Token = req.Token.Trim();
                d.TokenHint = d.Token[..Math.Min(4, d.Token.Length)];
            }

            if (string.IsNullOrWhiteSpace(d.Ip) || string.IsNullOrWhiteSpace(d.Token))
                return Results.Json(new { error = "محتاج IP والبورت والتوكن اللي في lan.json" }, statusCode: 400);

            var port = ctx.Request.Host.Port ?? 5080;
            var publicBase = await db.Settings.Where(x => x.Key == "publicBaseUrl").Select(x => x.Value).FirstOrDefaultAsync();
            var agentUrl = ShopApi.AgentUrl(publicBase, port);

            var payload = PayloadDeploy.Deploy(d.Ip, env);

            var deviceRes = await gw.For(d).SetDeviceAsync(d, d.Name);
            if (!deviceRes.Ok)
            {
                d.LastError = deviceRes.Error;
                await db.SaveChangesAsync();
                return Results.Json(new { error = deviceRes.Error }, statusCode: 502);
            }

            var hb2 = await HeartbeatMs(db);
            var agentRes = await gw.For(d).SetAgentAsync(d, agentUrl, hb2, true);
            if (!agentRes.Ok)
            {
                d.LastError = agentRes.Error;
                await db.SaveChangesAsync();
                return Results.Json(new { error = agentRes.Error }, statusCode: 502);
            }

            var health = await gw.For(d).HealthAsync(d);
            if (!health.Ok)
            {
                d.LastError = health.Error;
                await db.SaveChangesAsync();
                return Results.Json(new { error = "البايلود مش شغال على الجهاز: " + health.Error }, statusCode: 502);
            }

            d.PairedAt = Clock.Now;
            d.HeartbeatsEnabled = true;
            d.LastError = null;
            await db.SaveChangesAsync();
            return Results.Json(new { ok = true, agentUrl, payload, device = Dto.Device(d, null, Clock.Now) });
        });

        app.MapPost("/api/devices/{id:int}/unpair", async (int id, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.Can(Services.Perms.Devices)) return Forbid();
            await using var tx=await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if(await RouterShiftApi.Busy(db)) return RouterShiftApi.Blocked();
            var d = await db.Devices.FindAsync(id);
            if (d == null) return NotFound();
            if (await db.Sessions.AnyAsync(x=>x.DeviceId==id && (x.State=="running" || x.State=="paused" || x.State=="ended"))) return CustomerApi.Error("حصّل الجلسة قبل فك الربط",409);
            d.PairedAt = null; d.RelayKey=null; d.RelaySeenAt=null;
            d.Token = null;
            d.TokenHint = null;
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(new { ok = true });
        });

        /// <summary>Puts the payload in idle mode: heartbeats stop, pairing and any session stay intact.</summary>
        app.MapPost("/api/devices/{id:int}/disconnect", async (int id, HttpContext ctx, AppDb db, ConsoleGateways gw) =>
        {
            if (!ctx.Can(Services.Perms.Devices)) return Forbid();
            var d = await db.Devices.FindAsync(id);
            if (d == null) return NotFound();
            var res = await gw.For(d).DisconnectAsync(d);
            if (!res.Ok)
            {
                d.LastError = res.Error;
                await db.SaveChangesAsync();
                return Results.Json(new { error = res.Error }, statusCode: 502);
            }
            d.HeartbeatsEnabled = false;
            d.Online = false;
            d.LastError = null;
            db.ConsoleEvents.Add(new ConsoleEvent
            {
                ShopId = d.ShopId, DeviceId = d.Id, Type = "heartbeats_off",
                Detail = "قطع الاتصال من لوحة الأدمن", At = Clock.Now
            });
            await db.SaveChangesAsync();
            return Results.Json(new { ok = true, heartbeatsEnabled = false });
        });

        app.MapPost("/api/devices/{id:int}/reconnect", async (int id, HttpContext ctx, AppDb db, ConsoleGateways gw) =>
        {
            if (!ctx.Can(Services.Perms.Devices)) return Forbid();
            var d = await db.Devices.FindAsync(id);
            if (d == null) return NotFound();
            var hb = await HeartbeatMs(db);
            var publicBase = await db.Settings.Where(x => x.Key == "publicBaseUrl").Select(x => x.Value).FirstOrDefaultAsync();
            var agentUrl = ShopApi.AgentUrl(publicBase, ctx.Request.Host.Port ?? 5080);
            var res = await gw.For(d).SetAgentAsync(d, agentUrl, hb, true);
            if (!res.Ok)
            {
                d.LastError = res.Error;
                await db.SaveChangesAsync();
                return Results.Json(new { error = res.Error }, statusCode: 502);
            }
            d.HeartbeatsEnabled = true;
            d.LastError = null;
            db.ConsoleEvents.Add(new ConsoleEvent
            {
                ShopId = d.ShopId, DeviceId = d.Id, Type = "heartbeats_on",
                Detail = "إعادة الاتصال من لوحة الأدمن", At = Clock.Now
            });
            await db.SaveChangesAsync();
            return Results.Json(new { ok = true, heartbeatsEnabled = true, agentUrl });
        });

        app.MapPost("/api/devices/{id:int}/lock", async (int id, LockReq req, HttpContext ctx, AppDb db, ConsoleGateways gw) =>
        {
            if (ctx.CurrentShop() == null || !ctx.Can(Perms.Sessions)) return Forbid();
            await using var tx = await db.Database.BeginTransactionAsync();
            await ShiftApi.LockAsync(db);
            if(await RouterShiftApi.Busy(db)) return RouterShiftApi.Blocked();
            var d = await db.Devices.FindAsync(id);
            if (d == null) return NotFound();
            var locked = req.Locked ?? true;
            var session = await db.Sessions.FirstOrDefaultAsync(x => x.DeviceId == id && x.State == "running");
            if (!locked && (session == null || SessionCalc.Remaining(session, Clock.Now) <= 0))
                return CustomerApi.Error("لازم تبدأ جلسة قبل ما تفتح الدراع", 409);
            var res = await gw.For(d).LockAsync(d, locked);
            if (!res.Ok)
            {
                d.LastError = res.Error;
                await db.SaveChangesAsync();
                return Results.Json(new { error = res.Error }, statusCode: 502);
            }
            d.PadLocked = locked ? 1 : 0;
            if (session != null) SessionAudit.Add(db, session, locked ? "lock" : "unlock", ctx);
            await db.SaveChangesAsync();
            await tx.CommitAsync();
            return Results.Json(new { ok = true, locked });
        });

        app.MapPost("/api/devices/{id:int}/probe", async (int id, AppDb db, ConsoleGateways gw) =>
        {
            var d = await db.Devices.FindAsync(id);
            if (d == null) return NotFound();
            var res = await gw.For(d).HealthAsync(d);
            // A probe confirms only command response; it is not an inbound heartbeat.
            return Results.Json(new { ok = res.Ok, simulated = d.IsVirtual, heartbeatFresh = !d.IsVirtual && d.LastHeartbeatAt is long hb && Clock.Now >= hb && Clock.Now - hb <= 45, error = res.Error, body = res.Body });
        });

        app.MapGet("/api/discovery", async (HttpContext ctx, DiscoveryRegistry registry, AppDb db) =>
        {
            var port = ctx.Request.Host.Port ?? 5080;
            var publicBase = await db.Settings.Where(x => x.Key == "publicBaseUrl").Select(x => x.Value).FirstOrDefaultAsync();
            return Results.Json(new
            {
                agentUrl = ShopApi.AgentUrl(publicBase, port),
                lanIp = Net.LanIp(),
                found = registry.All(Clock.Now).Select(c => new
                {
                    name = c.Name,
                    ip = c.Ip,
                    port = c.Port,
                    tokenHint = c.TokenHint,
                    version = c.Version,
                    lastSeen = Clock.Iso(c.LastSeen)
                })
            });
        });

        app.MapPost("/api/discovery/scan", (DiscoveryService discovery) =>
        {
            discovery.Probe();
            return Results.Json(new { ok = true });
        });
    }

    private static IResult Forbid() => Results.Json(new { error = "الحاجة دي للمالك بس" }, statusCode: 403);
    private static IResult NotFound() => Results.Json(new { error = "الجهاز مش موجود" }, statusCode: 404);

    /// <summary>Heartbeat cadence we ask the console for. 5s by default: the timer is computed from
    /// startedAt on the server, so a beat only confirms state and does not need to be every second.</summary>
    internal static async Task<int> HeartbeatMs(AppDb db)
    {
        var raw = await db.Settings.Where(x => x.Key == "heartbeatMs").Select(x => x.Value).FirstOrDefaultAsync();
        return int.TryParse(raw, out var ms) ? Math.Clamp(ms, 2000, 30000) : 5000;
    }
}
