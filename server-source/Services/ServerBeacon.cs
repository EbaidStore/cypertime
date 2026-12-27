using System.Net;
using System.Net.Sockets;
using System.Text;

namespace CyberCafe.Api.Services;

/// <summary>
/// Lets the cashier apps (Android, iPhone, Windows) find this server on the shop Wi-Fi without anyone
/// typing an address: broadcasts {"service":"cybertime-server","port":N} on UDP 34291 every 2 seconds.
/// Contains no secrets. Disabled when the server only listens on localhost.
/// </summary>
public class ServerBeacon : BackgroundService
{
    public const int Port = 34291;
    private readonly ILogger<ServerBeacon> _log;
    public ServerBeacon(ILogger<ServerBeacon> log) => _log = log;

    public static byte[] Message(int httpPort) =>
        Encoding.UTF8.GetBytes($"{{\"service\":\"cybertime-server\",\"port\":{httpPort},\"version\":\"1.6\"}}");

    protected override async Task ExecuteAsync(CancellationToken ct)
    {
        if (Environment.GetEnvironmentVariable("CYBERCAFE_LOOPBACK") == "1" ||
            (Environment.GetEnvironmentVariable("CYBERCAFE_DEMO") == "1" && Environment.GetEnvironmentVariable("CYBERCAFE_LAN_LAB") != "1") ||
            Environment.GetEnvironmentVariable("CYBERCAFE_BEACON") == "0") return;
        var httpPort = int.TryParse(Environment.GetEnvironmentVariable("CYBERCAFE_PORT"), out var p) ? p : 5080;
        var payload = Message(httpPort);
        using var udp = new UdpClient { EnableBroadcast = true };
        var target = new IPEndPoint(IPAddress.Broadcast, Port);
        while (!ct.IsCancellationRequested)
        {
            try { await udp.SendAsync(payload, target, ct); }
            catch (OperationCanceledException) { break; }
            catch (Exception ex) { _log.LogDebug(ex, "beacon send failed"); }
            try { await Task.Delay(2000, ct); } catch (OperationCanceledException) { break; }
        }
    }
}
