namespace CyberCafe.Api;

public record LoginReq(string? Username, string? Password);
public record DeviceReq(string? Name, string? Type, string? Ip, int? Port, string? Token,
    decimal? HourlyRate, int? DefaultMinutes, bool? IsVirtual, bool? Active, string? Notes,
    decimal? DoubleRate = null, decimal? MultiRate = null, int? SortOrder = null);
public record PairReq(string? Ip, int? Port, string? Token);
public record PairFoundReq(string? Name, string? Ip, int? Port, string? Token);
public record StartReq(int? Minutes, string? Mode, string? Scope, string? PlayerName, decimal? Rate, bool? ClearBill, int? BookingId, bool? OpenTime = null, string? PlayLabel = null);
public record ExtendReq(int? Minutes, string? RequestId = null);
public record RestoreReq(string? Backup);
public record ItemReq(int? MenuItemId, int? Qty, string? RequestId = null);
public record CloseReq(string? PaymentMethod, string? PowerAction, int? CustomerId, bool? ConfirmOfflineClose = null,
    int? ExpectedItemsPiastres = null, int? ExpectedDeviceId = null, int? ExpectedRatePiastres = null);
public record MenuReq(string? Name, string? Category, decimal? Price, int? Stock, int? LowStockAt, bool? Active, string? Emoji, string? Image, int? ExpectedStock = null);
public record StockReq(int? Delta, int? Set);
public record LockReq(bool? Locked);
public record UserReq(string? Username, string? Password, string? FullName, string? Role, bool? Active, string[]? Permissions);
public record SettingsReq(int? DefaultMinutes, string? PowerAction, bool? AutoLock, bool? CloseGame, string? ShopName, string? PublicBaseUrl, int? LeaseSeconds);

public record RegisterOwnerReq(string? ShopName, string? OwnerName, string? Username, string? Password, string? Phone, string? Address, int? DeviceCount);
public record RegisterStaffReq(string? Code, string? FullName, string? Username, string? Password);
public record AppReleaseReq(string? Platform, string? Version, int? Build, string? Url, string? Notes, int? MinBuild);
// The local agent (a phone/PC on the shop LAN) reports which consoles it currently sees alive,
// so the cloud dashboard can show them "connected" even though the console only talks locally.
public record AgentReportReq(List<AgentDeviceReport>? Devices);
public record AgentDeviceReport(int Id, bool Online, string? State, int? RemainingSeconds);
