namespace CyberCafe.Api;

public class Shift : ISyncable
{
    public long UpdatedAt { get; set; }
    public int Id { get; set; }
    public int ShopId { get; set; }
    public int CashierId { get; set; }
    public string Cashier { get; set; } = "";
    public long OpenedAt { get; set; }
    public long? ClosedAt { get; set; }
    public string? ClosedBy { get; set; }
    public int OpeningCash { get; set; }
    public int? ActualCash { get; set; }
    public long? ExpectedCash { get; set; }
    public long? CashSales { get; set; }
    public long? OtherSales { get; set; }
    public long? ExpenseTotal { get; set; }
    public string? CloseNote { get; set; }
}

public class ShiftExpense : ITenantEntity
{
    public int Id { get; set; }
    public int ShopId { get; set; }
    public int ShiftId { get; set; }
    public int Amount { get; set; }
    public string Description { get; set; } = "";
    public long At { get; set; }
    public string By { get; set; } = "";
}

public class CountItem : ITenantEntity
{
    public int Id { get; set; }
    public int ShopId { get; set; }
    public string Name { get; set; } = "";
    public string Kind { get; set; } = "other";
    public int? MenuItemId { get; set; }
    public int Expected { get; set; }
    public bool Active { get; set; } = true;
}

public class ShiftCount : ITenantEntity
{
    public int Id { get; set; }
    public int ShopId { get; set; }
    public int ShiftId { get; set; }
    public string Name { get; set; } = "";
    public string Kind { get; set; } = "other";
    public int Expected { get; set; }
    public int Actual { get; set; }
}
