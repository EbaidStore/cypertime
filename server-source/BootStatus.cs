namespace CyberCafe.Api;

/// Captures whether database initialization succeeded at startup, so the app can still
/// boot (and /api/health can report the reason) instead of crashing with HTTP 500.30.
public static class BootStatus
{
    public static bool DbOk;
    public static string? DbError;
}
