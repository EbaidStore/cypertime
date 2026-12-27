namespace CyberCafe.Api;

public class CafePass : ITenantEntity
{
    public int Id { get; set; }
    public int ShopId { get; set; }
    public int SessionId { get; set; }
    public string Hash { get; set; } = "";
    public long ExpiresAt { get; set; }
}
public class CafeOrder : ITenantEntity
{
    public int Id { get; set; }
    public int ShopId { get; set; }
    public int SessionId { get; set; }
    public int MenuItemId { get; set; }
    public string Name { get; set; } = "";
    public int Price { get; set; }
    public int Qty { get; set; }
    public string State { get; set; } = "pending";
    public long At { get; set; }
    public string? By { get; set; }
    public string RequestId { get; set; } = "";
}

public class WifiVoucher : ITenantEntity
{
    public int Id { get; set; }
    public int ShopId { get; set; }
    public string ProtectedCode { get; set; } = "";
    public int? InvoiceId { get; set; }
    public long AddedAt { get; set; }
    public long? IssuedAt { get; set; }
    public string? IssuedBy { get; set; }
}
