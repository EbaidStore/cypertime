namespace CyberCafe.Api;

/// Exponential backoff with full jitter, used by the auto-reconnect worker so a console
/// that drops off the LAN is retried quickly at first, then less often, without hammering
/// the network — and with jitter so many devices don't all retry on the same tick.
public static class Backoff
{
    /// Upper bound (seconds) of the delay for a 0-based attempt: base * 2^attempt, capped.
    public static double MaxSeconds(int attempt, double baseSeconds = 2, double capSeconds = 300)
    {
        if (attempt < 0) attempt = 0;
        if (attempt > 30) attempt = 30; // guard against Math.Pow overflow
        return Math.Min(capSeconds, baseSeconds * Math.Pow(2, attempt));
    }

    /// Actual delay to wait before the next retry: uniformly random in [base, MaxSeconds],
    /// i.e. "full jitter" clamped so we never wait less than the base interval.
    public static TimeSpan Delay(int attempt, double baseSeconds = 2, double capSeconds = 300, Random? rnd = null)
    {
        var max = MaxSeconds(attempt, baseSeconds, capSeconds);
        var jittered = (rnd ?? Random.Shared).NextDouble() * max;
        return TimeSpan.FromSeconds(Math.Clamp(jittered, baseSeconds, capSeconds));
    }
}
