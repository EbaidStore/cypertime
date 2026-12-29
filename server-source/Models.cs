namespace CyberCafe.Api;

public interface ITenantEntity { int ShopId { get; set; } }
// Entities that sync offline↔cloud carry UpdatedAt (epoch seconds), auto-stamped on every save,
// so a client can pull just the rows that changed since its last sync.
public interface ISyncable : ITenantEntity { long UpdatedAt { get; set; } }

public class Shop
{
    public int Id { get; set; }
    public string Name { get; set; } = "";
    public string OwnerName { get; set; } = "";
    public string? Phone { get; set; }
    public string Plan { get; set; } = "trial";       // trial | basic | pro
    public string Billing { get; set; } = "monthly";  // monthly | yearly
    public string Status { get; set; } = "active";    // active | suspended | archived
    public long ExpiresAt { get; set; }
    public long CreatedAt { get; set; }
    public long? ArchivedAt { get; set; }
    public string? Notes { get; set; }
    public string LicenseKey { get; set; } = "";
    public int DeviceLimit { get; set; } = 10;
    public string? MachineId { get; set; }     // computer this shop's license is bound to (cloud side)
    public long? MachineBoundAt { get; set; }
    public string? TrialMachineId { get; set; }
}

public class User : ITenantEntity
{
    public int Id { get; set; }
    public int ShopId { get; set; }
    public string Username { get; set; } = "";
    public string FullName { get; set; } = "";
    public string PasswordHash { get; set; } = "";
    public string Role { get; set; } = "cashier"; // owner | cashier | platform
    public string Permissions { get; set; } = ""; // comma list, owner has everything
    public bool Active { get; set; } = true;
    public long CreatedAt { get; set; }
}

public class Device : ISyncable
{
    public long UpdatedAt { get; set; }
    public int Id { get; set; }
    public int ShopId { get; set; }
    public string Name { get; set; } = "";
    public string Type { get; set; } = "ps4"; // ps4 | ps5 | pc
    public string? Ip { get; set; }
    public int? Port { get; set; }
    public string? Token { get; set; }
    public string? TokenHint { get; set; }
    public bool IsVirtual { get; set; }
    public int HourlyRate { get; set; } // piastres per hour
    public int DefaultMinutes { get; set; } = 60;
    public bool Active { get; set; } = true;
    public int SortOrder { get; set; }
    public string? Notes { get; set; }
    public long? LastSeenAt { get; set; }
    public string? RelayKey { get; set; }
    public long? RelaySeenAt { get; set; }
    public string? RelayWriterId { get; set; }
    public long? RelayWriterUntil { get; set; }
    public long? LastHeartbeatAt { get; set; } // Actual inbound callback, never a synthetic probe
    public bool Online { get; set; }
    public string ConsoleState { get; set; } = "idle";
    public string? LastError { get; set; }
    public long? PairedAt { get; set; }
    /// <summary>False after the operator cuts the payload's heartbeats. Pairing data stays intact.</summary>
    public bool HeartbeatsEnabled { get; set; } = true;
    public bool AutoLock { get; set; } = true;
    public int PadLocked { get; set; } // 0 free, 1 locked
    public string? InputLockState { get; set; } // independently reported: locked/unlocked/lab-*/unarmed/unknown
    public long? InputLockReportedAt { get; set; }
    public int? Controllers { get; set; }   // pads the console reports as in use (from the game-side plugin)
    public long? ControllersAt { get; set; } // when that count was first seen (debounce)
    public int? DoubleRate { get; set; }     // piastres/hour for 2 pads; null = no automatic upgrade
    public int? MultiRate { get; set; }      // piastres/hour for 3+ pads
}

public class Session : ISyncable
{
    public long UpdatedAt { get; set; }
    public int Id { get; set; }
    public int ShopId { get; set; }
    public int DeviceId { get; set; }
    public Device? Device { get; set; }
    public string? PlayerName { get; set; }
    public long StartedAt { get; set; }
    public int PlannedMinutes { get; set; }
    public int Rate { get; set; } // piastres per hour, snapshot
    public bool OpenTime { get; set; } // manual sessions only; safety limit is 24h
    public string PlayLabel { get; set; } = "عادي";
    public long RateFromElapsed { get; set; }
    public int RateBaseCharge { get; set; }
    public int MergedTimeCharge { get; set; }
    public long MergedSeconds { get; set; }
    public int? MergedIntoSessionId { get; set; }
    public string Mode { get; set; } = "session";
    public string Scope { get; set; } = "session";
    public long? PausedAt { get; set; }
    public int PausedSeconds { get; set; }
    public long? EndedAt { get; set; }
    public string State { get; set; } = "running"; // running | paused | ended | closed
    public int? InvoiceId { get; set; }
    public string OpenedBy { get; set; } = "";
    public List<SessionItem> Items { get; set; } = new();
}

public class SessionItem
{
    public int Id { get; set; }
    public int SessionId { get; set; }
    public int MenuItemId { get; set; }
    public string Name { get; set; } = "";
    public int UnitPrice { get; set; }
    public int Qty { get; set; }
    public long AddedAt { get; set; }
    public string AddedBy { get; set; } = "";
}

public class MenuItem : ISyncable
{
    public long UpdatedAt { get; set; }
    public int Id { get; set; }
    public int ShopId { get; set; }
    public string Name { get; set; } = "";
    public string Category { get; set; } = "drinks";
    public int Price { get; set; }
    public int Stock { get; set; }
    public int LowStockAt { get; set; } = 5;
    public bool Active { get; set; } = true;
    public string Emoji { get; set; } = "🥤";
    public string? Image { get; set; }
    public int SortOrder { get; set; }
}

public class Invoice : ISyncable
{
    public long UpdatedAt { get; set; }
    public int Id { get; set; }
    public int ShopId { get; set; }
    public string Number { get; set; } = "";
    public int? ShiftId { get; set; }
    public int? CustomerId { get; set; }
    public int DeferredPaid { get; set; }
    public long PrepaidSeconds { get; set; }
    public int? SessionId { get; set; }
    public int DeviceId { get; set; }
    public string DeviceName { get; set; } = "";
    public long IssuedAt { get; set; }
    public string Day { get; set; } = ""; // yyyy-MM-dd local
    public int Seconds { get; set; }
    public int TimeAmount { get; set; }
    public int ItemsAmount { get; set; }
    public int Total { get; set; }
    public string PaymentMethod { get; set; } = "cash";
    public string CashierName { get; set; } = "";
    public string? PlayerName { get; set; }
    public List<InvoiceLine> Lines { get; set; } = new();
}

public class InvoiceLine
{
    public int Id { get; set; }
    public int InvoiceId { get; set; }
    public string Description { get; set; } = "";
    public int Qty { get; set; }
    public int UnitPrice { get; set; }
    public int Total { get; set; }
}

public class Alarm : ITenantEntity
{
    public int Id { get; set; }
    public int ShopId { get; set; }
    public int? DeviceId { get; set; }
    public string DeviceName { get; set; } = "";
    public string Type { get; set; } = ""; // offline_mid_session | lease_lost | tamper
    public string Message { get; set; } = "";
    public long CreatedAt { get; set; }
    public long? ResolvedAt { get; set; }
    public bool Acked { get; set; }
}

public class ConsoleEvent : ITenantEntity
{
    public int Id { get; set; }
    public int ShopId { get; set; }
    public int DeviceId { get; set; }
    public string Type { get; set; } = "";
    public string? Detail { get; set; }
    public long At { get; set; }
}

public class AuthToken
{
    public int Id { get; set; }
    public string Token { get; set; } = "";
    public int UserId { get; set; }
    public long ExpiresAt { get; set; }
    public long CreatedAt { get; set; }
    public string? Label { get; set; }   // which phone/PC signed in
}

public class Setting : ISyncable
{
    public long UpdatedAt { get; set; }
    public int ShopId { get; set; }
    public string Key { get; set; } = "";
    public string Value { get; set; } = "";
}

/// <summary>One activation code = one shop + one subscription period. Platform scope.</summary>
public class ActivationCode
{
    public int Id { get; set; }
    public string Code { get; set; } = "";
    public int ShopId { get; set; }
    public string Plan { get; set; } = "monthly";   // billing period: monthly | yearly
    public string Tier { get; set; } = "basic";     // trial | basic | pro
    public int Days { get; set; }
    public int Price { get; set; }                  // piastres charged for the code
    public long CreatedAt { get; set; }
    public long? ValidUntil { get; set; }           // code stops working after this
    public long? UsedAt { get; set; }
    public string? UsedMachineId { get; set; }
    public long? RevokedAt { get; set; }
    public string? Note { get; set; }
}

/// <summary>What the platform owner actually sold: a new shop, a renewal, or a code. Platform scope.</summary>
public class SubscriptionPayment
{
    public int Id { get; set; }
    public int ShopId { get; set; }
    public string Kind { get; set; } = "renewal";   // new | renewal | code | correction
    public int Amount { get; set; }                 // piastres
    public string Tier { get; set; } = "basic";
    public string Billing { get; set; } = "monthly";
    public int Days { get; set; }
    public int? CodeId { get; set; }
    public string? Note { get; set; }
    public long CreatedAt { get; set; }
    public string CreatedBy { get; set; } = "";
    public long? RefundedAt { get; set; }
}

public class SimConsole
{
    public Guid Id { get; set; }
    public int ShopId { get; set; }
    public string Name { get; set; } = "";
    public string CredentialHash { get; set; } = "";
    public bool Revoked { get; set; }
}

public class SimCommand
{
    public Guid Id { get; set; }
    public Guid ConsoleId { get; set; }
    public int ShopId { get; set; }
    public string Kind { get; set; } = "";
    public int? Minutes { get; set; }
    public string State { get; set; } = "pending";
    public long CreatedAt { get; set; }
    public long ExpiresAt { get; set; }
}

// ---------- stock depth: suppliers, purchases, returns, stocktakes ----------

public class Supplier : ITenantEntity
{
    public int Id { get; set; }
    public int ShopId { get; set; }
    public string Name { get; set; } = "";
    public string? Phone { get; set; }
    public string? Notes { get; set; }
    public bool Active { get; set; } = true;
    public long CreatedAt { get; set; }
}

public class Purchase : ITenantEntity
{
    public int Id { get; set; }
    public int ShopId { get; set; }
    public int? SupplierId { get; set; }
    public string SupplierName { get; set; } = "";
    public string? InvoiceNo { get; set; }
    public int Total { get; set; }
    public int Paid { get; set; }
    public string? Note { get; set; }
    public long CreatedAt { get; set; }
    public string CreatedBy { get; set; } = "";
    public List<PurchaseLine> Lines { get; set; } = new();
}

public class PurchaseLine
{
    public int Id { get; set; }
    public int PurchaseId { get; set; }
    public int MenuItemId { get; set; }
    public string Name { get; set; } = "";
    public int Qty { get; set; }
    public int UnitCost { get; set; }   // piastres
    public int Total { get; set; }
}

public class StockTake : ITenantEntity
{
    public int Id { get; set; }
    public int ShopId { get; set; }
    public string? Note { get; set; }
    public long CreatedAt { get; set; }
    public string CreatedBy { get; set; } = "";
    public List<StockTakeLine> Lines { get; set; } = new();
}

public class StockTakeLine
{
    public int Id { get; set; }
    public int StockTakeId { get; set; }
    public int MenuItemId { get; set; }
    public string Name { get; set; } = "";
    public int SystemQty { get; set; }
    public int CountedQty { get; set; }
}

/// <summary>Every change to a menu item's stock, in order. Positive = in, negative = out.</summary>
public class StockMove : ISyncable
{
    public long UpdatedAt { get; set; }
    public int Id { get; set; }
    public int ShopId { get; set; }
    public int MenuItemId { get; set; }
    public string ItemName { get; set; } = "";
    public string Kind { get; set; } = "adjust"; // purchase | sale | return | stocktake | adjust
    public int Qty { get; set; }
    public int UnitCost { get; set; }
    public int UnitPrice { get; set; }  // sale price snapshot, when the move is a sale
    public string? Note { get; set; }
    public int? RefId { get; set; }
    public long CreatedAt { get; set; }
    public string CreatedBy { get; set; } = "";
}
