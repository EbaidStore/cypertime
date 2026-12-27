namespace CyberCafe.Api;

/// Lightweight persistent file log for diagnosing problems while the shop is running.
/// Writes timestamped lines to {CYBERCAFE_HOME}/logs/cybertime-YYYYMMDD.log (or next to the
/// exe when no data home is set), rolls daily, keeps the last 14 days. Never throws — a logging
/// failure must never affect serving. This is diagnostics only, not a product feature.
public static class FileLog
{
    static readonly object _lock = new();

    static string Dir()
    {
        var home = Environment.GetEnvironmentVariable("CYBERCAFE_HOME");
        var dir = !string.IsNullOrWhiteSpace(home)
            ? Path.Combine(home, "logs")
            : Path.Combine(AppContext.BaseDirectory, "logs");
        Directory.CreateDirectory(dir);
        return dir;
    }

    public static void Write(string level, string message, Exception? ex = null)
    {
        try
        {
            var line = $"{DateTime.UtcNow:yyyy-MM-dd HH:mm:ss}Z [{level}] {message}"
                       + (ex != null ? $" | {ex.GetType().Name}: {ex.Message}\n{ex.StackTrace}" : "");
            lock (_lock)
            {
                var file = Path.Combine(Dir(), $"cybertime-{DateTime.UtcNow:yyyyMMdd}.log");
                File.AppendAllText(file, line + "\n");
                // keep only the last 14 daily logs
                try
                {
                    foreach (var f in Directory.GetFiles(Dir(), "cybertime-*.log")
                                 .OrderByDescending(x => x).Skip(14))
                        File.Delete(f);
                }
                catch { /* best effort */ }
            }
        }
        catch { /* logging must never throw */ }
    }

    public static void Error(string message, Exception? ex = null) => Write("ERROR", message, ex);
    public static void Warn(string message) => Write("WARN", message);
    public static void Info(string message) => Write("INFO", message);
}
