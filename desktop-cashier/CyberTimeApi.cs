using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;

namespace CyberCafeCashier;

internal sealed class ApiRequestException : InvalidOperationException
{
    public HttpStatusCode StatusCode { get; }
    public bool IsAuthenticationFailure => StatusCode == HttpStatusCode.Unauthorized;

    public ApiRequestException(HttpStatusCode statusCode, string message) : base(message)
    {
        StatusCode = statusCode;
    }
}

internal sealed class CyberTimeApi : IDisposable
{
    private readonly HttpClient _http;
    public string BaseAddress { get; }
    public string? Token { get; private set; }

    public CyberTimeApi(string baseAddress, HttpMessageHandler? handler = null)
    {
        BaseAddress = baseAddress.TrimEnd('/');
        _http = new HttpClient(handler ?? new HttpClientHandler { AllowAutoRedirect = false }) { Timeout = TimeSpan.FromSeconds(60) };
    }

    public void SetToken(string? token)
    {
        Token = string.IsNullOrWhiteSpace(token) ? null : token;
        _http.DefaultRequestHeaders.Authorization = string.IsNullOrWhiteSpace(Token)
            ? null : new AuthenticationHeaderValue("Bearer", Token);
    }

    public Task<JsonElement> LoginAsync(string username, string password, CancellationToken ct = default)
        => SendAsync(HttpMethod.Post, "/api/auth/login", new { username, password }, ct, clearTokenOnAuthFailure: false);
    public Task<JsonElement> LogoutAsync(CancellationToken ct = default)
        => SendAsync(HttpMethod.Post, "/api/auth/logout", null, ct, clearTokenOnAuthFailure: false);
    public Task<JsonElement> GetDevicesAsync(CancellationToken ct = default) => SendAsync(HttpMethod.Get, "/api/devices", null, ct);
    public Task<JsonElement> GetSessionAsync(int id, CancellationToken ct = default) => SendAsync(HttpMethod.Get, $"/api/sessions/{id}", null, ct);
    public Task<JsonElement> GetDeviceAsync(int id, CancellationToken ct = default) => SendAsync(HttpMethod.Get, $"/api/devices/{id}", null, ct);
    public Task<JsonElement> UpdateDeviceAsync(int id, object body, CancellationToken ct = default) => SendAsync(HttpMethod.Put, $"/api/devices/{id}", body, ct);
    public Task<JsonElement> ProbeDeviceAsync(int id, CancellationToken ct = default) => SendAsync(HttpMethod.Post, $"/api/devices/{id}/probe", new { }, ct);
    public Task<JsonElement> LockDeviceAsync(int id, bool locked, CancellationToken ct = default) => SendAsync(HttpMethod.Post, $"/api/devices/{id}/lock", new { locked }, ct);
    public Task<JsonElement> DisconnectDeviceAsync(int id, CancellationToken ct = default) => SendAsync(HttpMethod.Post, $"/api/devices/{id}/disconnect", new { }, ct);
    public Task<JsonElement> ReconnectDeviceAsync(int id, CancellationToken ct = default) => SendAsync(HttpMethod.Post, $"/api/devices/{id}/reconnect", new { }, ct);
    public Task<JsonElement> ScanDevicesAsync(CancellationToken ct = default) => SendAsync(HttpMethod.Post, "/api/discovery/scan", new { }, ct);
    public Task<JsonElement> FirstLinkScanAsync() => WriteAsync("/api/discovery/first-link-scan", new {});
    public Task<JsonElement> CheckLinkHealthAsync(int id) => WriteAsync($"/api/devices/{id}/link/health", new {});
    public Task<JsonElement> GetDiscoveryAsync(CancellationToken ct = default) => SendAsync(HttpMethod.Get, "/api/discovery", null, ct);
    public Task<JsonElement> CreateDeviceAsync(object body) => WriteAsync("/api/devices", body);
    public Task<JsonElement> SaveLinkAsync(int id, string ip, int port, string? token) => EditAsync($"/api/devices/{id}/link/config", new { ip, port, token });
    public Task<JsonElement> DiagnoseLinkAsync(int id) => WriteAsync($"/api/devices/{id}/link/diagnose", new {});
    public Task<JsonElement> UploadLinkPayloadAsync(int id, byte[] content) => WriteAsync($"/api/devices/{id}/link/upload", new { content });
    public Task<JsonElement> PairLinkAsync(int id) => WriteAsync($"/api/devices/{id}/link/pair", new {});
    public Task<JsonElement> ResetLinkAsync(int id) => WriteAsync($"/api/devices/{id}/link/reset", new {});
    public Task<JsonElement> GetMenuAsync(CancellationToken ct = default) => SendAsync(HttpMethod.Get, "/api/menu", null, ct);
    public Task<JsonElement> CreateMenuItemAsync(object body, CancellationToken ct = default) => SendAsync(HttpMethod.Post, "/api/menu", body, ct);
    public Task<JsonElement> UpdateMenuItemAsync(int id, object body, CancellationToken ct = default) => SendAsync(HttpMethod.Put, $"/api/menu/{id}", body, ct);
    public Task<JsonElement> ChangeStockAsync(int id, int delta, CancellationToken ct = default) => SendAsync(HttpMethod.Post, $"/api/menu/{id}/stock", new { delta }, ct);
    public Task<JsonElement> DeleteMenuItemAsync(int id, CancellationToken ct = default) => SendAsync(HttpMethod.Delete, $"/api/menu/{id}", null, ct);
    public Task<JsonElement> GetShiftsAsync(CancellationToken ct = default) => SendAsync(HttpMethod.Get, "/api/shifts", null, ct);
    public Task<JsonElement> OpenShiftAsync(decimal openingCash, CancellationToken ct = default)
        => SendAsync(HttpMethod.Post, "/api/shifts/open", new { openingCash }, ct);
    public Task<JsonElement> GetShiftAsync(int id, CancellationToken ct = default)
        => SendAsync(HttpMethod.Get, $"/api/shifts/{id}", null, ct);
    public Task<JsonElement> CloseShiftAsync(int id, decimal actualCash, string? note, long expectedCashPiastres, object counts, CancellationToken ct = default)
        => SendAsync(HttpMethod.Post, $"/api/shifts/{id}/close", new { actualCash, note, expectedCashPiastres, counts }, ct);
    public Task<JsonElement> AddExpenseAsync(int id, decimal amount, string description, CancellationToken ct = default)
        => SendAsync(HttpMethod.Post, $"/api/shifts/{id}/expenses", new { amount, description }, ct);
    public Task<JsonElement> GetInvoicesAsync(int limit = 100, CancellationToken ct = default)
        => SendAsync(HttpMethod.Get, $"/api/invoices?limit={Math.Clamp(limit, 1, 500)}", null, ct);
    public Task<JsonElement> GetInvoicesForDayAsync(string day, CancellationToken ct = default) => SendAsync(HttpMethod.Get, $"/api/invoices?day={Uri.EscapeDataString(day)}", null, ct);
    public Task<JsonElement> GetRevenueAsync(int days, CancellationToken ct = default) => SendAsync(HttpMethod.Get, $"/api/reports/revenue?days={Math.Clamp(days, 1, 365)}", null, ct);
    public Task<JsonElement> GetSummaryAsync(CancellationToken ct = default) => SendAsync(HttpMethod.Get, "/api/reports/summary", null, ct);
    public Task<JsonElement> ResolveAlarmAsync(int id, CancellationToken ct = default) => SendAsync(HttpMethod.Post, $"/api/alarms/{id}/resolve", new { }, ct);
    public Task<JsonElement> GetSettingsAsync(CancellationToken ct = default) => SendAsync(HttpMethod.Get, "/api/settings", null, ct);
    public Task<JsonElement> SaveSettingsAsync(object body, CancellationToken ct = default) => SendAsync(HttpMethod.Put, "/api/settings", body, ct);
    public Task<JsonElement> GetCustomersAsync(string? query = null, CancellationToken ct = default) => SendAsync(HttpMethod.Get, "/api/customers" + (string.IsNullOrWhiteSpace(query) ? "" : "?q=" + Uri.EscapeDataString(query)), null, ct);
    public Task<JsonElement> GetOperationsAsync(int days, CancellationToken ct = default) => SendAsync(HttpMethod.Get, $"/api/reports/operations?days={Math.Clamp(days, 1, 365)}", null, ct);
    public Task<JsonElement> GetWifiVouchersAsync(CancellationToken ct = default) => SendAsync(HttpMethod.Get, "/api/wifi-vouchers", null, ct);
    public Task<JsonElement> ImportWifiVouchersAsync(IEnumerable<string> codes, CancellationToken ct = default) => SendAsync(HttpMethod.Post, "/api/wifi-vouchers/import", new { codes }, ct);
    public Task<JsonElement> GetCafeOrdersAsync(CancellationToken ct = default) => SendAsync(HttpMethod.Get, "/api/cafe/orders", null, ct);
    public Task<JsonElement> DecideCafeOrderAsync(int id, bool accept, CancellationToken ct = default) => SendAsync(HttpMethod.Post, $"/api/cafe/orders/{id}/decision", new { accept }, ct);
    public Task<JsonElement> StartSessionAsync(int deviceId, int minutes, string? playerName, CancellationToken ct = default)
        => SendAsync(HttpMethod.Post, $"/api/devices/{deviceId}/session", new { minutes, playerName, mode = "session", scope = "session", clearBill = true }, ct);
    public Task<JsonElement> OpenTimeAsync(int deviceId, string? playerName) => WriteAsync($"/api/devices/{deviceId}/session", new { openTime = true, playerName, mode = "session", scope = "session", clearBill = true });
    public Task<JsonElement> TransferAsync(int id, int targetDeviceId) => WriteAsync($"/api/sessions/{id}/transfer", new { targetDeviceId });
    public Task<JsonElement> MergeAsync(int id, int targetSessionId) => WriteAsync($"/api/sessions/{id}/merge", new { targetSessionId });
    public Task<JsonElement> ChangeRateAsync(int id, decimal hourlyRate, string playLabel) => WriteAsync($"/api/sessions/{id}/rate", new { hourlyRate, playLabel });
    internal Task<JsonElement> ReadAsync(string path) => SendAsync(HttpMethod.Get, path, null, default);
    internal Task<JsonElement> WriteAsync(string path, object body) => SendAsync(HttpMethod.Post, path, body, default);
    internal Task<JsonElement> EditAsync(string path, object body) => SendAsync(HttpMethod.Put, path, body, default);
    public Task<JsonElement> ExtendAsync(int sessionId, int minutes, CancellationToken ct = default)
        => SendAsync(HttpMethod.Post, $"/api/sessions/{sessionId}/extend", new { minutes }, ct);
    public Task<JsonElement> PauseAsync(int sessionId, CancellationToken ct = default)
        => SendAsync(HttpMethod.Post, $"/api/sessions/{sessionId}/pause", null, ct);
    public Task<JsonElement> ResumeAsync(int sessionId, CancellationToken ct = default)
        => SendAsync(HttpMethod.Post, $"/api/sessions/{sessionId}/resume", null, ct);
    public Task<JsonElement> AddItemAsync(int sessionId, int menuItemId, int qty, CancellationToken ct = default)
        => SendAsync(HttpMethod.Post, $"/api/sessions/{sessionId}/items", new { menuItemId, qty }, ct);
    public Task<JsonElement> RemoveItemAsync(int sessionId, int itemId, CancellationToken ct = default)
        => SendAsync(HttpMethod.Delete, $"/api/sessions/{sessionId}/items/{itemId}", null, ct);
    public Task<JsonElement> CloseAsync(int sessionId, string paymentMethod, string powerAction, int? customerId, CancellationToken ct = default)
        => SendAsync(HttpMethod.Post, $"/api/sessions/{sessionId}/close", new { paymentMethod, powerAction, customerId }, ct);
    public Task<JsonElement> GetInvoiceAsync(int invoiceId, CancellationToken ct = default)
        => SendAsync(HttpMethod.Get, $"/api/invoices/{invoiceId}", null, ct);

    private async Task<JsonElement> SendAsync(HttpMethod method, string path, object? body, CancellationToken ct, bool clearTokenOnAuthFailure = true)
    {
        using var request = new HttpRequestMessage(method, BaseAddress + path);
        if (body != null)
            request.Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json");

        using var response = await _http.SendAsync(request, HttpCompletionOption.ResponseContentRead, ct);
        var text = await response.Content.ReadAsStringAsync(ct);
        using var document = Parse(text);

        if (!response.IsSuccessStatusCode)
        {
            var message = document?.RootElement.ValueKind == JsonValueKind.Object && document.RootElement.TryGetProperty("error", out var error) && error.ValueKind == JsonValueKind.String ? error.GetString() : null;
            if (response.StatusCode == HttpStatusCode.Unauthorized && clearTokenOnAuthFailure)
                SetToken(null);
            var fallback = response.StatusCode == HttpStatusCode.Unauthorized
                ? "انتهت جلسة الدخول أو لم تعد صالحة. سجّل الدخول مرة أخرى."
                : response.StatusCode == HttpStatusCode.Forbidden ? "العملية غير مسموحة للحساب الحالي." : $"الخادم رفض الطلب ({(int)response.StatusCode})";
            throw new ApiRequestException(response.StatusCode, message ?? fallback);
        }

        return document?.RootElement.Clone() ?? throw new InvalidOperationException("رد السيرفر غير صالح. تحقق من عنوانه قبل تكرار العملية.");
    }

    private static JsonDocument? Parse(string text)
    {
        try { return JsonDocument.Parse(string.IsNullOrWhiteSpace(text) ? "{}" : text); }
        catch (JsonException) { return null; }
    }
    public void Dispose() => _http.Dispose();
}
