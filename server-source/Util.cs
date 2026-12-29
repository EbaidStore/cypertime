namespace CyberCafe.Api;

public static class Money
{
    public static decimal Egp(long piastres) => piastres / 100m;
    public static int ToPiastres(decimal egp) => (int)Math.Round(egp * 100m, MidpointRounding.AwayFromZero);
    public static string Label(int piastres) => (piastres / 100m).ToString("0.00");
}

public static class Clock
{
    public static long Now => DateTimeOffset.UtcNow.ToUnixTimeSeconds();
    public static string? Iso(long? unix) => unix is long v ? DateTimeOffset.FromUnixTimeSeconds(v).ToString("o") : null;
    public static string Day(DateTimeOffset local) => local.ToString("yyyy-MM-dd");
}

public static class SessionCalc
{
    public const int OpenTimeLimitMinutes = 1440;
    public static void End(Session s, long at)
    {
        at = Math.Max(s.StartedAt, at);
        if (s.PausedAt is long p) s.PausedSeconds += (int)Math.Max(0, at - p);
        s.PausedAt = null;
        s.EndedAt ??= at;
        s.State = "ended";
    }

    public static int? TierRate(Device d, string? label) => label switch
    {
        null or "" or "عادي" or "سينجل" or "سنجل" => d.HourlyRate,
        "زوجي" => d.DoubleRate,
        "مالتي" => d.MultiRate,
        _ => null
    };

    public static long Elapsed(Session s, long now)
    {
        long end = s.EndedAt ?? now;
        long paused = s.PausedSeconds + (s.PausedAt is long p ? Math.Max(0, end - p) : 0);
        return Math.Max(0, end - s.StartedAt - paused);
    }

    public static long Remaining(Session s, long now) => Math.Max(0, s.PlannedMinutes * 60L - Elapsed(s, now));

    public static long OwnBillableSeconds(Session s, long now) => Math.Clamp(Elapsed(s, now), 0, Math.Max(0, s.PlannedMinutes * 60L));
    public static long BillableSeconds(Session s, long now) => OwnBillableSeconds(s, now) + s.MergedSeconds;
    public static int OwnTimeCharge(Session s, long now) => checked(s.RateBaseCharge + (int)Math.Round(s.Rate * (decimal)Math.Max(0, OwnBillableSeconds(s, now) - s.RateFromElapsed) / 3600m, MidpointRounding.AwayFromZero));
    public static int TimeCharge(Session s, long now) => checked(OwnTimeCharge(s, now) + s.MergedTimeCharge);
    public static void ChangeRate(Session s, long now, int rate, string label)
    {
        if (rate == s.Rate) { s.PlayLabel = label; return; }
        s.RateBaseCharge = OwnTimeCharge(s, now);
        s.RateFromElapsed = OwnBillableSeconds(s, now);
        s.Rate = rate; s.PlayLabel = label;
    }

    // Reserve capacity for time charges when adding drinks or merging bills.
    public const long MaxItemPiastres = 1_000_000_000L;
    private static long ItemsLong(Session s) => s.Items.Sum(i => (long)i.UnitPrice * i.Qty);
    public static bool CanAddItems(Session s, int unit, int qty) =>
        unit > 0 && qty > 0 && ItemsLong(s) + (long)unit * qty <= MaxItemPiastres;
    public static bool CanMergeItems(Session a, Session b) => ItemsLong(a) + ItemsLong(b) <= MaxItemPiastres;
    public static int ItemsTotal(Session s) => checked((int)ItemsLong(s));

    public static bool IsOpen(Session s) => s.State is "running" or "paused" or "ended";
}

public static class Alarms
{
    public const string OfflineMidSession = "offline_mid_session";
    public const string LeaseLost = "lease_lost";
    public const string Tamper = "tamper";
}

public static class ShopClock
{
    public static TimeZoneInfo Tz { get; set; } = Resolve();

    private static TimeZoneInfo Resolve()
    {
        foreach (var id in new[] { "Africa/Cairo", "Egypt Standard Time" })
        {
            try { return TimeZoneInfo.FindSystemTimeZoneById(id); } catch { }
        }
        return TimeZoneInfo.Local;
    }

    public static DateTimeOffset Local(long unix) =>
        TimeZoneInfo.ConvertTime(DateTimeOffset.FromUnixTimeSeconds(unix), Tz);

    public static string Day(long unix) => Local(unix).ToString("yyyy-MM-dd");

    public static string DayOf(DateTimeOffset local) => local.ToString("yyyy-MM-dd");

    public static long StartOfDay(string day)
    {
        var parts = day.Split('-');
        var dt = new DateTime(int.Parse(parts[0]), int.Parse(parts[1]), int.Parse(parts[2]), 0, 0, 0, DateTimeKind.Unspecified);
        var offset = Tz.GetUtcOffset(dt);
        return new DateTimeOffset(dt, offset).ToUnixTimeSeconds();
    }
}

public static class Net
{
    public static string LanIp()
    {
        try
        {
            foreach (var ni in System.Net.NetworkInformation.NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus != System.Net.NetworkInformation.OperationalStatus.Up) continue;
                if (ni.NetworkInterfaceType == System.Net.NetworkInformation.NetworkInterfaceType.Loopback) continue;
                // Prefer the adapter that actually reaches the router (has a gateway): that is the shop Wi-Fi/LAN.
                if (ni.GetIPProperties().GatewayAddresses.Count == 0) continue;
                foreach (var ua in ni.GetIPProperties().UnicastAddresses)
                {
                    if (ua.Address.AddressFamily == System.Net.Sockets.AddressFamily.InterNetwork &&
                        !System.Net.IPAddress.IsLoopback(ua.Address))
                        return ua.Address.ToString();
                }
            }
        }
        catch { }
        return "127.0.0.1";
    }
}
