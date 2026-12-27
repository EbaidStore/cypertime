using CyberCafeCashier;
using System.Diagnostics;
using System.Net;
using System.Text.Json;

int checks = 0;
void Check(bool result, string name) { if (!result) throw new Exception("FAIL: " + name); checks++; Console.WriteLine("PASS: " + name); }
Check(Pricing.MinutesForBudget(50m, 80m) == 37, "budget capped to full minutes");
Check(Pricing.PlannedCost(37, 80m) <= 50m, "budget not exceeded");
Check(Pricing.MinutesForBudget(0.01m, 80m) == 0, "insufficient budget");
Check(Pricing.MinutesForBudget(50000m, 20m) == 600, "server maximum start duration");
Check(Pricing.MinutesForBudget(50m, 0m) == 0, "zero rate rejected");
Check(J.Clock(3661) == "01:01:01", "clock hours minutes seconds");
var snap = new SessionSnapshot(1, "running", "", 60, 600, 3000, 60m, 5m, Array.Empty<ItemRow>(), Stopwatch.GetTimestamp() - Stopwatch.Frequency * 10);
Check(snap.Remaining(true) <= 2990 && snap.Remaining(true) >= 2988, "running countdown advances");
Check(snap.Remaining(false) == 3000, "disconnected displays server snapshot");
Check((snap with { State = "paused" }).Remaining(true) == 3000, "paused countdown frozen");
Check((snap with { State = "ended" }).Total(true) == 15m, "ended bill frozen");
Check((snap with { ServerElapsed = 4000, ServerRemaining = 0 }).TimeCharge(true) == 60m, "time charge cannot exceed planned duration");
var segmented = snap with { State = "paused", Rate = 120m, ServerElapsed = 1800, RateFromElapsed = 900, RateBaseCharge = 15m, MergedTimeCharge = 9m };
Check(segmented.TimeCharge(true) == 54m, "rate segment plus merged charge");
Check((segmented with { OpenTime = true }).DisplayClock(true) == "↑ 00:30:00", "open session count-up clock");
using var doc = JsonDocument.Parse("""{"id":4,"name":"Room 1","type":"ps4","isVirtual":true,"online":false,"hourlyRate":30,"defaultMinutes":60,"session":null}""");
var d = DeviceSnapshot.From(doc.RootElement); Check(d.CanReach && d.Session == null && d.Rate == 30m, "virtual device and rate mapping");
var physical = d with { IsVirtual=false,Online=true,Paired=true,HeartbeatFresh=false };
Check(!physical.CanReach,"HTTP probe alone does not confirm physical connection");
Check((physical with { HeartbeatFresh=true }).CanReach,"actual recent heartbeat plus pairing");
using var handler = new TestHandler(); using var api = new CyberTimeApi("http://localhost:5080", handler);
api.SetToken("test-token"); handler.Body = "{\"id\":1}";
await api.StartSessionAsync(4, 15, "player"); Check(handler.Path == "/api/devices/4/session" && handler.Method == "POST" && handler.Bearer == "test-token", "start route and auth");
using (var body = JsonDocument.Parse(handler.RequestBody!)) Check(body.RootElement.GetProperty("minutes").GetInt32() == 15, "start duration serialized");
await api.SaveLinkAsync(4,"192.168.1.21",34288,"sample-token"); Check(handler.Path=="/api/devices/4/link/config"&&handler.Method=="PUT","link config route");
await api.UploadLinkPayloadAsync(4,new byte[]{127,69,76,70}); using (var body=JsonDocument.Parse(handler.RequestBody!)) Check(body.RootElement.GetProperty("content").GetString()=="f0VMRg==","upload base64 content");
await api.DiagnoseLinkAsync(4); Check(handler.Path=="/api/devices/4/link/diagnose","link diagnostic route");
await api.OpenTimeAsync(4, "test"); using (var body = JsonDocument.Parse(handler.RequestBody!)) Check(body.RootElement.GetProperty("openTime").GetBoolean(), "open time flag");
await api.TransferAsync(1, 4); Check(handler.Path == "/api/sessions/1/transfer", "transfer route");
await api.MergeAsync(1, 2); Check(handler.Path == "/api/sessions/1/merge", "merge route");
await api.ChangeRateAsync(1, 80.5m, "مالتي"); using (var body = JsonDocument.Parse(handler.RequestBody!)) Check(body.RootElement.GetProperty("hourlyRate").GetDecimal() == 80.5m, "rate change serialized");
await api.CloseAsync(1, "deferred", "none", 8); using (var body = JsonDocument.Parse(handler.RequestBody!)) Check(handler.Path == "/api/sessions/1/close" && body.RootElement.GetProperty("customerId").GetInt32() == 8 && body.RootElement.GetProperty("paymentMethod").GetString() == "deferred", "payment and customer payload");
await api.RemoveItemAsync(1, 2); Check(handler.Path == "/api/sessions/1/items/2" && handler.Method == "DELETE", "remove item route");
await api.CloseShiftAsync(9, 30, "note", 3000, new[] { new { id = 1, actual = 2, expected = 3 } }); using (var body = JsonDocument.Parse(handler.RequestBody!)) Check(body.RootElement.GetProperty("expectedCashPiastres").GetInt64() == 3000 && body.RootElement.GetProperty("counts")[0].GetProperty("actual").GetInt32() == 2, "shift reconciliation payload");
handler.Status = HttpStatusCode.Forbidden; handler.Body = "{\"error\":\"forbidden\"}"; try { await api.GetDevicesAsync(); throw new Exception("403 must fail"); } catch (ApiRequestException) { Check(api.Token == "test-token", "403 permission error preserves token"); }
handler.Status = HttpStatusCode.Unauthorized; try { await api.GetDevicesAsync(); throw new Exception("401 must fail"); } catch (ApiRequestException) { Check(api.Token == null, "401 clears token"); }
handler.Status = HttpStatusCode.OK; handler.Body = "<html>not an API</html>"; try { await api.GetDevicesAsync(); throw new Exception("HTML must fail"); } catch (InvalidOperationException) { Check(true, "non-JSON response rejected"); }
Console.WriteLine($"{checks} checks passed");
internal sealed class TestHandler : HttpMessageHandler
{
    public HttpStatusCode Status = HttpStatusCode.OK; public string Body = "{}";
    public string? Path, Method, RequestBody, Bearer;
    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) { Path = request.RequestUri!.AbsolutePath; Method = request.Method.Method; Bearer = request.Headers.Authorization?.Parameter; RequestBody = request.Content == null ? null : await request.Content.ReadAsStringAsync(cancellationToken); return new HttpResponseMessage(Status) { Content = new StringContent(Body) }; }
}
