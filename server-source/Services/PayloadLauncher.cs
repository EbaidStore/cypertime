using System.Net;
using System.Net.Sockets;

namespace CyberCafe.Api.Services;

/// <summary>
/// Starts the CyberTime payload on a shop-owned, already-modded PS4 by handing the bundled ELF to the console's
/// payload loader on the LAN (elfldr on 9021 by default; GoldHEN BinLoader 9090 when the owner selects it).
/// Only private LAN addresses, only the server's own bundled ELF, and only when an operator asks or a paired
/// console dropped out of control. Nothing here modifies firmware.
/// </summary>
public static class PayloadLauncher
{
    public static readonly int[] KnownLoaderPorts = { 9021, 9090 };

    /// <summary>PS4 and PS5 get their own build of the same payload.</summary>
    public static string? BundledElfPath(IWebHostEnvironment env, string deviceType = "ps4")
    {
        var ps5 = deviceType == "ps5";
        var file = ps5 ? "playtime_guard_ps5.elf" : "playtime_guard.elf";
        var candidates = new[]
        {
            Environment.GetEnvironmentVariable(ps5 ? "CYBERCAFE_PAYLOAD_ELF_PS5" : "CYBERCAFE_PAYLOAD_ELF"),
            Path.Combine(env.ContentRootPath, "payload", file),
            Path.Combine(AppContext.BaseDirectory, "payload", file),
            Path.Combine(env.ContentRootPath, "..", "release", "payloads", file),
            Path.Combine(env.ContentRootPath, "..", "payload-source", "build", ps5 ? "ps5" : "ps4", file),
        };
        return candidates.FirstOrDefault(p => !string.IsNullOrWhiteSpace(p) && File.Exists(p));
    }

    public static string? BundledPluginPath(IWebHostEnvironment env)
    {
        var candidates = new[]
        {
            Environment.GetEnvironmentVariable("CYBERCAFE_INPUT_PRX"),
            Path.Combine(env.ContentRootPath, "payload", "cybertime_input.prx"),
            Path.Combine(AppContext.BaseDirectory, "payload", "cybertime_input.prx"),
            Path.Combine(env.ContentRootPath, "..", "release", "payloads", "cybertime_input.prx"),
            Path.Combine(env.ContentRootPath, "..", "payload-source", "build", "ps4", "cybertime_input.prx"),
        };
        return candidates.FirstOrDefault(p => !string.IsNullOrWhiteSpace(p) && File.Exists(p));
    }

    public record Result(bool Sent, int? Port, string? Error);

    /// <summary>PS4: GoldHEN BinLoader 9090 first, then elfldr 9021. PS5: elfldr 9021 (etaHEN / kstuff).</summary>
    public static int[] LoaderPortsFor(string? deviceType) => deviceType == "ps5" ? new[] { 9021 } : new[] { 9090, 9021 };

    public static async Task<Result> LaunchAsync(IPAddress ip, byte[] elf, int? preferredPort, CancellationToken ct, string? deviceType = "ps4")
    {
        if (!LinkFtp.LocalIp(ip.ToString(), out _)) return new(false, null, "العنوان لازم يكون جوه شبكة المحل");
        if (!LinkFtp.ValidElf(elf)) return new(false, null, "ملف البايلود مش ELF صالح لـ PS4");
        var ports = preferredPort is int p ? new[] { p } : LoaderPortsFor(deviceType);
        string? lastError = null;
        foreach (var port in ports)
        {
            try
            {
                using var tcp = new TcpClient { NoDelay = true, SendTimeout = 8000 };
                using var connect = CancellationTokenSource.CreateLinkedTokenSource(ct);
                connect.CancelAfter(TimeSpan.FromSeconds(3));
                await tcp.ConnectAsync(ip, port, connect.Token);
                await using var stream = tcp.GetStream();
                using var write = CancellationTokenSource.CreateLinkedTokenSource(ct);
                write.CancelAfter(TimeSpan.FromSeconds(20));
                await stream.WriteAsync(elf, write.Token);
                await stream.FlushAsync(write.Token);
                tcp.Client.Shutdown(SocketShutdown.Send);
                return new(true, port, null);
            }
            catch (Exception ex) when (ex is SocketException or OperationCanceledException or IOException)
            {
                lastError = $"لودر البايلود مش فاتح على {port}";
            }
        }
        return new(false, null, (lastError ?? "تعذر الاتصال") + (deviceType == "ps5" ? ". شغّل etaHEN (أو elfldr) على الـ PS5." : ". شغّل GoldHEN وفعّل BinLoader Server من إعداداته."));
    }

    /// <summary>Polls the payload's public health endpoint until it answers (or the wait ends).</summary>
    /// <summary>The payload version shipped with this server; an older one on the console is replaced on link.</summary>
    public const string BundledVersion = "cybertime-0.6.11";

    public static string? VersionOf(ConsoleResult health) =>
        health.Ok && health.Body is { ValueKind: System.Text.Json.JsonValueKind.Object } b &&
        b.TryGetProperty("version", out var v) && v.ValueKind == System.Text.Json.JsonValueKind.String ? v.GetString() : null;

    public static async Task<bool> WaitForHealthAsync(ConsoleGateways gw, Device d, TimeSpan wait, CancellationToken ct)
    {
        var until = DateTime.UtcNow + wait;
        while (DateTime.UtcNow < until && !ct.IsCancellationRequested)
        {
            var health = await gw.Http.HealthAsync(d);
            if (health.Ok) return true;
            try { await Task.Delay(1000, ct); } catch (OperationCanceledException) { break; }
        }
        return false;
    }
}
