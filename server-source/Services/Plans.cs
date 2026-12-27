namespace CyberCafe.Api.Services;

/// <summary>
/// What the platform sells. A plan is a device limit plus a billing period, and the
/// device limit is enforced on the server when a shop adds a console.
/// Prices are in piastres (EGP * 100) and are only the console's default: the owner
/// can charge whatever he agrees with the shop on each sale.
/// </summary>
public record PlanDef(string Id, string Name, string Tagline, int DeviceLimit, string[] Features, int Monthly, int Yearly);

public static class Plans
{
    public static readonly PlanDef[] All =
    {
        new("trial", "تجربة", "14 يوم يجرب فيها كل حاجة", 4,
            new[] { "4 أجهزة", "جلسات ومشروبات وفواتير", "مفيش تجديد تلقائي" }, 0, 0),
        new("basic", "أساسي", "للمحلات الصغيرة", 10,
            new[] { "10 أجهزة", "جلسات ومشروبات وفواتير", "تقارير الإيراد والإنذارات" }, 30000, 300000),
        new("pro", "برو", "للمحلات الكبيرة", 30,
            new[] { "30 جهاز", "كل حاجة في الأساسي", "أكواد انضمام ودعم أسرع" }, 60000, 600000)
    };

    public static PlanDef? Find(string? id)
    {
        var key = (id ?? "").Trim().ToLowerInvariant();
        if (key == "monthly" || key == "yearly") return null;
        return All.FirstOrDefault(p => p.Id == key);
    }

    public static string TierOr(string? id, string fallback) => Find(id)?.Id ?? fallback;

    public static string BillingOr(string? billing, string fallback) =>
        billing is "monthly" or "yearly" ? billing : fallback;

    public static int DeviceLimitFor(string? tier) => Find(tier)?.DeviceLimit ?? 10;

    public static int DaysFor(string? billing) => billing == "yearly" ? 365 : 30;

    /// <summary>Suggested price for a tier + period. 0 when the owner should just type it.</summary>
    public static int PriceFor(string? tier, string? billing)
    {
        var plan = Find(tier);
        if (plan == null) return 0;
        return billing == "yearly" ? plan.Yearly : plan.Monthly;
    }

    public static object Dto(PlanDef p) => new
    {
        id = p.Id,
        name = p.Name,
        tagline = p.Tagline,
        deviceLimit = p.DeviceLimit,
        features = p.Features,
        monthly = Money.Egp(p.Monthly),
        yearly = Money.Egp(p.Yearly)
    };
}
