using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api.Services;

/// <summary>
/// Subscription licensing for installed shop servers.
///
/// The CyberTime cloud signs a license (ECDSA P-256) bound to ONE shop computer (machine fingerprint).
/// The shop server only holds the cloud's PUBLIC key, so editing the database, the license file or the
/// clock cannot extend a subscription. The license works offline for <see cref="OfflineDays"/> days after
/// its last online refresh; then (or after the subscription ends) the shop goes read-only: open sessions
/// can still be closed and billed, but no new session can start until it renews.
/// Enforcement is on only when the server is configured with a cloud address (CYBERTIME_CLOUD_URL).
/// </summary>
public record LicensePayload(
    [property: JsonPropertyName("v")] int Version,
    [property: JsonPropertyName("shopId")] int ShopId,
    [property: JsonPropertyName("shopName")] string ShopName,
    [property: JsonPropertyName("plan")] string Plan,
    [property: JsonPropertyName("deviceLimit")] int DeviceLimit,
    [property: JsonPropertyName("machineId")] string MachineId,
    [property: JsonPropertyName("expiresAt")] long ExpiresAt,
    [property: JsonPropertyName("issuedAt")] long IssuedAt,
    [property: JsonPropertyName("offlineDays")] int OfflineDays);

public record SignedLicense(
    [property: JsonPropertyName("payload")] string Payload,
    [property: JsonPropertyName("signature")] string Signature);

public static class LicenseRules
{
    public const int OfflineDays = 15;
    public const int GraceDays = 3;
    public const int TrialDays = 14;

    public record State(string Status, bool CanStartSessions, string Message, LicensePayload? License, long? DaysLeft);

    /// <summary>Pure rule set (unit-tested). lastSeen protects against turning the clock back.</summary>
    public static State Evaluate(LicensePayload? lic, string? signatureError, string machineId, long now, long lastSeen)
    {
        if (signatureError != null) return new("invalid", false, signatureError, null, null);
        if (lic == null) return new("unlicensed", false, "السيستم مش متفعّل. ابدأ التجربة المجانية أو اكتب كود التفعيل.", null, null);
        if (!string.Equals(lic.MachineId, machineId, StringComparison.Ordinal))
            return new("wrong_machine", false, "الرخصة دي متفعّلة على كمبيوتر تاني. كلم الدعم لنقلها.", lic, null);
        if (lastSeen - now > 3600)
            return new("clock", false, "ساعة الكمبيوتر اترجعت لورا. ظبط التاريخ والوقت واتصل بالإنترنت دقيقة.", lic, null);
        var daysLeft = (long)Math.Ceiling((lic.ExpiresAt - now) / 86400.0);
        if (now > lic.ExpiresAt + GraceDays * 86400L)
            return new("expired", false, "الاشتراك خلص. الجلسات المفتوحة تتقفل عادي، بس مفيش جلسات جديدة لحد التجديد.", lic, daysLeft);
        var offlineEnd = lic.IssuedAt + Math.Clamp(lic.OfflineDays, 1, 60) * 86400L;
        if (now > offlineEnd)
            return new("offline", false, $"السيستم شغال من غير إنترنت أكتر من {lic.OfflineDays} يوم. وصّل الكمبيوتر بالنت دقيقة عشان يتأكد من الاشتراك.", lic, daysLeft);
        if (now > lic.ExpiresAt)
            return new("grace", true, $"الاشتراك خلص. فاضل مهلة {Math.Max(1, (lic.ExpiresAt + GraceDays * 86400L - now) / 86400)} يوم وبعدها الجلسات الجديدة هتتوقف.", lic, daysLeft);
        var trial = lic.Plan == "trial";
        var msg = daysLeft <= 5 ? $"{(trial ? "التجربة" : "الاشتراك")} فاضل له {daysLeft} يوم. جدد عشان الشغل ما يقفش." : (trial ? "نسخة تجربة" : "مفعّل");
        return new(trial ? "trial" : "active", true, msg, lic, daysLeft);
    }
}

public static class MachineFingerprint
{
    /// <summary>Stable per computer: Windows MachineGuid, Linux /etc/machine-id, else a generated id in the data folder.</summary>
    public static string Get(string dataDir)
    {
        var overrideId = Environment.GetEnvironmentVariable("CYBERTIME_MACHINE_ID");
        string raw = overrideId ?? "";
        if (raw.Length == 0 && OperatingSystem.IsWindows())
        {
            try
            {
                using var key = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\Cryptography");
                raw = key?.GetValue("MachineGuid") as string ?? "";
            }
            catch { }
        }
        if (raw.Length == 0 && File.Exists("/etc/machine-id")) raw = File.ReadAllText("/etc/machine-id").Trim();
        if (raw.Length == 0)
        {
            Directory.CreateDirectory(dataDir);
            var file = Path.Combine(dataDir, "machine.id");
            if (!File.Exists(file)) File.WriteAllText(file, Guid.NewGuid().ToString("N"));
            raw = File.ReadAllText(file).Trim();
        }
        var hash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes("cybertime-machine-v1|" + raw)));
        return $"{hash[..5]}-{hash[5..10]}-{hash[10..15]}-{hash[15..20]}";
    }
}

/// <summary>Shop-side guard: holds the installed license, refreshes it online, answers "may this shop start a session?".</summary>
public class LicenseGuard
{
    private readonly ILogger<LicenseGuard> _log;
    private readonly string _dir;
    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(15) };
    private readonly object _gate = new();
    private SignedLicense? _signed;
    private LicensePayload? _payload;
    private string? _error;
    private long _lastSeen;

    public string? CloudUrl { get; }
    public bool Enforced => !string.IsNullOrWhiteSpace(CloudUrl);
    public string MachineId { get; }
    public long? LastRefreshAt { get; private set; }
    public string? LastRefreshError { get; private set; }

    public LicenseGuard(ILogger<LicenseGuard> log)
    {
        _log = log;
        var db = Environment.GetEnvironmentVariable("CYBERCAFE_DB");
        _dir = Environment.GetEnvironmentVariable("CYBERCAFE_DATA_KEYS")
               ?? (db != null ? Path.GetDirectoryName(Path.GetFullPath(db))! : AppContext.BaseDirectory);
        Directory.CreateDirectory(_dir);
        CloudUrl = Environment.GetEnvironmentVariable("CYBERTIME_CLOUD_URL")?.TrimEnd('/');
        MachineId = MachineFingerprint.Get(_dir);
        Load();
    }

    string LicensePath => Path.Combine(_dir, "license.json");
    string ClockPath => Path.Combine(_dir, "license.clock");
    string PinnedKeyPath => Path.Combine(_dir, "license-public.pem");

    /// <summary>Public key: shipped next to the server (preferred) or pinned on first contact with the cloud.</summary>
    string? PublicKeyPem()
    {
        var env = Environment.GetEnvironmentVariable("CYBERTIME_LICENSE_PUBKEY");
        if (!string.IsNullOrWhiteSpace(env)) return File.Exists(env) ? File.ReadAllText(env) : env;
        var shipped = Path.Combine(AppContext.BaseDirectory, "license-public.pem");
        if (File.Exists(shipped)) return File.ReadAllText(shipped);
        return File.Exists(PinnedKeyPath) ? File.ReadAllText(PinnedKeyPath) : null;
    }

    public static string? Verify(SignedLicense s, string? publicPem, out LicensePayload? payload)
    {
        payload = null;
        if (string.IsNullOrWhiteSpace(publicPem)) return "مفتاح التحقق من الرخصة مش موجود";
        try
        {
            using var ecdsa = ECDsa.Create();
            ecdsa.ImportFromPem(publicPem);
            if (!ecdsa.VerifyData(Encoding.UTF8.GetBytes(s.Payload), Convert.FromBase64String(s.Signature), HashAlgorithmName.SHA256))
                return "ملف الرخصة متعدّل أو مش أصلي";
            payload = JsonSerializer.Deserialize<LicensePayload>(s.Payload);
            return payload == null || payload.Version != 1 ? "صيغة الرخصة مش معروفة" : null;
        }
        catch (Exception) { return "ملف الرخصة تالف"; }
    }

    void Load()
    {
        lock (_gate)
        {
            try { _lastSeen = File.Exists(ClockPath) && long.TryParse(File.ReadAllText(ClockPath), out var ls) ? ls : 0; } catch { _lastSeen = 0; }
            _signed = null; _payload = null; _error = null;
            if (!File.Exists(LicensePath)) return;
            try
            {
                _signed = JsonSerializer.Deserialize<SignedLicense>(File.ReadAllText(LicensePath));
                if (_signed == null) { _error = "ملف الرخصة تالف"; return; }
                _error = Verify(_signed, PublicKeyPem(), out _payload);
            }
            catch { _error = "ملف الرخصة تالف"; }
        }
    }

    public LicenseRules.State Current()
    {
        var now = Clock.Now;
        lock (_gate)
        {
            if (!Enforced) return new("not_required", true, "", null, null);
            var state = LicenseRules.Evaluate(_payload, _error, MachineId, now, _lastSeen);
            if (now > _lastSeen && state.Status != "clock")
            {
                _lastSeen = now;
                try { File.WriteAllText(ClockPath, now.ToString()); } catch { }
            }
            return state;
        }
    }

    async Task<string?> Install(SignedLicense signed, CancellationToken ct)
    {
        if (PublicKeyPem() == null)
        {
            // Trust on first use: pin the cloud key the first time this computer activates.
            var pem = await _http.GetStringAsync(CloudUrl + "/api/license/public-key", ct);
            if (!pem.Contains("BEGIN PUBLIC KEY")) return "رد السحابة مش مفهوم";
            await File.WriteAllTextAsync(PinnedKeyPath, pem, ct);
        }
        var err = Verify(signed, PublicKeyPem(), out var payload);
        if (err != null) return err;
        if (payload!.MachineId != MachineId) return "الرخصة اللي رجعت مش لنفس الكمبيوتر";
        var temp=LicensePath+"."+Guid.NewGuid().ToString("N")+".tmp";
        try {
            await File.WriteAllTextAsync(temp,JsonSerializer.Serialize(signed),ct);
            File.Move(temp,LicensePath,true);
        } finally { if(File.Exists(temp)) File.Delete(temp); }
        lock (_gate) { _lastSeen = Clock.Now; try { File.WriteAllText(ClockPath, _lastSeen.ToString()); } catch { } }
        Load();
        LastRefreshAt = Clock.Now; LastRefreshError = null;
        return null;
    }

    async Task<(SignedLicense? lic, string? error)> Call(string path, object body, CancellationToken ct)
    {
        try
        {
            using var res = await _http.PostAsJsonAsync(CloudUrl + path, body, ct);
            var text = await res.Content.ReadAsStringAsync(ct);
            using var doc = JsonDocument.Parse(text.Length == 0 ? "{}" : text);
            if (!res.IsSuccessStatusCode)
                return (null, doc.RootElement.TryGetProperty("error", out var e) ? e.GetString() : $"السحابة رفضت ({(int)res.StatusCode})");
            var lic = JsonSerializer.Deserialize<SignedLicense>(doc.RootElement.GetProperty("license").GetRawText());
            return (lic, lic == null ? "رد السحابة ناقص" : null);
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or JsonException or KeyNotFoundException)
        {
            return (null, "مش قادر أوصل لسيرفر التفعيل. اتأكد إن الكمبيوتر متصل بالإنترنت.");
        }
    }

    /// <summary>code = an activation code from the platform owner, or "TRIAL" for the free trial (once per computer).</summary>
    public async Task<string?> ActivateAsync(string code, string shopName, CancellationToken ct)
    {
        if (!Enforced) return "السيرفر ده مش مربوط بسيرفر تفعيل";
        var (lic, err) = await Call("/api/license/machine-activate", new { code, machineId = MachineId, shopName }, ct);
        if (lic == null) return err;
        return await Install(lic, ct);
    }

    public async Task<string?> RefreshAsync(CancellationToken ct)
    {
        if (!Enforced) return null;
        LicensePayload? current;
        lock (_gate) current = _payload;
        if (current == null) return "مفيش رخصة لتحديثها";
        var (lic, err) = await Call("/api/license/machine-refresh", new { shopId = current.ShopId, machineId = MachineId }, ct);
        if (lic == null) { LastRefreshError = err; return err; }
        return await Install(lic, ct);
    }

    /// <summary>Local shop rows follow the license so the existing app screens show the right plan and days.</summary>
    public async Task MirrorIntoAsync(AppDb db)
    {
        LicensePayload? p;
        lock (_gate) p = _payload;
        if (!Enforced || p == null || p.MachineId != MachineId) return;
        var shops=await db.Shops.IgnoreQueryFilters().Where(s => s.Status != "archived").ToListAsync();
        if(shops.Count>1) { _log.LogError("Machine license not mirrored: multiple local shops require operator review"); return; }
        foreach (var shop in shops)
        {
            shop.ExpiresAt = p.ExpiresAt; shop.Plan = p.Plan; shop.DeviceLimit = p.DeviceLimit;
        }
        await db.SaveChangesAsync();
    }
}

/// <summary>Refreshes the license every 6 hours while online (and right away after start).</summary>
public class LicenseRefreshWorker : BackgroundService
{
    private readonly LicenseGuard _guard;
    private readonly IServiceScopeFactory _scopes;
    public LicenseRefreshWorker(LicenseGuard guard, IServiceScopeFactory scopes) { _guard = guard; _scopes = scopes; }
    protected override async Task ExecuteAsync(CancellationToken ct)
    {
        if (!_guard.Enforced) return;
        while (!ct.IsCancellationRequested)
        {
            var err = await _guard.RefreshAsync(ct);
            if (err == null)
            {
                using var scope = _scopes.CreateScope();
                await _guard.MirrorIntoAsync(scope.ServiceProvider.GetRequiredService<AppDb>());
            }
            try { await Task.Delay(err == null ? TimeSpan.FromHours(6) : TimeSpan.FromMinutes(10), ct); }
            catch (OperationCanceledException) { break; }
        }
    }
}
