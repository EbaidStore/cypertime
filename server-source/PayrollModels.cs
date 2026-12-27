namespace CyberCafe.Api;
public class PayrollMove : ITenantEntity
{
    public int Id { get; set; }
    public int ShopId { get; set; }
    public int UserId { get; set; }
    public int? ShiftId { get; set; }
    public string Kind { get; set; } = "";
    public string? Method { get; set; }
    public string? Month { get; set; }
    public int Amount { get; set; }
    public string? Note { get; set; }
    public string By { get; set; } = "";
    public long At { get; set; }
    public string RequestId { get; set; } = "";
}
