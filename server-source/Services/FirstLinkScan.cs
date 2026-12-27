using System.Buffers.Binary;
using System.Collections.Concurrent;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;

namespace CyberCafe.Api.Services;

/// <summary>Read-only, bounded discovery on the lab server's configured LAN interface.</summary>
public static class FirstLinkScan
{
    public record Candidate(string Ip, int Port, bool Ftp, bool Health, string? Platform, string? Version, string? Console);
    public record Health(string? Platform, string? Version);
    public static IPAddress[] Targets(IPAddress own, int prefix)
    {
        if (!LinkFtp.LocalIp(own.ToString(), out _) || prefix is < 1 or > 30) return Array.Empty<IPAddress>();
        var value = BinaryPrimitives.ReadUInt32BigEndian(own.GetAddressBytes());
        // Scan at most the /24 containing this interface, never outside its actual subnet.
        var mask = uint.MaxValue << (32 - Math.Max(24,prefix));
        var start = value & mask;
        var end = start | ~mask;
        var targets = new List<IPAddress>();
        for (uint n = start + 1; n < end; n++)
        {
            if (n == value) continue;
            var bytes = new byte[4];
            BinaryPrimitives.WriteUInt32BigEndian(bytes,n);
            var addr = new IPAddress(bytes);
            if (LinkFtp.LocalIp(addr.ToString(),out _)) targets.Add(addr);
        }
        return targets.ToArray();
    }
    public static bool IsFtpBanner(string s) => s.StartsWith("220 ",StringComparison.Ordinal) || s.StartsWith("220-",StringComparison.Ordinal);
    public static Health? ParseHealth(string s)
    {
        try
        {
            using var json = JsonDocument.Parse(s);
            var b = json.RootElement;
            if (b.ValueKind != JsonValueKind.Object || !b.TryGetProperty("service",out var service) || service.ValueKind!=JsonValueKind.String || service.GetString()!="playtime-guard" ||
                !b.TryGetProperty("proto",out var proto) || proto.ValueKind!=JsonValueKind.Number || !proto.TryGetInt32(out var v) || v!=1) return null;
            string? Field(string name) => b.TryGetProperty(name,out var p) && p.ValueKind==JsonValueKind.String && p.GetString() is string t && t.Length<=80 ? t : null;
            return new Health(Field("platform"),Field("version"));
        }
        catch(JsonException) { return null; }
    }
    public static int? InterfacePrefix(IPAddress own) => NetworkInterface.GetAllNetworkInterfaces()
        .Where(n => n.OperationalStatus==OperationalStatus.Up)
        .SelectMany(n=>n.GetIPProperties().UnicastAddresses)
        .Where(a=>a.Address.Equals(own)).Select(a=>(int?)a.PrefixLength).FirstOrDefault();
    static async Task<bool> FtpAsync(IPAddress ip,int port,CancellationToken ct)
    {
        using var deadline=CancellationTokenSource.CreateLinkedTokenSource(ct);deadline.CancelAfter(800);
        try
        {
            using var socket=new TcpClient(AddressFamily.InterNetwork);
            await socket.ConnectAsync(ip,port,deadline.Token);
            using var stream=socket.GetStream();
            var buffer=new byte[512];int n=0;
            while(n<buffer.Length)
            {
                int read=await stream.ReadAsync(buffer.AsMemory(n),deadline.Token);
                if(read==0)break;n+=read;
                if(Array.IndexOf(buffer,(byte)'\n',0,n)>=0)break;
            }
            return IsFtpBanner(Encoding.ASCII.GetString(buffer,0,n));
        }
        catch(Exception e) when(e is IOException or SocketException or OperationCanceledException) { return false; }
    }
    static async Task<Health?> HealthAsync(HttpClient http,IPAddress ip,CancellationToken ct)
    {
        using var deadline=CancellationTokenSource.CreateLinkedTokenSource(ct);deadline.CancelAfter(800);
        try
        {
            using var response=await http.GetAsync($"http://{ip}:34288/api/health",HttpCompletionOption.ResponseHeadersRead,deadline.Token);
            if(!response.IsSuccessStatusCode || response.Content.Headers.ContentLength>2048) return null;
            using var stream=await response.Content.ReadAsStreamAsync(deadline.Token);
            var buffer=new byte[2049];int n=0;
            while(n<buffer.Length)
            {
                int read=await stream.ReadAsync(buffer.AsMemory(n),deadline.Token);
                if(read==0)break;n+=read;
            }
            return n>2048?null:ParseHealth(Encoding.UTF8.GetString(buffer,0,n));
        }
        catch(Exception e) when(e is HttpRequestException or IOException or OperationCanceledException) { return null; }
    }
    public static async Task<Candidate[]> RunAsync(IPAddress own,int prefix,CancellationToken ct)
    {
        using var http=new HttpClient(new HttpClientHandler{AllowAutoRedirect=false,UseProxy=false}){Timeout=Timeout.InfiniteTimeSpan};
        var found=new ConcurrentBag<Candidate>();
        await Parallel.ForEachAsync(Targets(own,prefix),new ParallelOptions{MaxDegreeOfParallelism=24,CancellationToken=ct},async (ip,token)=>{
            // Modded PS4 = GoldHEN FTP on 2121. Modded PS5 = etaHEN FTP on 1337. Our payload answers on 34288.
            var ps4=FtpAsync(ip,2121,token);var ps5=FtpAsync(ip,1337,token);var health=HealthAsync(http,ip,token);
            await Task.WhenAll(ps4,ps5,health);var h=await health;
            var console=h?.Platform is "ps4" or "ps5" ? h.Platform : await ps5 ? "ps5" : await ps4 ? "ps4" : null;
            if(await ps4||await ps5||h!=null)found.Add(new Candidate(ip.ToString(),34288,await ps4||await ps5,h!=null,h?.Platform,h?.Version,console));
        });
        return found.OrderByDescending(x=>x.Health).ThenBy(x=>x.Ip,StringComparer.Ordinal).ToArray();
    }
}
