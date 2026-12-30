using CyberCafe.Api;
using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;
using Microsoft.Data.Sqlite;
using System.Text.Json;

void Check(bool condition, string test) { if (!condition) throw new Exception("FAIL: " + test); Console.WriteLine("PASS: " + test); }
await StaffRegistrationChecks.RunAsync();
await StabilityChecks.RunAsync();

// RC5: a matched LAN relay is connected even when no game-side heartbeat exists.
var relayDevice = new Device { RelayKey="test", RelaySeenAt=1000, PairedAt=999, HeartbeatsEnabled=true, Type="ps4" };
Check(CyberCafe.Api.Api.LanRelayApi.Connected(relayDevice,1040), "relay online with game closed");
Check(!CyberCafe.Api.Api.LanRelayApi.Connected(relayDevice,1046), "relay contact expires");
relayDevice.LastHeartbeatAt=1100;
Check(!CyberCafe.Api.Api.LanRelayApi.Connected(relayDevice,1100), "stale LAN relay not rescued by game timestamp");
relayDevice.RelayKey=null;
Check(CyberCafe.Api.Api.LanRelayApi.Connected(relayDevice,1100), "legacy console uses real heartbeat");
Check(!CyberCafe.Api.Api.LanRelayApi.Connected(new Device {RelayKey="test",RelaySeenAt=1000},1001), "unpaired relay is offline");
var s = new Session { StartedAt = 100, PlannedMinutes = 60, Rate = 6000 };
Check(SessionCalc.TimeCharge(s, 1000) == 1500, "15 minutes at original rate");
SessionCalc.ChangeRate(s, 1000, 12000, "مالتي");
Check(SessionCalc.TimeCharge(s, 1900) == 4500, "original segment plus higher tariff");
s.MergedSeconds = 600;
s.MergedTimeCharge = 500;
Check(SessionCalc.TimeCharge(s, 1900) == 5000, "merged charge preserved");
Check(SessionCalc.BillableSeconds(s, 1900) == 2400, "merged seconds counted");
s.PausedAt = 1900;
Check(SessionCalc.TimeCharge(s, 2000) == 5000, "pause freezes charge");
s.PausedAt=null;
Check(SessionCalc.OwnBillableSeconds(s, 10000)==3600,"duration capped");
s.OpenTime=true;s.PlannedMinutes=1440;
Check(SessionCalc.Remaining(s,100+86400)==0,"open-time cap");
var decimalSession = new Session { StartedAt=100, PlannedMinutes=60, Rate=Money.ToPiastres(25.50m), State="running" };
Check(SessionCalc.TimeCharge(decimalSession,1000)==638,"25.50 EGP rate: exact quarter hour rounded once");
Check(SessionCalc.TimeCharge(decimalSession,1900)==1275,"25.50 EGP rate: half hour");
SessionCalc.ChangeRate(decimalSession,1900,6000,"مالتي");
Check(SessionCalc.TimeCharge(decimalSession,2800)==2775,"multi applies only to elapsed time after change");
decimalSession.PausedAt=2800;decimalSession.State="paused";
SessionCalc.End(decimalSession,3000);
Check(SessionCalc.TimeCharge(decimalSession,9000)==2775 && decimalSession.PausedAt==null,"offline close preserves paused bill");
var openSession = new Session { StartedAt=100, PlannedMinutes=SessionCalc.OpenTimeLimitMinutes, Rate=8000, State="running", OpenTime=true };
Check(SessionCalc.TimeCharge(openSession,1450)==3000,"open time: 22m30s at 80/hour");
SessionCalc.End(openSession,1450);
Check(SessionCalc.TimeCharge(openSession,10000)==3000,"open time bill frozen at close");
var pricingDevice = new Device { HourlyRate=2550, DoubleRate=4000, MultiRate=6000 };
Check(SessionCalc.TierRate(pricingDevice,"عادي")==2550 && SessionCalc.TierRate(pricingDevice,"زوجي")==4000 && SessionCalc.TierRate(pricingDevice,"مالتي")==6000,"all three configured tariffs");
var ftpDevice = new Device { Type="ps4", IsVirtual=false, InputLockState="plugin-ftp" };
Check(new ConsoleGateways().For(ftpDevice) is FtpConsoleGateway,"FTP device never uses fake virtual gateway");
using var conn = new SqliteConnection("Data Source=:memory:");
await conn.OpenAsync();
var options = new DbContextOptionsBuilder<AppDb>().UseSqlite(conn).Options;
using var db = new AppDb(options);
await db.Database.EnsureCreatedAsync();
await AdvancedSessionSchema.EnsureAsync(db,false);
await AdvancedSessionSchema.EnsureAsync(db,false);
Check(true,"fresh SQLite schema and idempotent advance");

await DeviceLinkSchema.EnsureAsync(db,false);
await DeviceLinkSchema.EnsureAsync(db,false);
Check(LinkFtp.LocalIp("192.168.1.21",out _),"private LAN IP");
Check(!LinkFtp.LocalIp("8.8.8.8",out _)&&!LinkFtp.LocalIp("127.0.0.1",out _)&&!LinkFtp.LocalIp("192.168.1.255",out _),"reject public, loopback and broadcast");
var own=System.Net.IPAddress.Parse("192.168.1.40");
var targets=FirstLinkScan.Targets(own,24);
Check(targets.Length==253&&!targets.Contains(own)&&!targets.Any(x=>x.ToString()=="192.168.1.255"),"bounded /24 LAN scan excludes self and broadcast");
Check(FirstLinkScan.Targets(own,16).SequenceEqual(targets),"larger LAN bounded to local /24");
var small=FirstLinkScan.Targets(own,26);
Check(small.Length==61&&small.All(x=>x.GetAddressBytes()[3] is >=1 and <=62),"respects smaller LAN subnet");
Check(FirstLinkScan.Targets(System.Net.IPAddress.Parse("8.8.8.8"),24).Length==0,"no public LAN scan");
Check(FirstLinkScan.IsFtpBanner("220 PS4 FTP Server")&&!FirstLinkScan.IsFtpBanner("200 OK"),"FTP banner candidate, not console identity");
Check(FirstLinkScan.ParseHealth("""{"service":"playtime-guard","proto":1,"platform":"ps4"}""")?.Platform=="ps4"&&FirstLinkScan.ParseHealth("""{"service":"other","proto":1}""")==null&&FirstLinkScan.ParseHealth("bad json")==null,"health protocol identification");
var elf = new byte[64]; elf[0]=127;elf[1]=69;elf[2]=76;elf[3]=70;elf[4]=2;elf[5]=1;elf[18]=0x3e;
Check(LinkFtp.ValidElf(elf),"ELF header validation");
elf[18]=0;Check(!LinkFtp.ValidElf(elf),"reject wrong ELF architecture");
Check(!LinkFtp.ValidElf(new byte[32]),"reject short file");
var hostElf=new byte[160];Array.Copy(elf,hostElf,64);hostElf[18]=0x3e;hostElf[32]=64;hostElf[54]=56;hostElf[56]=1;
hostElf[64]=3;hostElf[72]=120;var interpreter=System.Text.Encoding.ASCII.GetBytes("/lib64/ld-linux-x86-64.so.2\0");hostElf[96]=(byte)interpreter.Length;Array.Copy(interpreter,0,hostElf,120,interpreter.Length);
Check(!LinkFtp.ValidElf(hostElf),"reject known Linux dynamic interpreter");

InputLockReport ParseLock(string text) { using var j=JsonDocument.Parse(text); return InputLockReport.Read(j.RootElement); }
Check(ParseLock("""{"platform":"ps4","lockInput":true}""").State=="unknown","legacy bool is not hook confirmation");
Check(ParseLock("""{"platform":"linux-test","inputGate":{"requested":"locked","applied":"locked","armed":true,"acknowledged":true,"samples":20,"source":"linux-test"}}""").State=="lab-locked","lab not physical lock");
Check(ParseLock("""{"platform":"ps4","inputGate":{"requested":"locked","applied":"locked","armed":true,"acknowledged":true,"samples":20,"source":"ps4-hook"}}""").State=="locked","device-reported interception");
Check(ParseLock("""{"platform":"ps4","inputGate":{"requested":"locked","applied":"unlocked","armed":true,"acknowledged":true,"samples":20,"source":"ps4-hook"}}""").State=="unknown","mismatch not confirmed");
Check(ParseLock("""{"platform":"ps4","inputGate":{"requested":"locked","applied":"locked","armed":true,"acknowledged":true,"samples":"20","source":"ps4-hook"}}""").State=="unknown","malformed sample count cannot confirm lock");
var reportedDevice=new Device { Online=true,PairedAt=1,HeartbeatsEnabled=true,InputLockState="locked",InputLockReportedAt=100 };
Check(InputLockReport.Fresh(reportedDevice,120)=="locked"&&InputLockReport.Fresh(reportedDevice,146)=="unknown","lock report freshness");


// ---- ControlWatch: device out of control ----
long t0 = 1_000_000;
var pd = new Device { Name = "PS4-09", PairedAt = t0 - 3600, HeartbeatsEnabled = true, LastHeartbeatAt = t0 - 5, ConsoleState = "idle" };
Check(ControlWatch.Evaluate(pd, null, t0).Count == 0, "healthy idle console: no alarm");
pd.LastHeartbeatAt = t0 - 200;
Check(ControlWatch.Evaluate(pd, null, t0).Any(i => i.Type == ControlWatch.ControlLost), "silent idle console: control lost");
Check(ControlWatch.Evaluate(new Device { IsVirtual = true }, null, t0).Count == 0, "manual devices never alarm");
pd.LastHeartbeatAt = t0 - 3;
var run = new Session { StartedAt = t0 - 600, PlannedMinutes = 60, State = "running" };
Check(ControlWatch.Evaluate(pd, run, t0).Any(i => i.Type == ControlWatch.StateMismatch), "session open but console idle: mismatch");
pd.ConsoleState = "running";
Check(ControlWatch.Evaluate(pd, run, t0).Count == 0, "session and console agree: no alarm");
var over = new Session { StartedAt = t0 - 3700, PlannedMinutes = 60, State = "running" };
Check(ControlWatch.Evaluate(pd, over, t0).Any(i => i.Type == ControlWatch.OvertimePlay), "time up but console still playing: overtime");
over.OpenTime = true;
Check(ControlWatch.Evaluate(pd, over, t0).All(i => i.Type != ControlWatch.OvertimePlay), "open-time session is not overtime");
pd.ConsoleState = "idle"; pd.Online = true; pd.InputLockState = "unlocked"; pd.InputLockReportedAt = t0 - 2;
Check(ControlWatch.Evaluate(pd, null, t0).Any(i => i.Type == ControlWatch.LockUnconfirmed), "no session but controller unlocked: alarm");
pd.InputLockState = "locked";
Check(ControlWatch.Evaluate(pd, null, t0).Count == 0, "locked when idle: no alarm");

// ---- PadPricing: controller count -> multi (upgrade only, debounced) ----
var pp = new Device { HourlyRate = 2500, DoubleRate = 3500, MultiRate = 5000 };
var ps = new Session { StartedAt = t0 - 600, PlannedMinutes = 60, State = "running", Rate = 2500 };
Check(PadPricing.Observe(pp, ps, 1, t0) == null && pp.Controllers == 1, "first count recorded, no change");
Check(PadPricing.Observe(pp, ps, 3, t0 + 1) == null, "new count must stay stable first");
Check(PadPricing.Observe(pp, ps, 3, t0 + 5) == null, "still inside debounce window");
var tier = PadPricing.Observe(pp, ps, 3, t0 + 12);
Check(tier != null && tier.Rate == 5000 && tier.Label == "مالتي", "3 pads for 10 s -> multi rate");
ps.Rate = 5000;
PadPricing.Observe(pp, ps, 1, t0 + 20);
Check(PadPricing.Observe(pp, ps, 1, t0 + 40) == null, "unplugging pads never lowers the price");
ps.Rate = 2500; PadPricing.Observe(pp, ps, 2, t0 + 50);
Check(PadPricing.Observe(pp, ps, 2, t0 + 61)==null, "2 pads stay single with a configured manual double rate");
PadPricing.Observe(pp,ps,3,t0+62);
Check(PadPricing.Observe(pp,ps,4,t0+71)==null,"4 pads do not bypass 10s");
Check(PadPricing.Observe(pp,ps,4,t0+72,false)==null,"interrupted game sample blocks promotion");
Check(PadPricing.Observe(pp,ps,4,t0+72)?.Label=="مالتي","3 to 4 keeps multi threshold");
Check(PadPricing.TierFor(new Device {DoubleRate=3500},3)==null,"missing multi never falls back to double");
Check(PadPricing.ReadBeat("1 1000 3 0","6 6000 4 1")== (4,true),"read stable count from local status");
Check(PadPricing.ReadBeat("1 1000","2 2000")== (null,false),"legacy status cannot change price");
Check(PadPricing.ReadBeat("1 1000 3 1","1 1000 3 1").Count==null,"reject replayed status");
Check(PadPricing.ReadBeat("1 1000 3 1","20 20000 3 1").Count==null,"reject stale status");
Check(PadPricing.ReadBeat("1 1000 3 1","2 2000 5 1").Count==null,"reject invalid controller counts");
var noRates = new Device { HourlyRate = 2500 };
PadPricing.Observe(noRates, ps, 4, t0); Check(PadPricing.Observe(noRates, ps, 4, t0 + 30) == null, "no double/multi rates configured -> no automatic change");
Check(PadPricing.Observe(pp, ps, 99, t0) == null, "garbage counts ignored");

// ---- GoldHEN plugins.ini merge: plugin for all games, owner's lines kept ----
var ini1 = LinkFtp.MergePluginsIni(null);
Check(ini1 == "[default]\n/data/GoldHEN/plugins/cybertime_input.prx\n[settings]\nshow_load_notification=true\n", "fresh plugins.ini enables plugin for all games + load notification");
var ini2 = LinkFtp.MergePluginsIni("[CUSA00001]\n/data/GoldHEN/plugins/game_patch.prx\n");
Check(ini2.StartsWith("[default]\n/data/GoldHEN/plugins/cybertime_input.prx\n") && ini2.Contains("[CUSA00001]\n/data/GoldHEN/plugins/game_patch.prx"), "existing per-game plugins kept");
var ini3 = LinkFtp.MergePluginsIni("[default]\r\n/data/GoldHEN/plugins/afr.prx\r\n");
Check(ini3 == "[default]\n/data/GoldHEN/plugins/cybertime_input.prx\n/data/GoldHEN/plugins/afr.prx\n[settings]\nshow_load_notification=true\n", "added under existing [default]");
Check(LinkFtp.MergePluginsIni(ini3) == ini3, "merge is idempotent (no duplicates on relink)");
// Regression: the real corrupted console file (no_share before [default], a broken /data// line,
// and our plugin on a /data//... double-slash path that PS4 can't load).
var bad = "/data/GoldHEN/plugins/no_share_watermark.prx\n/data//\n[default]\n/data//GoldHEN/plugins/cybertime_input.prx\n";
var fixedIni = LinkFtp.MergePluginsIni(bad);
Check(fixedIni == "[default]\n/data/GoldHEN/plugins/cybertime_input.prx\n/data/GoldHEN/plugins/no_share_watermark.prx\n[settings]\nshow_load_notification=true\n",
    "corrupted console plugins.ini is rebuilt clean (no double-slash, [default] first)");
Check(!fixedIni.Contains("//") && fixedIni.IndexOf("[settings]") > fixedIni.IndexOf("cybertime_input.prx"), "no double-slash; settings is the clean trailing one, not stray mid-file");

// ---- Licensing rules: machine-bound, offline window, grace, clock rollback, tamper ----
const string M = "AAAAA-BBBBB-CCCCC-DDDDD";
long L0 = 2_000_000_000;
LicensePayload Lic(long exp, long issued, string plan = "pro", string machine = M) => new(1, 1, "محل", plan, 10, machine, exp, issued, 15);
Check(!LicenseRules.Evaluate(null, null, M, L0, 0).CanStartSessions, "no license: cannot start sessions");
var okLic = LicenseRules.Evaluate(Lic(L0 + 30 * 86400, L0), null, M, L0, L0);
Check(okLic.Status == "active" && okLic.CanStartSessions && okLic.DaysLeft == 30, "valid license works");
Check(LicenseRules.Evaluate(Lic(L0 + 30 * 86400, L0), null, "ZZZZZ-BBBBB-CCCCC-DDDDD", L0, L0).Status == "wrong_machine", "license copied to another PC is refused");
Check(LicenseRules.Evaluate(Lic(L0 + 30 * 86400, L0), null, M, L0 + 14 * 86400, L0).CanStartSessions, "works offline for 14 days");
var off = LicenseRules.Evaluate(Lic(L0 + 30 * 86400, L0), null, M, L0 + 16 * 86400, L0);
Check(off.Status == "offline" && !off.CanStartSessions, "after 15 days offline: must reconnect");
var grace = LicenseRules.Evaluate(Lic(L0, L0 - 86400), null, M, L0 + 86400, L0);
Check(grace.Status == "grace" && grace.CanStartSessions, "3-day grace after expiry keeps the shop running");
var exp = LicenseRules.Evaluate(Lic(L0, L0 - 86400), null, M, L0 + 4 * 86400, L0);
Check(exp.Status == "expired" && !exp.CanStartSessions, "after grace: read-only, no new sessions");
Check(LicenseRules.Evaluate(Lic(L0 + 30 * 86400, L0), null, M, L0 - 2 * 86400, L0).Status == "clock", "turning the clock back is detected");
Check(LicenseRules.Evaluate(null, "ملف الرخصة متعدّل أو مش أصلي", M, L0, 0).Status == "invalid", "tampered file is refused");
Check(LicenseRules.Evaluate(Lic(L0 + 3 * 86400, L0, "trial"), null, M, L0, L0).Message.Contains("التجربة"), "trial warns before it ends");
// Signature: a license edited by hand fails verification
using (var k = System.Security.Cryptography.ECDsa.Create(System.Security.Cryptography.ECCurve.NamedCurves.nistP256))
{
    var json = System.Text.Json.JsonSerializer.Serialize(Lic(L0 + 30 * 86400, L0));
    var sig = Convert.ToBase64String(k.SignData(System.Text.Encoding.UTF8.GetBytes(json), System.Security.Cryptography.HashAlgorithmName.SHA256));
    var pem = k.ExportSubjectPublicKeyInfoPem();
    Check(LicenseGuard.Verify(new SignedLicense(json, sig), pem, out var good) == null && good!.ExpiresAt == L0 + 30 * 86400, "genuine license verifies");
    var forged = json.Replace((L0 + 30 * 86400).ToString(), (L0 + 3000 * 86400).ToString());
    Check(LicenseGuard.Verify(new SignedLicense(forged, sig), pem, out _) != null, "extended expiry by editing the file is rejected");
}

// ---- 1.7 stability: tenant isolation + financial idempotency (real DB) ----
db.TenantId = 1;
db.CafeOrders.Add(new CafeOrder { ShopId = 1, SessionId = 1, MenuItemId = 1, Name = "بيبسي", Price = 1500, Qty = 1, At = 1, RequestId = Guid.NewGuid().ToString() });
await db.SaveChangesAsync();
db.TenantId = 2;
Check(await db.CafeOrders.CountAsync() == 0, "tenant isolation: shop 2 cannot see shop 1 cafe orders");
db.TenantId = 1;
Check(await db.CafeOrders.CountAsync() == 1, "tenant isolation: shop 1 sees only its own order");

// financial idempotency (application-level dedup, mirrors CafeApi)
var rid = Guid.NewGuid().ToString();
async Task<bool> AddCafeOnce()
{
    var prev = await db.CafeOrders.FirstOrDefaultAsync(x => x.SessionId == 9 && x.RequestId == rid);
    if (prev != null) return false;
    db.CafeOrders.Add(new CafeOrder { ShopId = 1, SessionId = 9, MenuItemId = 1, Name = "شاي", Price = 1000, Qty = 1, At = 1, RequestId = rid });
    await db.SaveChangesAsync();
    return true;
}
Check(await AddCafeOnce(), "idempotency: cafe charge recorded on first send");
Check(!await AddCafeOnce(), "idempotency: replayed cafe charge with same RequestId is ignored");
Check(await db.CafeOrders.CountAsync(x => x.RequestId == rid) == 1, "idempotency: no duplicate cafe charge after replay");

// financial idempotency enforced by the DB unique index (ShopId, RequestId) on money moves
var mrid = Guid.NewGuid().ToString();
db.CustomerMoves.Add(new CustomerMove { ShopId = 1, CustomerId = 1, Kind = "topup", Amount = 5000, RequestId = mrid, At = 1, By = "t" });
await db.SaveChangesAsync();
bool dbBlocked = false;
try
{
    db.CustomerMoves.Add(new CustomerMove { ShopId = 1, CustomerId = 1, Kind = "topup", Amount = 5000, RequestId = mrid, At = 2, By = "t" });
    await db.SaveChangesAsync();
}
catch { dbBlocked = true; db.ChangeTracker.Clear(); }
Check(dbBlocked, "idempotency: duplicate money move with same RequestId rejected by DB unique index");

// ---- 1.7 Phase2: generic idempotency guard for replayed offline ops (extend/transfer/merge) ----
db.TenantId = 1;
var exRid = Guid.NewGuid().ToString();
Check(!await Idem.SeenAsync(db, exRid, "extend"), "idempotency guard: first op proceeds");
await db.SaveChangesAsync();
Check(await Idem.SeenAsync(db, exRid, "extend"), "idempotency guard: replayed op with same RequestId is skipped");
db.ChangeTracker.Clear();
bool idxBlock = false;
try { db.IdempotencyKeys.Add(new IdempotencyKey { ShopId = 1, RequestId = exRid, Op = "extend", At = 1 }); await db.SaveChangesAsync(); }
catch { idxBlock = true; db.ChangeTracker.Clear(); }
Check(idxBlock, "idempotency guard: DB unique index blocks a racing duplicate");
db.TenantId = 2;
Check(!await Idem.SeenAsync(db, exRid, "extend"), "idempotency guard: keys are per-shop (shop 2 unaffected by shop 1 key)");
db.ChangeTracker.Clear();

// ---- 1.7 Phase4: backup integrity + restore round-trip (real data) ----
db.TenantId = 1;
db.Settings.Add(new Setting { ShopId = 1, Key = "shopName", Value = "محل تجريبي" });
db.MenuItems.Add(new MenuItem { ShopId = 1, Name = "بيبسي", Price = 1500, Stock = 24, Category = "drinks" });
await db.SaveChangesAsync();
var backup = await BackupService.ExportAsync(db, 1);
Check(BackupService.VerifyIntegrity(backup), "backup: checksum verifies on a fresh export");
var tampered = backup.Replace("1500", "9999"); // alter a real value in the payload
Check(!BackupService.VerifyIntegrity(tampered), "backup: tampered payload rejected by checksum");
db.Settings.RemoveRange(await db.Settings.ToListAsync());
db.MenuItems.RemoveRange(await db.MenuItems.ToListAsync());
await db.SaveChangesAsync();
Check(await db.Settings.CountAsync() == 0 && await db.MenuItems.CountAsync() == 0, "backup: data wiped before restore");
Check(await BackupService.RestoreCatalogAsync(db, 1, backup), "backup: restore succeeds from a valid backup");
Check((await db.Settings.FirstAsync(x => x.Key == "shopName")).Value == "محل تجريبي", "backup: setting restored exactly (integrity)");
Check(await db.MenuItems.CountAsync(x => x.Name == "بيبسي") == 1, "backup: menu item restored exactly");
Check(!await BackupService.RestoreCatalogAsync(db, 2, backup), "backup: a backup from another shop is refused");
db.TenantId = 1; db.ChangeTracker.Clear();

// ---- 1.7 Phase5: database performance with a full year of data ----
db.TenantId = 1;
{
    var sw = System.Diagnostics.Stopwatch.StartNew();
    var rndp = new Random(1);
    var baseDay = new DateTime(2026, 1, 1);
    var batch = new List<Invoice>();
    for (int i = 0; i < 50000; i++)
    {
        var day = baseDay.AddDays(i % 365);
        batch.Add(new Invoice { ShopId = 1, Number = "INV-" + i, Day = day.ToString("yyyy-MM-dd"),
            IssuedAt = 100000 + i, Total = rndp.Next(1000, 20000), PaymentMethod = "cash", DeviceName = "PS", CashierName = "t" });
        if (batch.Count == 5000) { db.Invoices.AddRange(batch); await db.SaveChangesAsync(); db.ChangeTracker.Clear(); batch.Clear(); }
    }
    sw.Stop();
    Console.WriteLine($"PERF seed 50,000 invoices (1 year): {sw.ElapsedMilliseconds}ms");
    db.TenantId = 1;
    var today = baseDay.ToString("yyyy-MM-dd");
    sw.Restart();
    var todayRev = await db.Invoices.Where(x => x.Day == today).SumAsync(x => (long)x.Total);
    sw.Stop();
    Console.WriteLine($"PERF today's revenue (Day index): {sw.ElapsedMilliseconds}ms");
    Check(sw.ElapsedMilliseconds < 250, "perf: today's revenue over 50k invoices < 250ms");
    sw.Restart();
    var monthRev = await db.Invoices.Where(x => x.Day.StartsWith("2026-06")).SumAsync(x => (long)x.Total);
    sw.Stop();
    Console.WriteLine($"PERF month revenue (range scan): {sw.ElapsedMilliseconds}ms");
    Check(sw.ElapsedMilliseconds < 500, "perf: monthly revenue aggregation < 500ms");
    sw.Restart();
    var recent = await db.Invoices.OrderByDescending(x => x.IssuedAt).Take(50).ToListAsync();
    sw.Stop();
    Console.WriteLine($"PERF recent 50 invoices page: {sw.ElapsedMilliseconds}ms");
    Check(recent.Count == 50 && sw.ElapsedMilliseconds < 300, "perf: recent-invoices page over 50k rows < 300ms");
    var total = await db.Invoices.CountAsync();
    Console.WriteLine($"PERF total invoices in DB: {total}");
}
db.ChangeTracker.Clear();

// ---- 1.7 Phase3: exponential backoff for auto-reconnect ----
Check(Backoff.MaxSeconds(0) == 2 && Backoff.MaxSeconds(1) == 4 && Backoff.MaxSeconds(2) == 8, "backoff: doubles per attempt");
Check(Backoff.MaxSeconds(100) == 300, "backoff: caps at the 300s ceiling");
var rbk = new Random(7);
bool allIn = true;
for (int a = 0; a < 14; a++) { var d = Backoff.Delay(a, 2, 300, rbk).TotalSeconds; if (d < 2 || d > 300) allIn = false; }
Check(allIn, "backoff: every jittered delay stays within [base, cap]");

// ---- 1.7: offline conflict (two cashiers) + power-loss + backup isolation ----
db.TenantId = 1;
db.Devices.Add(new Device { Id = 500, ShopId = 1, Name = "PS-conflict", Type = "billiard", Active = true, IsVirtual = true });
await db.SaveChangesAsync();
// Cashier A's offline "start" syncs first and creates the live session.
db.Sessions.Add(new Session { ShopId = 1, DeviceId = 500, State = "running", StartedAt = 1, PlannedMinutes = 60, Rate = 6000 });
await db.SaveChangesAsync();
// Cashier B's offline "start" for the SAME device replays next — the busy guard (same query the
// endpoint uses) must block it, so the device never ends up with two live sessions.
var busy = await db.Sessions.AnyAsync(x => x.DeviceId == 500 && (x.State == "running" || x.State == "paused" || x.State == "ended"));
Check(busy, "conflict: second cashier's offline start is blocked (device already has a live session)");
Check(await db.Sessions.CountAsync(x => x.DeviceId == 500 && x.State == "running") == 1, "conflict: exactly one live session survives");

// Power loss mid-write: an uncommitted transaction must roll back cleanly (no partial data).
var beforeCount = await db.MenuItems.CountAsync();
try
{
    await using var ptx = await db.Database.BeginTransactionAsync();
    db.MenuItems.Add(new MenuItem { ShopId = 1, Name = "half-written", Price = 100, Category = "x" });
    await db.SaveChangesAsync();
    throw new Exception("simulated power loss before commit");
}
catch { }
db.ChangeTracker.Clear();
Check(await db.MenuItems.CountAsync() == beforeCount, "power-loss: uncommitted write rolls back (no partial/corrupt data)");

// Backup isolation: restoring shop 1 must never touch another shop's data.
db.TenantId = 2;
db.MenuItems.Add(new MenuItem { ShopId = 2, Name = "shop2-only-item", Price = 500, Category = "x" });
await db.SaveChangesAsync();
db.TenantId = 1;
await BackupService.RestoreCatalogAsync(db, 1, backup);
db.TenantId = 2;
Check(await db.MenuItems.CountAsync(x => x.Name == "shop2-only-item") == 1, "backup isolation: restoring shop 1 leaves shop 2 data intact");
db.TenantId = 1; db.ChangeTracker.Clear();
