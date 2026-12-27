using System.Net.Sockets;
using System.Text;
using System.Text.Json;

namespace CyberCafe.Api.Services;

/// <summary>Reads the console token from GoldHEN's FTP (2121) so pairing is one tap.</summary>
public static class FtpToken
{
    public static string? Read(string ip, int port = 2121)
    {
        try
        {
            using var ctrl = new TcpClient();
            ctrl.Connect(ip, port);
            ctrl.ReceiveTimeout = 4000;
            var stream = ctrl.GetStream();
            var reader = new StreamReader(stream, Encoding.UTF8);
            var writer = new StreamWriter(stream, Encoding.UTF8) { AutoFlush = true, NewLine = "\r\n" };

            if (reader.ReadLine()?.StartsWith("220") != true) return null;
            writer.WriteLine("USER anonymous"); reader.ReadLine();
            writer.WriteLine("PASS cybercafe@"); reader.ReadLine();
            writer.WriteLine("TYPE I"); reader.ReadLine();
            writer.WriteLine("PASV");
            var pasv = reader.ReadLine() ?? "";
            var a = pasv.IndexOf('(');
            var b = pasv.IndexOf(')');
            if (a < 0 || b < 0) return null;
            var nums = pasv.Substring(a + 1, b - a - 1).Split(',');
            var dataPort = int.Parse(nums[4]) * 256 + int.Parse(nums[5]);

            using var data = new TcpClient();
            data.Connect(ip, dataPort);
            data.ReceiveTimeout = 4000;
            writer.WriteLine("RETR /data/playtime-guard/lan.json");
            reader.ReadLine();
            using var dataStream = data.GetStream();
            var buffer = new byte[8192];
            var sb = new StringBuilder();
            int n;
            while ((n = dataStream.Read(buffer, 0, buffer.Length)) > 0)
                sb.Append(Encoding.UTF8.GetString(buffer, 0, n));
            reader.ReadLine();
            writer.WriteLine("QUIT");

            using var doc = JsonDocument.Parse(sb.ToString());
            return doc.RootElement.TryGetProperty("token", out var t) ? t.GetString() : null;
        }
        catch
        {
            return null;
        }
    }
}
