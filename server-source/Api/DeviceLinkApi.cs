using System.Diagnostics.CodeAnalysis;
using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;
using System.Net;
using System.Text.Json;
namespace CyberCafe.Api.Api;

public record LinkConfigReq(string? Ip, int? Port, string? Token);
public record LinkUploadReq(byte[]? Content);
public record AutoLinkReq(int? LoaderPort);
public static class DeviceLinkApi
{
    static IResult Fail(string error,int status=400) => Results.Json(new { error },statusCode:status);
    static bool Can(HttpContext ctx) => ctx.CurrentShop()!=null && ctx.Can(Perms.Devices);
    static Task<bool> Busy(AppDb db,int id) => db.Sessions.AnyAsync(s=>s.DeviceId==id&&(s.State=="running"||s.State=="paused"||s.State=="ended"));
    static bool TokenValid([NotNullWhen(true)] string? t) => t is { Length: >= 8 and <= 256 } && t.All(c=>c>32 && c<127);
    static bool HealthOk(ConsoleResult r) => r.Ok && r.Body is JsonElement b && b.ValueKind==JsonValueKind.Object && b.TryGetProperty("service",out var service) && service.ValueKind==JsonValueKind.String && service.GetString()=="playtime-guard" && b.TryGetProperty("proto",out var proto) && proto.ValueKind==JsonValueKind.Number && proto.TryGetInt32(out int v) && v==1;
    static bool StatusOk(ConsoleResult r) => r.Ok && r.Body is JsonElement b && b.ValueKind==JsonValueKind.Object && b.TryGetProperty("deviceName",out var name) && name.ValueKind==JsonValueKind.String && b.TryGetProperty("state",out var state) && state.ValueKind==JsonValueKind.String;
    static bool Ack(ConsoleResult r) => r.Ok && r.Body is JsonElement b && b.ValueKind==JsonValueKind.Object && b.TryGetProperty("ok",out var ok) && ok.ValueKind==JsonValueKind.True;
    static string? Version(ConsoleResult r) => r.Body is JsonElement b && b.ValueKind==JsonValueKind.Object && b.TryGetProperty("version",out var v) && v.ValueKind==JsonValueKind.String ? v.GetString() : null;
    static bool Fresh(Device d) => !d.IsVirtual && d.HeartbeatsEnabled && d.LastHeartbeatAt is long hb && Clock.Now>=hb && Clock.Now-hb<=45;
    static string? Agent(string? configured,int port,string requestHost)
    {
        if (Environment.GetEnvironmentVariable("CYBERCAFE_DEMO")=="1" && Environment.GetEnvironmentVariable("CYBERCAFE_LAN_LAB")!="1") return null;
        var lan=Environment.GetEnvironmentVariable("CYBERCAFE_LAN_IP");
        if (LinkFtp.LocalIp(lan,out var ip)) return $"http://{ip}:{port}/console/events";
        if (LinkFtp.LocalIp(requestHost,out _) || requestHost is "localhost" or "127.0.0.1" || Environment.GetEnvironmentVariable("CYBERCAFE_INSTALLED")=="1")
            return LinkFtp.LocalIp(Net.LanIp(),out var local) ? $"http://{local}:{port}/console/events" : null;
        return null; // console callbacks are restricted to the shop LAN
    }
    static readonly SemaphoreSlim ScanGate = new(1,1);
    public static void Map(WebApplication app)
    {
        app.MapPost("/api/discovery/first-link-scan",async (HttpContext ctx,CancellationToken ct)=>{
            if(!Can(ctx))return Fail("غير مسموح باكتشاف الأجهزة",403);
            // The shop PC's own LAN address: configured one first, else the active network adapter.
            if(!LinkFtp.LocalIp(Environment.GetEnvironmentVariable("CYBERCAFE_LAN_IP"),out var own) &&
               !LinkFtp.LocalIp(Net.LanIp(),out own))
                return Fail("الكمبيوتر مش متوصل بشبكة محلية (واي فاي أو راوتر)",409);
            var prefix=FirstLinkScan.InterfacePrefix(own)??24; // unknown adapter state: scan only the local /24
            if(prefix is < 1 or > 30)return Fail("عنوان السيرفر ليس على واجهة LAN فعالة",409);
            if(!ScanGate.Wait(0))return Fail("البحث جارٍ بالفعل",409);
            try
            {
                var found=await FirstLinkScan.RunAsync(own,prefix,ct);
                return Results.Json(new {scanIp=own.ToString(),prefix=Math.Max(24,prefix),found});
            }
            finally{ScanGate.Release();}
        });
        var g=app.MapGroup("/api/devices/{id:int}/link");
        g.MapPut("/config",async (int id,LinkConfigReq req,HttpContext ctx,AppDb db)=>{
            if(!Can(ctx))return Fail("غير مسموح بإعداد الربط",403);
            if(!LinkFtp.LocalIp(req.Ip,out var ip)||req.Port is not (>=1024 and <=65535)||(!string.IsNullOrWhiteSpace(req.Token)&&!TokenValid(req.Token.Trim())))return Fail("اكتب IP خاص داخل شبكة المحل وبورت صحيح وتوكن صالح إن توفر");
            await using var tx=await db.Database.BeginTransactionAsync();await ShiftApi.LockAsync(db);
            var d=await db.Devices.SingleOrDefaultAsync(x=>x.Id==id&&x.Active);
            if(d==null)return Fail("الجهاز غير موجود",404);
            if(await Busy(db,id))return Fail("حصّل الجلسة المفتوحة قبل تغيير الربط",409);
            if(d.Type=="pc"||d.Type=="billiard")return Fail("هذه الشاشة لأجهزة البلايستيشن فقط",409);
            if(await db.Devices.AnyAsync(x=>x.Id!=id&&x.Ip==ip.ToString()&&x.Port==req.Port&&x.Active&&!x.IsVirtual))return Fail("العنوان والبورت مسجلان لجهاز آخر",409);
            var token=string.IsNullOrWhiteSpace(req.Token)?d.Ip==ip.ToString()&&d.Port==req.Port?d.Token:null:req.Token.Trim();
            if(d.Ip!=ip.ToString()||d.Port!=req.Port||d.Token!=token||d.IsVirtual)
            { d.IsVirtual=false;d.PairedAt=null;d.RelayKey=null;d.RelaySeenAt=null;d.Online=false;d.LastSeenAt=null;d.LastHeartbeatAt=null;d.InputLockState=null;d.InputLockReportedAt=null;d.HeartbeatsEnabled=false;d.LastError=null; }
            d.Ip=ip.ToString();d.Port=req.Port;d.Token=token;d.TokenHint=token==null?null:token[..Math.Min(4,token.Length)];
            await db.SaveChangesAsync();await tx.CommitAsync();return Results.Json(Dto.Device(d,null,Clock.Now));
        });
        g.MapPost("/health",async (int id,HttpContext ctx,AppDb db,ConsoleGateways gw,CancellationToken ct)=>{
            if(!Can(ctx))return Fail("غير مسموح بفحص الربط",403);
            var d=await db.Devices.AsNoTracking().SingleOrDefaultAsync(x=>x.Id==id&&x.Active,ct);
            if(d==null)return Fail("الجهاز غير موجود",404);
            if(d.IsVirtual||!LinkFtp.LocalIp(d.Ip,out _)||d.Port is not (>=1024 and <=65535))return Fail("احفظ بيانات الجهاز أولًا");
            var health=await gw.Http.HealthAsync(d);
            return Results.Json(new {health=HealthOk(health),version=Version(health)});
        });
        g.MapPost("/diagnose",async (int id,HttpContext ctx,AppDb db,ConsoleGateways gw,CancellationToken ct)=>{
            if(!Can(ctx))return Fail("غير مسموح بفحص الربط",403);
            var d=await db.Devices.AsNoTracking().SingleOrDefaultAsync(x=>x.Id==id&&x.Active);
            if(d==null)return Fail("الجهاز غير موجود",404);
            if(d.IsVirtual||!LinkFtp.LocalIp(d.Ip,out var ip)||d.Port is not (>=1024 and <=65535))return Fail("احفظ بيانات جهاز حقيقي بعنوان LAN أولًا");
            var ftpTask=LinkFtp.CheckAsync(ip,ct,LinkFtp.FtpPortFor(d.Type));var healthTask=gw.Http.HealthAsync(d);
            var health=await healthTask;bool service=HealthOk(health);
            var status=service&&TokenValid(d.Token)?await gw.Http.StatusAsync(d):ConsoleResult.Fail("التوكن غير متاح أو خدمة التايمر غير متوافقة");
            bool authorized=StatusOk(status);var ftp=await ftpTask;
            // Re-read independently: a true callback can arrive while the diagnostics run.
            var latest=await db.Devices.AsNoTracking().SingleAsync(x=>x.Id==id,ct);
            bool same=latest.Ip==d.Ip&&latest.Port==d.Port&&latest.Token==d.Token&&!latest.IsVirtual;
            bool hb=same&&Fresh(latest);
            var input=authorized&&same&&status.Body is JsonElement body?InputLockReport.Read(body):InputLockReport.Read(default);
            return Results.Json(new {ftp=ftp.Ok,ftpError=ftp.Error,health=service,healthError=service?null:health.Error??"الخدمة لا تطابق بروتوكول playtime-guard v1",authorized,statusError=authorized?null:status.Error??"رد الحالة غير مطابق",heartbeat=hb,lastHeartbeatAt=Clock.Iso(latest.LastHeartbeatAt),paired=same&&latest.PairedAt!=null,version=Version(health),input,connected=same&&service&&authorized&&hb&&latest.PairedAt!=null});
        });
        g.MapPost("/upload",async (int id,LinkUploadReq req,HttpContext ctx,AppDb db,CancellationToken ct)=>{
            if(!Can(ctx))return Fail("غير مسموح برفع البايلود",403);
            if(!LinkFtp.ValidElf(req.Content))return Fail("ملف ELF64 x86-64 مطلوب، الحد الأقصى 8 ميجا");
            await using var tx=await db.Database.BeginTransactionAsync(ct);await ShiftApi.LockAsync(db);
            var d=await db.Devices.SingleOrDefaultAsync(x=>x.Id==id&&x.Active,ct);
            if(d==null)return Fail("الجهاز غير موجود",404);
            if(d.IsVirtual||!LinkFtp.LocalIp(d.Ip,out var ip))return Fail("احفظ IP جهاز حقيقي أولًا");
            if(await Busy(db,id)||d.PairedAt!=null)return Fail("الرفع متاح لجهاز غير مربوط ولا توجد عليه جلسة مفتوحة؛ افصل الربط من الشاشة أولًا",409);
            var result=await LinkFtp.UploadAsync(ip,req.Content!,ct);
            await tx.CommitAsync(ct);
            return Results.Json(new {uploaded=result.Uploaded,verified=result.Verified,bytes=result.Bytes,sha256=result.Sha256,error=result.Error,remote=LinkFtp.Remote,executed=false});
        });
        g.MapPost("/pair",(int id,HttpContext ctx,AppDb db,ConsoleGateways gw,CancellationToken ct)=>Pair(id,ctx,db,gw,ct));
        // One click: if the timer service is not answering, hand the bundled payload to the console loader,
        // wait until it answers, then pair (name + heartbeat address). Untested hardware path; see START-AUTO-LINK-AR.md.
        g.MapPost("/auto",async (int id,AutoLinkReq? req,HttpContext ctx,AppDb db,ConsoleGateways gw,IWebHostEnvironment env,CancellationToken ct)=>{
            if(!Can(ctx))return Fail("غير مسموح بالربط",403);
            var d=await db.Devices.AsNoTracking().SingleOrDefaultAsync(x=>x.Id==id&&x.Active,ct);
            if(d==null)return Fail("الجهاز غير موجود",404);
            if(d.IsVirtual||!LinkFtp.LocalIp(d.Ip,out var ip))return Fail("اكتب IP الجهاز أو اختاره من البحث الأول");
            if(d.Port is not (>=1024 and <=65535)){d.Port=34288;}
            if(await Busy(db,id))return Fail("حصّل الجلسة المفتوحة قبل إعادة الربط",409);
            bool launched=false;int? loaderPort=null;
            // The on-console timer service (the ELF payload) is OPTIONAL. The controller lock and the on-screen
            // bill run entirely through the GoldHEN plugin plus command files we push over FTP — the same design
            // the competitor uses. So the payload is launched best-effort and NEVER blocks the link: we install
            // the plugin over FTP and link the device for FTP driving whether or not the payload answers.
            var current=await gw.Http.HealthAsync(d);
            var running=PayloadLauncher.VersionOf(current);
            if(current.Ok&&running!=PayloadLauncher.BundledVersion)
            {
                var asker=new Device{Id=d.Id,Ip=d.Ip,Port=d.Port,Token=TokenValid(d.Token)?d.Token:await LinkFtp.ReadTokenAsync(ip,ct,LinkFtp.FtpPortFor(d.Type))};
                try{await gw.Http.ShutdownAsync(asker);}catch{}
                var until=DateTime.UtcNow.AddSeconds(6);
                while(DateTime.UtcNow<until&&(await gw.Http.HealthAsync(d)).Ok)await Task.Delay(500,ct);
            }
            if(!(await gw.Http.HealthAsync(d)).Ok)
            {
                var path=PayloadLauncher.BundledElfPath(env,d.Type);
                if(path!=null)
                {
                    var res=await PayloadLauncher.LaunchAsync(ip,await File.ReadAllBytesAsync(path,ct),req?.LoaderPort,ct,d.Type);
                    if(res.Sent){launched=true;loaderPort=res.Port;await PayloadLauncher.WaitForHealthAsync(gw,d,TimeSpan.FromSeconds(12),ct);}
                }
            }
            bool timerUp=(await gw.Http.HealthAsync(d)).Ok;
            // PS4: install the controller-lock plugin for every game (GoldHEN plugins.ini [default]) over FTP.
            // This is what actually makes the lock work, so if the FTP install fails and there is no timer
            // service either, there is nothing to run — stop and say exactly why.
            string plugin="not-needed";
            if(d.Type=="ps4"&&PayloadLauncher.BundledPluginPath(env) is string prxPath)
            {
                var install=await LinkFtp.InstallPluginAsync(ip,await File.ReadAllBytesAsync(prxPath,ct),ct);
                plugin=install.Installed?"installed":"failed";
                if(!install.Installed)
                {
                    ctx.Response.Headers["X-CyberTime-Plugin-Error"]=Uri.EscapeDataString(install.Error??"");
                    if(!timerUp)
                        return Fail("مش قادر أركّب البلجن على الجهاز عبر FTP: "+(install.Error??"اتأكد إن GoldHEN وخدمة FTP شغّالين وإن الـIP صح")+". ده مطلوب عشان القفل يشتغل.",409);
                }
            }
            ctx.Response.Headers["X-CyberTime-Plugin"]=plugin;
            ctx.Response.Headers["X-CyberTime-Launched"]=launched?$"port-{loaderPort}":"already-running";
            ctx.Response.Headers["X-CyberTime-Link"]=timerUp?"full":"ftp-only";
            // Full HTTP pairing when the on-console service answers; otherwise an FTP-only link so the FTP
            // driver still pushes the lock and bill to the plugin (the competitor's model).
            if(timerUp) return await Pair(id,ctx,db,gw,ct);
            return await FtpLink(id,ctx,db,ct);
        });
        g.MapPost("/reset",async (int id,HttpContext ctx,AppDb db)=>{
            if(!Can(ctx))return Fail("غير مسموح بفك الربط",403);
            await using var tx=await db.Database.BeginTransactionAsync();await ShiftApi.LockAsync(db);
            var d=await db.Devices.SingleOrDefaultAsync(x=>x.Id==id&&x.Active);
            if(d==null)return Fail("الجهاز غير موجود",404);
            if(await Busy(db,id))return Fail("حصّل الجلسة المفتوحة أولًا",409);
            d.PairedAt=null;d.RelayKey=null;d.RelaySeenAt=null;d.Token=null;d.TokenHint=null;d.Online=false;d.LastSeenAt=null;d.LastHeartbeatAt=null;d.InputLockState=null;d.InputLockReportedAt=null;d.HeartbeatsEnabled=false;d.LastError=null;
            await db.SaveChangesAsync();await tx.CommitAsync();return Results.Json(new{ok=true});
        });
    }
    // Links a device for FTP-only driving (no on-console HTTP service needed): the plugin is already installed
    // over FTP, so we just mark the device linked and the FTP driver pushes the lock/bill command files to it.
    internal static async Task<IResult> FtpLink(int id,HttpContext ctx,AppDb db,CancellationToken ct)
    {
        if(!Can(ctx))return Fail("غير مسموح بالربط",403);
        await using var tx=await db.Database.BeginTransactionAsync(ct);await ShiftApi.LockAsync(db);
        var d=await db.Devices.SingleOrDefaultAsync(x=>x.Id==id&&x.Active,ct);
        if(d==null)return Fail("الجهاز غير موجود",404);
        if(d.IsVirtual||!LinkFtp.LocalIp(d.Ip,out _))return Fail("احفظ IP جهاز حقيقي أولًا");
        if(await Busy(db,id))return Fail("الجلسة المفتوحة تمنع إعادة الربط",409);
        if(d.Port is not (>=1024 and <=65535))d.Port=34288;
        // Heartbeats ARE enabled for an FTP-linked device: the in-game plugin writes /data/cybertime/heartbeat
        // every second and Ps4FtpDriver.ReadHeartbeat polls it over FTP, which is what marks the device online.
        // Leaving this false made the session-start precondition (!HeartbeatsEnabled) reject the device forever
        // ("الجهاز مش متصل بالشبكة") even while the plugin was alive and the server was reading its heartbeat.
        if(d.Type!="ps4")return Fail("PS5 يحتاج خدمة البايلود الفعلية",409);
        d.Token=null;d.TokenHint=null;
        d.PairedAt=Clock.Now;d.Online=false;d.LastSeenAt=null;d.LastHeartbeatAt=null;
        d.InputLockState="plugin-ftp";d.InputLockReportedAt=null;d.HeartbeatsEnabled=true;d.LastError=null;
        await db.SaveChangesAsync(ct);await tx.CommitAsync(ct);
        return Results.Json(new {configured=true,ftpOnly=true,heartbeat=true,device=Dto.Device(d,null,Clock.Now)});
    }

    internal static async Task<IResult> Pair(int id,HttpContext ctx,AppDb db,ConsoleGateways gw,CancellationToken ct)
    {
            if(!Can(ctx))return Fail("غير مسموح بالربط",403);
            await using var tx=await db.Database.BeginTransactionAsync(ct);await ShiftApi.LockAsync(db);
            var d=await db.Devices.SingleOrDefaultAsync(x=>x.Id==id&&x.Active,ct);
            if(d==null)return Fail("الجهاز غير موجود",404);
            if(d.IsVirtual||!LinkFtp.LocalIp(d.Ip,out var ip)||d.Port is not (>=1024 and <=65535))return Fail("احفظ بيانات جهاز حقيقي أولًا");
            if(await Busy(db,id))return Fail("الجلسة المفتوحة تمنع إعادة الربط",409);
            var configured=await db.Settings.Where(x=>x.Key=="publicBaseUrl").Select(x=>x.Value).FirstOrDefaultAsync(ct);
            var agent=Agent(configured,ctx.Request.Host.Port??5080,ctx.Request.Host.Host);
            if(agent==null)return Fail("السيرفر لا يملك عنوان LAN متاحًا للبلايستيشن. اربط من سيرفر المحل على نفس الشبكة",409);
            var health=await gw.Http.HealthAsync(d);
            if(!HealthOk(health))return Fail("رفع الملف وحده لا يشغله. شغّل بايلودك المتوافق على البلايستيشن أولًا. "+(health.Error??"بروتوكول غير مطابق"),409);
            var token=TokenValid(d.Token)?d.Token:await LinkFtp.ReadTokenAsync(ip,ct,LinkFtp.FtpPortFor(d.Type));
            if(!TokenValid(token))return Fail("لا يوجد توكن صالح؛ اكتبه من إعدادات البايلود أو شغّل FTP وملف lan.json",409);
            if(await db.Devices.IgnoreQueryFilters().AnyAsync(x=>x.Id!=id&&x.Active&&x.Token==token,ct))return Fail("التوكن مستخدم لجهاز آخر. استخدم توكنًا مستقلًا",409);
            // Test auth without marking the device online or fabricating callback timestamps.
            var oldToken=d.Token;d.Token=token;
            var status=await gw.Http.StatusAsync(d);
            if(!StatusOk(status)){d.Token=oldToken;return Fail("لم ينجح فحص التوكن: "+(status.Error??"استجابة غير متوافقة"),409);}
            var named=await gw.Http.SetDeviceAsync(d,d.Name);
            if(!Ack(named)){d.Token=oldToken;return Fail("البايلود لم يؤكد إعداد اسم الجهاز: "+(named.Error??"رد غير مؤكد"),409);}
            var interval=await DevicesApi.HeartbeatMs(db);
            var result=await gw.Http.SetAgentAsync(d,agent,interval,true);
            if(!Ack(result)){d.Token=oldToken;return Fail("البايلود لم يؤكد إعداد عنوان السيرفر: "+(result.Error??"رد غير مؤكد"),409);}
            d.TokenHint=token[..Math.Min(4,token.Length)];
            d.PairedAt=Clock.Now;d.LastHeartbeatAt=null;d.InputLockState=null;d.InputLockReportedAt=null;d.LastSeenAt=null;d.Online=false;d.HeartbeatsEnabled=true;d.LastError=null;
            await db.SaveChangesAsync(ct);await tx.CommitAsync(ct);
            return Results.Json(new {configured=true,heartbeat=false,agentUrl=agent,device=Dto.Device(d,null,Clock.Now)});

    }
}
