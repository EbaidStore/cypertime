using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;

namespace CyberCafe.Api.Services;

public class ConsoleResult
{
    public bool Ok { get; set; }
    public int Status { get; set; }
    public string? Error { get; set; }
    public JsonElement? Body { get; set; }

    public static ConsoleResult Success(JsonElement? body = null) => new() { Ok = true, Status = 200, Body = body };
    public static ConsoleResult Fail(string error, int status = 0) => new() { Ok = false, Status = status, Error = error };
}

public interface IConsoleGateway
{
    Task<ConsoleResult> StartAsync(Device d, int minutes, string mode, string scope, int leaseSeconds, bool clearBill);
    Task<ConsoleResult> ExtendAsync(Device d, int minutes);
    Task<ConsoleResult> PauseAsync(Device d);
    Task<ConsoleResult> ResumeAsync(Device d);
    Task<ConsoleResult> StopAsync(Device d, string powerAction);
    Task<ConsoleResult> LockAsync(Device d, bool locked);
    Task<ConsoleResult> LeaseAsync(Device d, int seconds);
    Task<ConsoleResult> SetAgentAsync(Device d, string url, int intervalMs, bool enabled = true);
    /// <summary>Puts the payload into idle mode: it keeps its config but stops sending heartbeats.</summary>
    Task<ConsoleResult> DisconnectAsync(Device d);
    Task<ConsoleResult> SetDeviceAsync(Device d, string name);
    /// <summary>Shows a message on the TV (bill, "go to cashier", mode change).</summary>
    Task<ConsoleResult> NotifyAsync(Device d, string text);
    Task<ConsoleResult> HealthAsync(Device d);
    Task<ConsoleResult> StatusAsync(Device d);
    /// <summary>Asks the payload to exit (used to replace an outdated payload without a console reboot).</summary>
    Task<ConsoleResult> ShutdownAsync(Device d);
}

public class HttpConsoleGateway : IConsoleGateway
{
    private static readonly HttpClient Http = new(new HttpClientHandler { AllowAutoRedirect = false }) { Timeout = TimeSpan.FromSeconds(2.5) };

    private async Task<ConsoleResult> PostAsync(Device d, string path, object body)
    {
        if (string.IsNullOrWhiteSpace(d.Ip) || d.Port is null or 0)
            return ConsoleResult.Fail("الجهاز مش مربوط: مفيش IP أو بورت");

        try
        {
            using var req = new HttpRequestMessage(HttpMethod.Post, $"http://{d.Ip}:{d.Port}{path}")
            {
                Content = JsonContent.Create(body)
            };
            if (!string.IsNullOrEmpty(d.Token))
                req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", d.Token);

            using var res = await Http.SendAsync(req);
            var text = await res.Content.ReadAsStringAsync();
            if (!res.IsSuccessStatusCode)
                return ConsoleResult.Fail(ExtractError(text) ?? $"الجهاز رفض الأمر ({(int)res.StatusCode})", (int)res.StatusCode);
            return ConsoleResult.Success(Parse(text));
        }
        catch (TaskCanceledException)
        {
            return ConsoleResult.Fail("الجهاز مش بيرد (انتهى وقت الانتظار)");
        }
        catch (Exception ex)
        {
            return ConsoleResult.Fail($"تعذر الوصول للجهاز: {ex.Message}");
        }
    }

    private async Task<ConsoleResult> GetAsync(Device d, string path)
    {
        if (string.IsNullOrWhiteSpace(d.Ip) || d.Port is null or 0)
            return ConsoleResult.Fail("الجهاز مش مربوط: مفيش IP أو بورت");
        try
        {
            using var req = new HttpRequestMessage(HttpMethod.Get, $"http://{d.Ip}:{d.Port}{path}");
            if (!string.IsNullOrEmpty(d.Token))
                req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", d.Token);
            using var res = await Http.SendAsync(req);
            var text = await res.Content.ReadAsStringAsync();
            if (!res.IsSuccessStatusCode)
                return ConsoleResult.Fail(ExtractError(text) ?? $"الجهاز مش متاح ({(int)res.StatusCode})", (int)res.StatusCode);
            return ConsoleResult.Success(Parse(text));
        }
        catch (Exception ex)
        {
            return ConsoleResult.Fail($"تعذر الوصول للجهاز: {ex.Message}");
        }
    }

    private static JsonElement? Parse(string text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        try { using var doc = JsonDocument.Parse(text); return doc.RootElement.Clone(); }
        catch { return null; }
    }

    private static string? ExtractError(string text)
    {
        var body = Parse(text);
        if (body is JsonElement e && e.ValueKind == JsonValueKind.Object && e.TryGetProperty("error", out var err))
            return err.GetString();
        return null;
    }

    public Task<ConsoleResult> StartAsync(Device d, int minutes, string mode, string scope, int leaseSeconds, bool clearBill)
        => PostAsync(d, "/api/session/start", new { minutes, mode, scope, leaseSeconds, clearBill });

    public Task<ConsoleResult> ExtendAsync(Device d, int minutes)
        => PostAsync(d, "/api/session/extend", new { minutes });

    public Task<ConsoleResult> PauseAsync(Device d) => PostAsync(d, "/api/session/pause", new { });

    public Task<ConsoleResult> ResumeAsync(Device d) => PostAsync(d, "/api/session/resume", new { });

    public Task<ConsoleResult> StopAsync(Device d, string powerAction)
        => PostAsync(d, "/api/session/stop", new { powerAction });

    public Task<ConsoleResult> LockAsync(Device d, bool locked) => PostAsync(d, "/api/lock", new { locked });

    public Task<ConsoleResult> LeaseAsync(Device d, int seconds) => PostAsync(d, "/api/lease", new { seconds });

    public Task<ConsoleResult> SetAgentAsync(Device d, string url, int intervalMs, bool enabled = true)
        => PostAsync(d, "/api/agent", new { url, intervalMs, enabled });

    public Task<ConsoleResult> DisconnectAsync(Device d)
        => PostAsync(d, "/api/agent", new { url = "", enabled = false });

    public Task<ConsoleResult> SetDeviceAsync(Device d, string name) => PostAsync(d, "/api/device", new { name });
    public Task<ConsoleResult> NotifyAsync(Device d, string text) => PostAsync(d, "/api/notify", new { text });

    public Task<ConsoleResult> HealthAsync(Device d) => GetAsync(d, "/api/health");
    public Task<ConsoleResult> ShutdownAsync(Device d) => PostAsync(d, "/api/shutdown", new { });

    public Task<ConsoleResult> StatusAsync(Device d) => GetAsync(d, "/api/status");
}

/// <summary>Demo console: lets the shop system be exercised without a real PS4 on the desk.</summary>
public class VirtualConsoleGateway : IConsoleGateway
{
    public Task<ConsoleResult> StartAsync(Device d, int minutes, string mode, string scope, int leaseSeconds, bool clearBill) => Ok();
    public Task<ConsoleResult> ExtendAsync(Device d, int minutes) => Ok();
    public Task<ConsoleResult> PauseAsync(Device d) => Ok();
    public Task<ConsoleResult> ResumeAsync(Device d) => Ok();
    public Task<ConsoleResult> StopAsync(Device d, string powerAction) => Ok();
    public Task<ConsoleResult> LockAsync(Device d, bool locked) => Ok();
    public Task<ConsoleResult> LeaseAsync(Device d, int seconds) => Ok();
    public Task<ConsoleResult> SetAgentAsync(Device d, string url, int intervalMs, bool enabled = true) => Ok();
    public Task<ConsoleResult> DisconnectAsync(Device d) => Ok();
    public Task<ConsoleResult> SetDeviceAsync(Device d, string name) => Ok();
    public Task<ConsoleResult> NotifyAsync(Device d, string text) => Ok();
    public Task<ConsoleResult> HealthAsync(Device d) => Ok();
    public Task<ConsoleResult> ShutdownAsync(Device d) => Ok();
    public Task<ConsoleResult> StatusAsync(Device d) => Ok();

    private static Task<ConsoleResult> Ok() => Task.FromResult(ConsoleResult.Success());
}

/// <summary>FTP-only PS4: confirm the actual in-game plugin's command before changing a session.
/// The regular driver keeps its bill/lock files refreshed between transitions.</summary>
public sealed class FtpConsoleGateway : IConsoleGateway
{
    internal static readonly System.Collections.Concurrent.ConcurrentDictionary<int,long> TransitionAt = new();
    internal static bool Transitioning(int id) => TransitionAt.TryGetValue(id, out var at) && Clock.Now-at < 10;
    private static Task<ConsoleResult> Ok() => Task.FromResult(ConsoleResult.Success());
    private static Task<ConsoleResult> Unsupported() => Task.FromResult(ConsoleResult.Fail("الأمر يحتاج بايلود HTTP", 409));
    private static async Task<ConsoleResult> SetLock(Device d, bool locked)
    {
        if (!LinkFtp.LocalIp(d.Ip, out var ip)) return ConsoleResult.Fail("راجع IP الجهاز");
        TransitionAt[d.Id] = Clock.Now;
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
        try
        {
            using var ch = new LinkFtp.Channel(ip, 2121);
            await ch.Connect(timeout.Token);
            string before = "";
            try { before = System.Text.Encoding.ASCII.GetString(await ch.Read("/data/cybertime/state.log",1024,timeout.Token)); } catch (System.IO.IOException) { }
            var cmd = System.Text.Encoding.ASCII.GetBytes($"{Clock.Now} {(locked?1:0)} 0 0 0\n");
            await ch.Store("/data/cybertime/ps4lock.cmd", cmd, timeout.Token);
            var wanted = $"locked={(locked?1:0)}";
            for (int i=0;i<4;i++)
            {
                await Task.Delay(650,timeout.Token);
                var state = System.Text.Encoding.ASCII.GetString(await ch.Read("/data/cybertime/state.log", 1024, timeout.Token));
                var fields = state.Split(' ', '\n', '\r');
                if (state != before && fields.Contains(wanted) && fields.Contains($"cmd={(locked?1:0)}")) return ConsoleResult.Success();
            }
            if (!locked)
                await ch.Store("/data/cybertime/ps4lock.cmd", System.Text.Encoding.ASCII.GetBytes($"{Clock.Now} 1 0 0 0\n"),timeout.Token);
            return ConsoleResult.Fail("البلجن لم يؤكد حالة القفل؛ افتح لعبة وجرب الربط",409);
        }
        catch (Exception)
        {
            return ConsoleResult.Fail("اتصال البلجن عبر FTP لم يؤكد الأمر؛ راجع الشبكة",502);
        }
        finally { TransitionAt[d.Id] = Clock.Now; }
    }
    public Task<ConsoleResult> StartAsync(Device d,int minutes,string mode,string scope,int leaseSeconds,bool clearBill) => SetLock(d,false);
    public Task<ConsoleResult> ResumeAsync(Device d) => SetLock(d,false);
    public Task<ConsoleResult> PauseAsync(Device d) => SetLock(d,true);
    public Task<ConsoleResult> StopAsync(Device d,string powerAction) => powerAction == "none" ? SetLock(d,true) : Unsupported();
    public Task<ConsoleResult> LockAsync(Device d,bool locked) => SetLock(d,locked);
    public Task<ConsoleResult> ExtendAsync(Device d,int minutes) => Ok(); // calculated by the server
    public Task<ConsoleResult> LeaseAsync(Device d,int seconds) => Ok(); // FTP driver owns timing
    public Task<ConsoleResult> SetAgentAsync(Device d,string url,int intervalMs,bool enabled=true) => Unsupported();
    public Task<ConsoleResult> DisconnectAsync(Device d) => SetLock(d,true);
    public Task<ConsoleResult> SetDeviceAsync(Device d,string name) => Ok();
    public Task<ConsoleResult> NotifyAsync(Device d,string text) => Unsupported();
    public Task<ConsoleResult> HealthAsync(Device d) => Unsupported();
    public Task<ConsoleResult> StatusAsync(Device d) => Unsupported();
    public Task<ConsoleResult> ShutdownAsync(Device d) => Unsupported();
}

public sealed class RelayConsoleGateway : IConsoleGateway
{
    private static Task<ConsoleResult> Accepted() => Task.FromResult(ConsoleResult.Success());
    private static Task<ConsoleResult> Unsupported() => Task.FromResult(ConsoleResult.Fail("هذا الأمر غير متاح عبر ربط الشبكة؛ استخدم الجلسة للتحكم",409));
    public Task<ConsoleResult> StartAsync(Device d,int minutes,string mode,string scope,int leaseSeconds,bool clearBill) =>
        Api.LanRelayApi.Connected(d,Clock.Now)?Accepted():Task.FromResult(ConsoleResult.Fail("الجهاز غير متصل بشبكة المحل",409));
    public Task<ConsoleResult> ResumeAsync(Device d) => StartAsync(d,1,"session","session",0,false);
    public Task<ConsoleResult> ExtendAsync(Device d,int minutes) => Accepted();
    public Task<ConsoleResult> PauseAsync(Device d) => Accepted();
    public Task<ConsoleResult> StopAsync(Device d,string powerAction) => powerAction=="none"?Accepted():Unsupported();
    public Task<ConsoleResult> LockAsync(Device d,bool locked) => Unsupported();
    public Task<ConsoleResult> LeaseAsync(Device d,int seconds) => Accepted();
    public Task<ConsoleResult> SetAgentAsync(Device d,string url,int intervalMs,bool enabled=true) => Unsupported();
    public Task<ConsoleResult> DisconnectAsync(Device d) => Unsupported();
    public Task<ConsoleResult> SetDeviceAsync(Device d,string name) => Accepted();
    public Task<ConsoleResult> NotifyAsync(Device d,string text) => Unsupported();
    public Task<ConsoleResult> HealthAsync(Device d) => Api.LanRelayApi.Connected(d,Clock.Now)?Accepted():Task.FromResult(ConsoleResult.Fail("الجهاز غير متصل",409));
    public Task<ConsoleResult> StatusAsync(Device d) => Unsupported();
    public Task<ConsoleResult> ShutdownAsync(Device d) => Unsupported();
}

public class ConsoleGateways
{
    public HttpConsoleGateway Http { get; } = new();
    public VirtualConsoleGateway Virtual { get; } = new();
    public FtpConsoleGateway Ftp { get; } = new();
    public RelayConsoleGateway Relay { get; } = new();
    // Relay transitions commit to the central ledger; the LAN writer reads desired state next poll.
    // A virtual-style response here is a database acceptance, NOT a physical lock confirmation.
    public IConsoleGateway For(Device d) =>
        (d.IsVirtual || d.Type == "billiard") ? Virtual
        : Api.LanRelayApi.IsRelay(d) ? Relay
        : d.Type == "ps4" && d.Token == null && d.InputLockState == "plugin-ftp" ? Ftp
        : Http;
}
