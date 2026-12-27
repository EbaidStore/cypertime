using System.Net.Sockets;
using System.Text;

namespace CyberCafe.Api.Services;

/// <summary>Uploads the playtime-guard ELF to a console over GoldHEN's FTP (port 2121).</summary>
public static class FtpPayload
{
    public record Result(bool Ok, string? Error);

    public static Result Upload(string ip, string localPath, string remotePath, int port = 2121)
    {
        try
        {
            using var ctrl = new TcpClient();
            ctrl.Connect(ip, port);
            ctrl.ReceiveTimeout = 8000;
            ctrl.SendTimeout = 8000;
            var stream = ctrl.GetStream();
            var reader = new StreamReader(stream, Encoding.UTF8);
            var writer = new StreamWriter(stream, Encoding.UTF8) { AutoFlush = true, NewLine = "\r\n" };

            if (reader.ReadLine()?.StartsWith("220") != true) return new Result(false, "سيرفر FTP على الجهاز مش بيرد");

            writer.WriteLine("USER anonymous"); reader.ReadLine();
            writer.WriteLine("PASS cybercafe@");
            var pass = reader.ReadLine() ?? "";
            if (!pass.StartsWith("230") && !pass.StartsWith("331"))
                return new Result(false, "مفيش دخول لـ FTP على الجهاز");

            writer.WriteLine("TYPE I"); reader.ReadLine();
            writer.WriteLine("PASV");
            var pasv = reader.ReadLine() ?? "";
            var a = pasv.IndexOf('(');
            var b = pasv.IndexOf(')');
            if (a < 0 || b < 0) return new Result(false, "الجهاز مش قادر يفتح قناة نقل بيانات");
            var nums = pasv.Substring(a + 1, b - a - 1).Split(',');
            var dataPort = int.Parse(nums[4]) * 256 + int.Parse(nums[5]);

            using var data = new TcpClient();
            data.Connect(ip, dataPort);
            data.ReceiveTimeout = 8000;
            data.SendTimeout = 8000;

            writer.WriteLine("STOR " + remotePath);
            var stor = reader.ReadLine() ?? "";
            if (!stor.StartsWith("150") && !stor.StartsWith("125"))
                return new Result(false, $"الجهاز رفض استلام البايلود: {stor.Trim()}");

            using (var file = File.OpenRead(localPath))
                file.CopyTo(data.GetStream());

            data.Close();
            var done = reader.ReadLine() ?? "";
            if (!done.StartsWith("226") && !done.StartsWith("250"))
                return new Result(false, $"نقل البايلود ما اكملش: {done.Trim()}");

            // Best effort: make the ELF executable. Not all FTP servers implement SITE CHMOD.
            writer.WriteLine("SITE CHMOD 755 " + remotePath);
            reader.ReadLine();
            writer.WriteLine("QUIT");

            return new Result(true, null);
        }
        catch (Exception ex)
        {
            return new Result(false, ex.Message);
        }
    }
}
