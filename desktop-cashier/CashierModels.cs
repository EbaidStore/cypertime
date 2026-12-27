using System.Diagnostics;
using System.Text.Json;

namespace CyberCafeCashier;

internal static class J
{
    public static JsonElement Prop(this JsonElement x, string name) => x.ValueKind == JsonValueKind.Object && x.TryGetProperty(name, out var v) ? v : default;
    public static string Str(this JsonElement x, string name, string fallback = "") { var v = x.Prop(name); return v.ValueKind == JsonValueKind.String ? v.GetString() ?? fallback : v.ValueKind is JsonValueKind.Undefined or JsonValueKind.Null ? fallback : v.ToString(); }
    public static int Int(this JsonElement x, string name, int fallback = 0) { var v = x.Prop(name); return v.ValueKind == JsonValueKind.Number && v.TryGetInt32(out var n) ? n : fallback; }
    public static long Long(this JsonElement x, string name, long fallback = 0) { var v = x.Prop(name); return v.ValueKind == JsonValueKind.Number && v.TryGetInt64(out var n) ? n : fallback; }
    public static decimal Dec(this JsonElement x, string name, decimal fallback = 0) { var v = x.Prop(name); return v.ValueKind == JsonValueKind.Number && v.TryGetDecimal(out var n) ? n : fallback; }
    public static bool Bool(this JsonElement x, string name) => x.Prop(name).ValueKind == JsonValueKind.True;
    public static IEnumerable<JsonElement> Array(this JsonElement x) => x.ValueKind == JsonValueKind.Array ? x.EnumerateArray().ToArray() : System.Array.Empty<JsonElement>();
    public static string Money(decimal value) => $"{value:N2} ج.م";
    public static string Clock(long seconds) { seconds = Math.Max(0, seconds); return $"{seconds / 3600:00}:{seconds / 60 % 60:00}:{seconds % 60:00}"; }
    public static string Time(string raw) => DateTimeOffset.TryParse(raw, out var at) ? at.ToLocalTime().ToString("dd/MM/yyyy HH:mm") : raw;
}

internal sealed record ItemRow(int Id, string Name, int Qty, decimal UnitPrice, decimal Total)
{
    public static ItemRow From(JsonElement x) => new(x.Int("id"), x.Str("name"), x.Int("qty"), x.Dec("unitPrice"), x.Dec("total"));
}
internal sealed record MenuOption(int Id, string Name, decimal Price, int Stock)
{
    public string Display => $"{Name} · {J.Money(Price)} · متاح {Stock}";
    public static MenuOption From(JsonElement x) => new(x.Int("id"), x.Str("name"), x.Dec("price"), x.Int("stock"));
}
internal sealed record CustomerOption(int Id, string Name, decimal Balance, decimal Debt, decimal Minutes)
{
    public string Display => $"{Name} | رصيد {Balance:N2} | آجل {Debt:N2} | دقائق {Minutes:0.##}";
    public static CustomerOption From(JsonElement x) => new(x.Int("id"), x.Str("name"), x.Dec("balance"), x.Dec("debt"), x.Dec("prepaidMinutes"));
}
internal sealed record SessionSnapshot(int Id, string State, string Player, int PlannedMinutes, long ServerElapsed, long ServerRemaining, decimal Rate, decimal ItemsTotal, ItemRow[] Items, long ReceivedAt, bool OpenTime = false, string PlayLabel = "عادي", long RateFromElapsed = 0, decimal RateBaseCharge = 0, decimal MergedTimeCharge = 0, long MergedSeconds = 0)
{
    public static SessionSnapshot From(JsonElement x) => new(x.Int("id"), x.Str("state"), x.Str("playerName"), x.Int("plannedMinutes"), x.Long("elapsedSeconds"), x.Long("remainingSeconds"), x.Dec("rate"), x.Dec("itemsTotal"), x.Prop("items").Array().Select(ItemRow.From).ToArray(), Stopwatch.GetTimestamp(), x.Bool("openTime"), x.Str("playLabel", "عادي"), x.Long("rateFromElapsed"), x.Dec("rateBaseCharge"), x.Dec("mergedTimeCharge"), x.Long("mergedSeconds"));
    public long Delta(bool fresh) => State == "running" && fresh ? Math.Max(0, (long)Stopwatch.GetElapsedTime(ReceivedAt).TotalSeconds) : 0;
    public long Remaining(bool fresh) => Math.Max(0, ServerRemaining - Delta(fresh));
    public long Elapsed(bool fresh) => Math.Clamp(ServerElapsed + Delta(fresh), 0, Math.Max(0, PlannedMinutes * 60L));
    public decimal TimeCharge(bool fresh) => RateBaseCharge + Math.Round(Rate * Math.Max(0, Elapsed(fresh) - RateFromElapsed) / 3600m, 2, MidpointRounding.AwayFromZero) + MergedTimeCharge;
    public string DisplayClock(bool fresh) => (OpenTime ? "↑ " : "") + J.Clock(OpenTime ? Elapsed(fresh) : Remaining(fresh));
    public decimal Total(bool fresh) => TimeCharge(fresh) + ItemsTotal;
}
internal sealed record DeviceSnapshot(int Id, string Name, string Type, bool Online, bool IsVirtual, decimal Rate, int DefaultMinutes, string LastError, SessionSnapshot? Session, bool Paired = false, bool HeartbeatFresh = false, string Ip = "", int Port = 34288, string InputLockStatus = "unknown")
{
    public static DeviceSnapshot From(JsonElement x) => new(x.Int("id"), x.Str("name"), TypeName(x.Str("type")), x.Bool("online"), x.Bool("isVirtual"), x.Dec("hourlyRate"), Math.Clamp(x.Int("defaultMinutes", 60), 1, 600), x.Str("lastError"), x.Prop("session").ValueKind == JsonValueKind.Object ? SessionSnapshot.From(x.Prop("session")) : null, x.Bool("paired"), x.Bool("heartbeatFresh"), x.Str("ip"), x.Int("port",34288), x.Str("inputLockStatus","unknown"));
    private static string TypeName(string type) => type.ToLowerInvariant() switch
    { "ps4" => "بلايستيشن 4", "ps5" => "بلايستيشن 5", "pc" => "كمبيوتر", "xbox" => "إكس بوكس", "room" => "غرفة", "billiards" => "بلياردو", "vr" => "VR", _ => type };
    public bool CanReach => IsVirtual || (Online && Paired && HeartbeatFresh);
    public string State(bool fresh) => Session is null ? CanReach ? "متاح" : "غير متصل" : Session.State == "ended" || Session.Remaining(fresh) == 0 ? "انتهى الوقت" : Session.State == "paused" ? "متوقف مؤقتًا" : "شغال";
}
internal static class Pricing
{
    // Uses full minutes only; never silently exceeds the entered budget.
    public static int MinutesForBudget(decimal budget, decimal hourlyRate) => budget <= 0 || hourlyRate <= 0 ? 0 : (int)Math.Min(600m, Math.Floor(Math.Min(budget, 10000000m) * 60m / hourlyRate));
    public static decimal PlannedCost(int minutes, decimal hourlyRate) => Math.Round(minutes * hourlyRate / 60m, 2, MidpointRounding.AwayFromZero);
}
