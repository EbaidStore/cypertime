namespace CyberCafe.Api;
public class Booking : ITenantEntity
{
    public int Id { get; set; }
    public int ShopId { get; set; }
    public int? DeviceId { get; set; }
    public string Customer { get; set; } = "";
    public long? StartAt { get; set; }
    public long? EndAt { get; set; }
    public string State { get; set; } = "waiting";
    public long CreatedAt { get; set; }
    public string By { get; set; } = "";
}
