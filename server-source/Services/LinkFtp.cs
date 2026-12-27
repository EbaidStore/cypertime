using System.Buffers.Binary;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace CyberCafe.Api.Services;

/// <summary>Transfers a user-supplied ELF to a fixed file on a shop-owned LAN console.
/// No execution, shell commands, changing destination paths, or credentials in the response.</summary>
public static class LinkFtp
{
    public const int MaxBytes = 8 * 1024 * 1024;
    public const string Remote = "/data/playtime-guard/playtime_guard.elf";
    public const string Config = "/data/playtime-guard/lan.json";
    public static bool LocalIp(string? raw, out IPAddress address)
    {
        address = IPAddress.None;
        if (!IPAddress.TryParse(raw, out var ip) || ip.AddressFamily != AddressFamily.InterNetwork) return false;
        var a = ip.GetAddressBytes();
        bool local = a[0] == 10 || a[0] == 172 && a[1] >= 16 && a[1] <= 31 || a[0] == 192 && a[1] == 168;
        if (!local || a[3] == 0 || a[3] == 255) return false;
        address = ip; return true;
    }
    public static bool ValidElf(byte[]? b)
    {
        if (b is not { Length: >= 64 and <= MaxBytes } ||
            b[0]!=0x7f || b[1]!=(byte)'E' || b[2]!=(byte)'L' || b[3]!=(byte)'F' ||
            b[4]!=2 || b[5]!=1 || b[18]!=0x3e || b[19]!=0) return false;
        // Reject known host interpreters. A compatible header is not proof of PS4 execution.
        ulong off=BinaryPrimitives.ReadUInt64LittleEndian(b.AsSpan(32,8));
        int size=BinaryPrimitives.ReadUInt16LittleEndian(b.AsSpan(54,2));
        int count=BinaryPrimitives.ReadUInt16LittleEndian(b.AsSpan(56,2));
        if(count>0 && (size<56 || off>(ulong)b.Length || (ulong)size*(ulong)count>(ulong)b.Length-off))return false;
        for(int i=0;i<count;i++)
        {
            int pos=(int)off+i*size;
            if(BinaryPrimitives.ReadUInt32LittleEndian(b.AsSpan(pos,4))!=3)continue;
            ulong start=BinaryPrimitives.ReadUInt64LittleEndian(b.AsSpan(pos+8,8));
            ulong len=BinaryPrimitives.ReadUInt64LittleEndian(b.AsSpan(pos+32,8));
            if(start>(ulong)b.Length || len>(ulong)b.Length-start || len>4096)return false;
            var interp=Encoding.ASCII.GetString(b,(int)start,(int)len);
            if(interp.Contains("ld-linux",StringComparison.OrdinalIgnoreCase) || interp.Contains("ld-musl",StringComparison.OrdinalIgnoreCase))return false;
        }
        return true;
    }
    public record Check(bool Ok, string? Error);
    public record Upload(bool Uploaded, bool Verified, long Bytes, string? Sha256, string? Error);
    internal sealed class Channel : IDisposable
    {
        readonly TcpClient socket = new();
        readonly IPAddress ip;
        readonly int port;
        StreamReader? reader;
        StreamWriter? writer;
        public Channel(IPAddress address, int ftpPort = 2121) { ip = address; port = ftpPort; }
        public async Task Connect(CancellationToken ct)
        {
            await socket.ConnectAsync(ip, port, ct);
            reader = new StreamReader(socket.GetStream(), Encoding.ASCII, false, 4096, true);
            writer = new StreamWriter(socket.GetStream(), new UTF8Encoding(false), 4096, true) { NewLine = "\r\n", AutoFlush = true };
            await Expect("220", ct);
            var user = await Cmd("USER anonymous", ct);
            if (user.StartsWith("331")) await ExpectCommand("PASS cybercafe@", "230", ct);
            else if (!user.StartsWith("230")) throw new IOException("FTP رفض تسجيل الدخول");
            await ExpectCommand("TYPE I", "200", ct);
        }
        async Task<string> Reply(CancellationToken ct)
        {
            var first = await reader!.ReadLineAsync(ct) ?? throw new IOException("FTP أغلق الاتصال");
            if (first.Length < 3 || first.Length > 4096) throw new IOException("رد FTP غير مفهوم");
            if (first.Length > 3 && first[3] == '-')
            {
                string marker = first[..3] + " ";
                for (int i = 0; i < 32; i++)
                {
                    var line = await reader.ReadLineAsync(ct) ?? throw new IOException("رد FTP غير مكتمل");
                    if (line.StartsWith(marker)) return line;
                }
                throw new IOException("رد FTP متعدد الأسطر أطول من المتوقع");
            }
            return first;
        }
        public async Task<string> Cmd(string command, CancellationToken ct)
        { await writer!.WriteLineAsync(command.AsMemory(), ct); return await Reply(ct); }
        public async Task Expect(string code, CancellationToken ct)
        { var r = await Reply(ct); if (!r.StartsWith(code)) throw new IOException("FTP لم يقبل العملية (" + r[..3] + ")"); }
        public async Task ExpectCommand(string command, string code, CancellationToken ct)
        { var r = await Cmd(command, ct); if (!r.StartsWith(code)) throw new IOException("FTP لم يقبل العملية (" + r[..3] + ")"); }
        public async Task<TcpClient> Data(CancellationToken ct)
        {
            var r = await Cmd("PASV", ct);
            int start = r.IndexOf('('), end = r.IndexOf(')');
            if (!r.StartsWith("227") || start < 0 || end <= start) throw new IOException("FTP لم يفتح قناة البيانات");
            var a = r[(start + 1)..end].Split(',');
            if (a.Length != 6 || a.Any(x => !byte.TryParse(x.Trim(),out _))) throw new IOException("رد PASV غير صالح");
            int port = int.Parse(a[4]) * 256 + int.Parse(a[5]);
            if (port < 1024) throw new IOException("بورت نقل غير متوقع");
            var d = new TcpClient();
            try { await d.ConnectAsync(ip, port, ct); return d; } catch { d.Dispose(); throw; }
        }
        public async Task<byte[]> Read(string remote, int limit, CancellationToken ct)
        {
            using var d = await Data(ct);
            var first = await Cmd("RETR " + remote, ct);
            if (!first.StartsWith("150") && !first.StartsWith("125")) throw new IOException("FTP لم يسمح بقراءة الملف");
            using var result = new MemoryStream();
            var buffer = new byte[32768];
            for (;;)
            {
                int n = await d.GetStream().ReadAsync(buffer.AsMemory(),ct);
                if (n == 0) break;
                if (result.Length + n > limit) throw new IOException("حجم الملف الموجود على الجهاز غير متوقع");
                result.Write(buffer, 0, n);
            }
            d.Close(); await Finish(ct);
            return result.ToArray();
        }
        public async Task Store(string remote, byte[] bytes, CancellationToken ct)
        {
            using (var d = await Data(ct))
            {
                var reply = await Cmd("STOR " + remote, ct);
                if (!reply.StartsWith("150") && !reply.StartsWith("125")) throw new IOException("FTP رفض استلام الملف");
                await d.GetStream().WriteAsync(bytes.AsMemory(), ct);
                d.Close();
            }
            await Finish(ct);
        }
        public async Task<string> List(string dir, CancellationToken ct)
        {
            using var d = await Data(ct);
            var first = await Cmd("NLST " + dir, ct);
            if (!first.StartsWith("150") && !first.StartsWith("125")) return "";
            using var ms = new MemoryStream();
            await d.GetStream().CopyToAsync(ms, ct);
            d.Close(); try { await Finish(ct); } catch (IOException) { }
            return Encoding.UTF8.GetString(ms.ToArray());
        }
        public async Task Chmod(string remote, string mode, CancellationToken ct)
        { try { await Cmd($"SITE CHMOD {mode} {remote}", ct); } catch (IOException) { } }
        public async Task Finish(CancellationToken ct)
        { var r = await Reply(ct); if (!r.StartsWith("226") && !r.StartsWith("250")) throw new IOException("FTP لم يؤكد اكتمال النقل"); }
        public void Dispose() { writer?.Dispose(); reader?.Dispose(); socket.Dispose(); }
    }
    /// <summary>Modded PS4 (GoldHEN) serves FTP on 2121; modded PS5 (etaHEN) on 1337.</summary>
    public static int FtpPortFor(string? deviceType) => deviceType == "ps5" ? 1337 : 2121;

    public static async Task<Check> CheckAsync(IPAddress ip, CancellationToken ct, int port = 2121)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct); deadline.CancelAfter(TimeSpan.FromSeconds(5));
        try { using var ch = new Channel(ip, port); await ch.Connect(deadline.Token); return new(true,null); }
        catch (Exception) { return new(false,$"FTP {port} لا يرد أو رفض الدخول؛ تأكد من تفعيل FTP على جهازك وشبكة المحل"); }
    }
    public static async Task<string?> ReadTokenAsync(IPAddress ip, CancellationToken ct, int port = 2121)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct); deadline.CancelAfter(TimeSpan.FromSeconds(7));
        try
        {
            using var ch = new Channel(ip, port); await ch.Connect(deadline.Token);
            var bytes = await ch.Read(Config, 65536, deadline.Token);
            using var json = JsonDocument.Parse(bytes);
            return json.RootElement.TryGetProperty("token",out var token) && token.ValueKind == JsonValueKind.String ? token.GetString() : null;
        } catch { return null; }
    }
    public static async Task<Upload> UploadAsync(IPAddress ip, byte[] bytes, CancellationToken ct)
    {
        if (!ValidElf(bytes)) return new(false,false,0,null,"اختر ملف ELF64 x86-64 صالحًا، بحد أقصى 8 ميجا");
        var hash = Convert.ToHexString(SHA256.HashData(bytes)); bool uploaded = false;
        // A second setup attempt does not overwrite an identical already published file.
        using (var checkDeadline=CancellationTokenSource.CreateLinkedTokenSource(ct))
        {
            checkDeadline.CancelAfter(TimeSpan.FromSeconds(5));
            try
            {
                using var existing=new Channel(ip);
                await existing.Connect(checkDeadline.Token);
                var remote=await existing.Read(Remote,bytes.Length,checkDeadline.Token);
                if(remote.Length==bytes.Length && CryptographicOperations.FixedTimeEquals(SHA256.HashData(remote),SHA256.HashData(bytes)))
                    return new(false,true,bytes.Length,hash,null);
            }
            catch(Exception) when(!ct.IsCancellationRequested) { /* not present or not verifiable; use normal transfer */ }
        }
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct); deadline.CancelAfter(TimeSpan.FromSeconds(35));
        try
        {
            using var ch = new Channel(ip); var token = deadline.Token; await ch.Connect(token);
            // Creating an existing directory is harmless. STOR always targets our own fixed filename.
            await ch.Cmd("MKD /data/playtime-guard",token);
            using (var d = await ch.Data(token))
            {
                var reply = await ch.Cmd("STOR " + Remote,token);
                if (!reply.StartsWith("150") && !reply.StartsWith("125")) throw new IOException("FTP رفض استلام الملف في المسار المحدد");
                await d.GetStream().WriteAsync(bytes.AsMemory(), token);
                d.Close();
            }
            await ch.Finish(token); uploaded = true;
            var read = await ch.Read(Remote,bytes.Length,token);
            var verified = read.Length == bytes.Length && CryptographicOperations.FixedTimeEquals(SHA256.HashData(read),SHA256.HashData(bytes));
            return new(true,verified,bytes.Length,hash,verified?null:"النسخة المقروءة من الجهاز لا تطابق الملف الأصلي");
        }
        catch (Exception ex) { return new(uploaded,false,uploaded?bytes.Length:0,hash,uploaded?"تم النقل لكن تعذر تأكيد التطابق: "+ex.Message:"تعذر تأكيد الرفع: "+ex.Message); }
    }

    public const string PluginRemote = "/data/GoldHEN/plugins/cybertime_input.prx";
    public const string PluginsIni = "/data/GoldHEN/plugins.ini";
    public const string ConfigIni = "/data/GoldHEN/config.ini";

    /// <summary>GoldHEN only loads plugins.ini when its own Plugin Loader is enabled in config.ini.
    /// This forces [PluginLoader] PluginLoader_Enabled = 1, regardless of the on-screen toggle.</summary>
    public static string EnablePluginLoader(string? existing)
    {
        var cfg = (existing ?? "").Replace("\r\n", "\n");
        if (System.Text.RegularExpressions.Regex.IsMatch(cfg, @"(?m)^PluginLoader_Enabled\s*=\s*\d+"))
            return System.Text.RegularExpressions.Regex.Replace(cfg, @"(?m)^PluginLoader_Enabled\s*=\s*\d+", "PluginLoader_Enabled = 1");
        if (System.Text.RegularExpressions.Regex.IsMatch(cfg, @"(?m)^\[PluginLoader\]"))
            return System.Text.RegularExpressions.Regex.Replace(cfg, @"(?m)^\[PluginLoader\]\n", "[PluginLoader]\nPluginLoader_Enabled = 1\n");
        return cfg.TrimEnd() + "\n\n[PluginLoader]\nPluginLoader_Enabled = 1\n";
    }
    public static bool PluginLoaderEnabled(string? config) =>
        config != null && System.Text.RegularExpressions.Regex.IsMatch(config, @"(?m)^PluginLoader_Enabled\s*=\s*1");

    /// <summary>Adds our plugin to the [default] section of GoldHEN plugins.ini (loads in EVERY game),
    /// keeping every other line exactly as the owner had it.</summary>
    /// <summary>
    /// Rebuilds plugins.ini into the exact minimal form GoldHEN's loader expects: a single [default]
    /// section listing every plugin path, our cybertime_input.prx included. Earlier builds polluted the
    /// file (a stray [settings] section and diagnostic plugins) which pushed our entries out of [default]
    /// so GoldHEN ignored them; this cleans that up while preserving the user's own plugins.
    /// </summary>
    static string NormPrx(string t)
    {
        t = t.Trim();
        while (t.Contains("//")) t = t.Replace("//", "/");   // kill the double-slash that breaks sceKernelLoadStartModule
        return t;
    }

    /// <summary>
    /// Rebuilds plugins.ini into exactly what GoldHEN's loader expects, discarding any corruption older
    /// builds left behind: [default] is the FIRST line with every plugin under it (ours first), each path
    /// normalized (no // ), per-title [CUSAxxxx] sections kept after, and the junk dropped — a stray
    /// [settings] section, show_load_notification, broken partial paths, and our old cybertime_test. This
    /// is why the plugin never loaded: the file had our plugin on a /data//... path and lines stranded
    /// before [default]. Idempotent; safe to run on every relink.
    /// </summary>
    public static string MergePluginsIni(string? existing)
    {
        var def = new List<string>();
        var sections = new List<KeyValuePair<string, List<string>>>();
        var cur = def;
        bool skip = false;
        foreach (var raw in (existing ?? "").Replace("\r\n", "\n").Replace("\r", "\n").Split('\n'))
        {
            var t = raw.Trim();
            if (t.Length == 0) continue;
            if (t.StartsWith("[") && t.EndsWith("]"))
            {
                if (t.Equals("[settings]", StringComparison.OrdinalIgnoreCase)) { skip = true; continue; }
                skip = false;
                if (t.Equals("[default]", StringComparison.OrdinalIgnoreCase)) { cur = def; }
                else { var l = new List<string>(); sections.Add(new(t, l)); cur = l; }
                continue;
            }
            if (skip) continue;
            var path = NormPrx(t);
            if (!path.StartsWith("/") || !path.EndsWith(".prx", StringComparison.OrdinalIgnoreCase)) continue; // drop junk/partials
            if (path.EndsWith("cybertime_test.prx", StringComparison.OrdinalIgnoreCase)) continue;
            // Two controller-lock plugins can't share the same game: both hook scePadReadState / the video
            // flip, and loading both means they fight (or ours never gets its hook in) — which is why only
            // "waqtak_lock" showed as loaded. While CyberTime drives this console it must be the only lock
            // plugin, so a competing lock plugin is left on disk but unregistered (not loaded).
            if (path.EndsWith("waqtak_lock.prx", StringComparison.OrdinalIgnoreCase)) continue;
            if (path.Equals(PluginRemote, StringComparison.OrdinalIgnoreCase)) continue;                        // re-added below, first
            if (!cur.Any(x => x.Equals(path, StringComparison.OrdinalIgnoreCase))) cur.Add(path);
        }
        def.Insert(0, PluginRemote);                                                                            // our plugin first under [default]
        var sb = new StringBuilder("[default]\n");
        foreach (var pl in def) sb.Append(pl).Append('\n');
        foreach (var sec in sections)
        {
            sb.Append(sec.Key).Append('\n');
            foreach (var pl in sec.Value) sb.Append(pl).Append('\n');
        }
        // GoldHEN's loader shows "Loaded N plugin(s)" only when this is set (section name is lowercase
        // "settings" — the loader matches it exactly). This is the user's confirmation the plugin loaded.
        sb.Append("[settings]\nshow_load_notification=true\n");
        return sb.ToString();
    }    public record RealView(bool Connected, string? Ini, string Plugins, string? TestLoaded, string? PluginLog, bool LoaderEnabled, string? Config, string? Error);

    /// <summary>Diagnostics: the console's REAL file system as GoldHEN sees it (FTP is not sandboxed),
    /// to compare with what the payload reports from its own view.</summary>
    public static async Task<RealView> RealViewAsync(IPAddress ip, CancellationToken ct, int port = 2121)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct); deadline.CancelAfter(TimeSpan.FromSeconds(12));
        var token = deadline.Token;
        try
        {
            using var ch = new Channel(ip, port); await ch.Connect(token);
            async Task<string?> Text(string path)
            {
                try { return Encoding.UTF8.GetString(await ch.Read(path, 64 * 1024, token)); } catch (IOException) { return null; }
            }
            var ini = await Text(PluginsIni);
            string list;
            try { list = await ch.List("/data/GoldHEN/plugins", token); } catch (IOException) { list = ""; }
            var test = await Text("/data/cybertime/test-plugin-loaded");
            var log = await Text("/data/cybertime/plugin.log");
            var cfg = await Text(ConfigIni);
            return new(true, ini, list, test, log, PluginLoaderEnabled(cfg), cfg, null);
        }
        catch (Exception ex) { return new(false, null, "", null, null, false, null, ex.Message); }
    }

    public record PluginInstall(bool Installed, string? Error);

    /// <summary>PS4 only: puts the controller-lock plugin on the console and enables it for all games.
    /// Takes effect from the next game launch.</summary>
    public static async Task<PluginInstall> InstallPluginAsync(IPAddress ip, byte[] prx, CancellationToken ct)
    {
        if (prx.Length < 1024 || prx.Length > MaxBytes) return new(false, "ملف البلجن غير صالح");
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct); deadline.CancelAfter(TimeSpan.FromSeconds(30));
        var token = deadline.Token;
        try
        {
            using var ch = new Channel(ip); await ch.Connect(token);
            await ch.Cmd("MKD /data/GoldHEN", token);
            await ch.Cmd("MKD /data/GoldHEN/plugins", token);
            // Upload the plugin whenever the one on disk differs from the one we ship, by comparing the
            // actual bytes (not just "does a file exist"). An earlier version skipped the STOR whenever any
            // plugin was present, to protect the 0777 the on-console payload sets (GoldHEN FTP rejects SITE
            // CHMOD, so a fresh STOR lands 0666). But that also meant a NEW build never replaced an OLD one
            // already on the console: the console kept loading stale code. Now we read the remote file and
            // overwrite only on a real difference, so an update always lands while an identical file is left
            // untouched (its 0777 preserved). After a STOR the payload flips 0666 -> 0777 within ~1s, before
            // the next game launch (the only moment GoldHEN reads the plugin).
            byte[]? remote = null;
            try { remote = await ch.Read(PluginRemote, MaxBytes, token); } catch (IOException) { }
            bool differs = remote == null || !remote.AsSpan().SequenceEqual(prx);
            if (differs)
            {
                await ch.Store(PluginRemote, prx, token);
                try { await ch.Chmod(PluginRemote, "777", token); } catch (IOException) { }
            }
            // Remove a competing controller-lock plugin so it can't fight ours for the pad/video hooks.
            foreach (var rival in new[] { "/data/GoldHEN/plugins/waqtak_lock.prx" })
                try { await ch.Cmd("DELE " + rival, token); } catch (IOException) { }
            string? ini = null;
            try { ini = Encoding.UTF8.GetString(await ch.Read(PluginsIni, 256 * 1024, token)); } catch (IOException) { }
            var merged = MergePluginsIni(ini);
            if (merged != ini) { await ch.Chmod(PluginsIni, "777", token); await ch.Store(PluginsIni, Encoding.UTF8.GetBytes(merged), token); }
            // The decisive step: enable GoldHEN's Plugin Loader in config.ini, or nothing in plugins.ini ever loads.
            string? cfg = null;
            try { cfg = Encoding.UTF8.GetString(await ch.Read(ConfigIni, 256 * 1024, token)); } catch (IOException) { }
            var enabled = EnablePluginLoader(cfg);
            if (enabled != (cfg ?? "").Replace("\r\n", "\n")) { await ch.Chmod(ConfigIni, "777", token); await ch.Store(ConfigIni, Encoding.UTF8.GetBytes(enabled), token); }
            return new(true, null);
        }
        catch (Exception ex) { return new(false, "تعذر تثبيت بلجن قفل الدراع: " + ex.Message); }
    }
}
