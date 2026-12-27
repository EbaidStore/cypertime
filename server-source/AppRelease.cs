namespace CyberCafe.Api;

/// <summary>
/// App-update manifest storage. Kept in the Settings table under a sentinel ShopId
/// (never used by a real shop) so it is global, not tenant-scoped. Always read/written
/// with IgnoreQueryFilters and an explicit ShopId == Scope.
/// Keys: app.{android|windows}.{ver|build|url|notes|min}
/// </summary>
public static class AppRelease
{
    public const int Scope = 1000000000;
}
