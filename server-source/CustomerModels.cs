namespace CyberCafe.Api;

public class Customer : ISyncable
{
    public long UpdatedAt { get; set; }
    public int Id { get; set; }
    public int ShopId { get; set; }
    public string Name { get; set; } = "";
    public string? Phone { get; set; }
    public int CreditLimit { get; set; }
    public long Balance { get; set; }
    public long Debt { get; set; }
    public long PrepaidSeconds { get; set; }
    public long Points { get; set; }
}
public class CustomerMove : ITenantEntity
{
    public int Id { get; set; }
    public int ShopId { get; set; }
    public int CustomerId { get; set; }
    public int? InvoiceId { get; set; }
    public int? ShiftId { get; set; }
    public string Kind { get; set; } = "";
    public string? Method { get; set; }
    public long Amount { get; set; }
    public long Seconds { get; set; }
    public long Points { get; set; }
    public string By { get; set; } = "";
    public long At { get; set; }
    public string? RequestId { get; set; }
}
