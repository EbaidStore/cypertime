namespace CyberCafe.Api.Services;

/// <summary>Finds the local ELF and pushes it to the console while pairing.</summary>
public static class PayloadDeploy
{
    public static object Deploy(string? ip, IWebHostEnvironment env)
    {
        if (string.IsNullOrWhiteSpace(ip))
            return new { uploaded = false, skipped = true, error = "مفيش IP للجهاز" };

        var local = Environment.GetEnvironmentVariable("CYBERCAFE_PAYLOAD_ELF");
        if (string.IsNullOrWhiteSpace(local))
            local = Path.Combine(env.ContentRootPath, "payload", "playtime_guard.elf");
        if (!File.Exists(local))
            local = Path.Combine(env.ContentRootPath, "playtime_guard.elf");

        if (!File.Exists(local))
            return new
            {
                uploaded = false,
                skipped = true,
                error = "ملف playtime_guard.elf مش موجود. حطه في مجلد server\\payload أو حط المسار في CYBERCAFE_PAYLOAD_ELF."
            };

        var remote = Environment.GetEnvironmentVariable("CYBERCAFE_PAYLOAD_REMOTE");
        if (string.IsNullOrWhiteSpace(remote)) remote = "/data/playtime-guard/playtime_guard.elf";

        var res = FtpPayload.Upload(ip.Trim(), local, remote);
        return new { uploaded = res.Ok, skipped = false, error = res.Error, remote };
    }
}
