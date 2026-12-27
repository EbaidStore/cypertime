using System;
using System.IO;
using System.Text.Json;

namespace CyberCafeCashier;

/// <summary>
/// Only the server address is stored. No password, key or token ever touches the disk.
/// </summary>
internal static class AppSettings
{
    private static string Folder =>
        Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
            Environment.GetEnvironmentVariable("CYBERCAFE_LAN_LAB")=="1" ? "CyberCafeCashier-LinkLab" : Environment.GetEnvironmentVariable("CYBERTIME_CASHIER_DEMO") == "1" ? "CyberCafeCashier-Demo" : "CyberCafeCashier");

    private static string FilePath => Path.Combine(Folder, "settings.json");

    private sealed class Payload
    {
        public string? Server { get; set; }
    }

    public static string? Load()
    {
        try
        {
            if (Environment.GetEnvironmentVariable("CYBERCAFE_LAN_LAB")=="1") return Environment.GetEnvironmentVariable("CYBERTIME_LAB_URL");
            if (!File.Exists(FilePath)) return Environment.GetEnvironmentVariable("CYBERTIME_CASHIER_DEMO") == "1" ? "http://127.0.0.1:5081" : null;
            var data = JsonSerializer.Deserialize<Payload>(File.ReadAllText(FilePath));
            return string.IsNullOrWhiteSpace(data?.Server) ? null : data!.Server;
        }
        catch
        {
            return null;
        }
    }

    public static void Save(string server)
    {
        Directory.CreateDirectory(Folder);
        File.WriteAllText(
            FilePath,
            JsonSerializer.Serialize(new Payload { Server = server }));
    }

    /// <summary>Turns "192.168.1.9:5080" into "http://192.168.1.9:5080" and rejects junk.</summary>
    public static bool TryNormalise(string raw, out string normalised, out string error)
    {
        normalised = string.Empty;
        error = string.Empty;
        var value = (raw ?? string.Empty).Trim().TrimEnd('/');
        if (value.Length == 0)
        {
            error = "اكتب عنوان السيرفر";
            return false;
        }
        if (!value.StartsWith("http://", StringComparison.OrdinalIgnoreCase) &&
            !value.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
        {
            value = "http://" + value;
        }
        if (!Uri.TryCreate(value, UriKind.Absolute, out var uri) ||
            (uri.Scheme != Uri.UriSchemeHttp && uri.Scheme != Uri.UriSchemeHttps) ||
            string.IsNullOrWhiteSpace(uri.Host) || uri.UserInfo.Length != 0 || uri.AbsolutePath != "/" || uri.Query.Length != 0 || uri.Fragment.Length != 0)
        {
            error = "العنوان مش صحيح. مثال: 192.168.1.9:5080";
            return false;
        }
        normalised = uri.GetLeftPart(UriPartial.Authority);
        return true;
    }
}
