namespace CyberCafe.Api.Services;

/// <summary>
/// Anti-theft pricing by controller count, reported by the console itself (not chosen by staff):
/// 1 pad = single (device hourly rate), 2 pads = double, 3+ pads = multi.
/// Only ever UPGRADES automatically: unplugging a pad never lowers the price of a running session
/// (that would let staff undercharge); lowering stays an audited owner action.
/// A count must stay stable for <see cref="StableFor"/> seconds before it counts, so a pad that
/// blinks while reconnecting does not change the bill.
/// </summary>
public static class PadPricing
{
    public const int StableFor = 10;

    public record Tier(int Rate, string Label);

    public static Tier? TierFor(Device d, int pads)
    {
        if (pads >= 3 && d.MultiRate is int multi && multi > 0) return new(multi, "مالتي");
        if (pads >= 2 && d.DoubleRate is int dbl && dbl > 0) return new(dbl, "زوجي");
        if (pads >= 3 && d.DoubleRate is int dbl2 && dbl2 > 0) return new(dbl2, "زوجي");
        return null;
    }

    /// <summary>Records the latest count; returns the tier to apply now, or null.</summary>
    public static Tier? Observe(Device d, Session? live, int? pads, long now)
    {
        if (pads is not int count || count < 0 || count > 8) return null;
        if (d.Controllers != count) { d.Controllers = count; d.ControllersAt = now; return null; }
        if (live == null || live.State != "running" || d.ControllersAt is not long since || now - since < StableFor) return null;
        var tier = TierFor(d, count);
        return tier != null && tier.Rate > live.Rate ? tier : null;
    }
}
