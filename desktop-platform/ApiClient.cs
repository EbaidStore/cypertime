using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;

namespace CyberCafePlatform;

internal sealed class ApiClient : IDisposable
{
    private readonly HttpClient _http = new();
    private string? _token;

    public ApiClient(string server)
    {
        _http.BaseAddress = new Uri(server.TrimEnd('/') + "/", UriKind.Absolute);
        _http.Timeout = TimeSpan.FromSeconds(20);
    }

    public async Task<JsonElement> LoginAsync(string username, string password, CancellationToken cancellationToken = default)
    {
        using var response = await SendAsync(HttpMethod.Post, "api/auth/login", new { username, password }, false, cancellationToken);
        var json = await ReadJsonAsync(response, cancellationToken);
        var token = json.TryGetProperty("token", out var tokenElement) ? tokenElement.GetString() : null;
        if (string.IsNullOrWhiteSpace(token)) throw new ApiException("لم يصل توكن تسجيل الدخول من السيرفر.");
        _token = token;
        return json;
    }

    public Task<JsonElement> GetDevicesAsync(CancellationToken cancellationToken = default) => GetJsonAsync("api/devices", cancellationToken);

    public Task<JsonElement> AddDeviceAsync(string name, string type, CancellationToken cancellationToken = default)
        => PostJsonAsync("api/devices", new { name, type }, cancellationToken);

    public Task<JsonElement> DeleteDeviceAsync(int deviceId, CancellationToken cancellationToken = default)
        => SendJsonAsync(HttpMethod.Delete, $"api/devices/{deviceId}", null, cancellationToken);

    public Task<JsonElement> GetInvoicesAsync(int limit = 20, CancellationToken cancellationToken = default)
        => GetJsonAsync($"api/invoices?limit={Math.Clamp(limit, 1, 500)}", cancellationToken);

    public Task<JsonElement> GetAlarmsAsync(bool open = false, int limit = 50, CancellationToken cancellationToken = default)
        => GetJsonAsync($"api/alarms?open={open.ToString().ToLowerInvariant()}&limit={Math.Clamp(limit, 1, 200)}", cancellationToken);

    public Task<JsonElement> GetPlatformSummaryAsync(CancellationToken cancellationToken = default)
        => GetJsonAsync("api/platform/summary", cancellationToken);

    public Task<JsonElement> GetPlatformShopsAsync(CancellationToken cancellationToken = default)
        => GetJsonAsync("api/platform/shops", cancellationToken);

    public Task<JsonElement> GetPlatformPlansAsync(CancellationToken cancellationToken = default)
        => GetJsonAsync("api/platform/plans", cancellationToken);

    public Task<JsonElement> GetPlatformPaymentsAsync(string? month = null, CancellationToken cancellationToken = default)
        => GetJsonAsync($"api/platform/payments{(string.IsNullOrWhiteSpace(month) ? "" : "?month=" + Uri.EscapeDataString(month))}", cancellationToken);

    public Task<JsonElement> GetPlatformCodesAsync(string? state = null, string? query = null, int? shopId = null, CancellationToken cancellationToken = default)
    {
        var parts = new List<string>();
        if (!string.IsNullOrWhiteSpace(state)) parts.Add("state=" + Uri.EscapeDataString(state));
        if (!string.IsNullOrWhiteSpace(query)) parts.Add("q=" + Uri.EscapeDataString(query));
        if (shopId.HasValue) parts.Add("shopId=" + shopId.Value);
        return GetJsonAsync("api/platform/codes" + (parts.Count == 0 ? "" : "?" + string.Join("&", parts)), cancellationToken);
    }

    public Task<JsonElement> RevokeActivationCodeAsync(int codeId, CancellationToken cancellationToken = default)
        => PostJsonAsync($"api/platform/codes/{codeId}/revoke", new { }, cancellationToken);

    public Task<JsonElement> CreateShopAsync(string name, string ownerName, string username, string password, string plan, string billing, int months, decimal price, string? phone, string? notes, CancellationToken cancellationToken = default)
        => PostJsonAsync("api/platform/shops", new { name, ownerName, username, password, plan, billing, months, price, phone, notes }, cancellationToken);

    public Task<JsonElement> EditShopAsync(int shopId, object body, CancellationToken cancellationToken = default)
        => SendJsonAsync(HttpMethod.Put, $"api/platform/shops/{shopId}", body, cancellationToken);

    public Task<JsonElement> FixShopExpiryAsync(int shopId, DateTime date, CancellationToken cancellationToken = default)
        => PostJsonAsync($"api/platform/shops/{shopId}/expiry", new { date = date.ToString("yyyy-MM-dd") }, cancellationToken);

    public Task<JsonElement> ChangeOwnerPasswordAsync(int shopId, string? password, CancellationToken cancellationToken = default)
        => PostJsonAsync($"api/platform/shops/{shopId}/owner-password", new { password }, cancellationToken);

    public Task<JsonElement> GetPlatformStorefrontAsync(CancellationToken cancellationToken = default)
        => GetJsonAsync("api/platform/storefront", cancellationToken);

    public Task<JsonElement> SavePlatformStorefrontAsync(string url, string? whatsAppUrl, CancellationToken cancellationToken = default)
        => SendJsonAsync(HttpMethod.Put, "api/platform/storefront", new { url, whatsAppUrl }, cancellationToken);

    public Task<JsonElement> ChangePlatformPasswordAsync(string currentPassword, string newPassword, CancellationToken cancellationToken = default)
        => PostJsonAsync("api/platform/password", new { currentPassword, newPassword }, cancellationToken);

    public Task<JsonElement> CreateActivationCodeAsync(int shopId, string tier, string billing, decimal price, int validDays, string? note, CancellationToken cancellationToken = default)
        => PostJsonAsync("api/platform/codes", new { shopId, tier, plan = billing, price, validDays, note }, cancellationToken);

    public Task<JsonElement> ExtendShopSubscriptionAsync(int shopId, int months, string tier, string billing, decimal price, string? note, CancellationToken cancellationToken = default)
        => PostJsonAsync($"api/platform/shops/{shopId}/extend", new { months, plan = tier, billing, price, note }, cancellationToken);

    public Task<JsonElement> SetShopStatusAsync(int shopId, string status, CancellationToken cancellationToken = default)
        => PostJsonAsync($"api/platform/shops/{shopId}/status", new { status }, cancellationToken);

    public Task<JsonElement> RedeemLicenseAsync(string code, CancellationToken cancellationToken = default)
        => PostJsonAsync("api/license/redeem", new { code }, cancellationToken);

    public Task<JsonElement> StartSessionAsync(int deviceId, int minutes, string? playerName, CancellationToken cancellationToken = default)
        => PostJsonAsync($"api/devices/{deviceId}/session", new { minutes, playerName, mode = "session", scope = "session", clearBill = true }, cancellationToken);

    public Task<JsonElement> ExtendSessionAsync(int sessionId, int minutes, CancellationToken cancellationToken = default)
        => PostJsonAsync($"api/sessions/{sessionId}/extend", new { minutes }, cancellationToken);

    public Task<JsonElement> PauseSessionAsync(int sessionId, CancellationToken cancellationToken = default)
        => PostJsonAsync($"api/sessions/{sessionId}/pause", new { }, cancellationToken);

    public Task<JsonElement> ResumeSessionAsync(int sessionId, CancellationToken cancellationToken = default)
        => PostJsonAsync($"api/sessions/{sessionId}/resume", new { }, cancellationToken);

    public Task<JsonElement> CloseSessionAsync(int sessionId, CancellationToken cancellationToken = default)
        => PostJsonAsync($"api/sessions/{sessionId}/close", new { paymentMethod = "cash", powerAction = "rest_mode" }, cancellationToken);

    private Task<JsonElement> GetJsonAsync(string path, CancellationToken cancellationToken)
        => SendJsonAsync(HttpMethod.Get, path, null, cancellationToken);

    private Task<JsonElement> PostJsonAsync(string path, object body, CancellationToken cancellationToken)
        => SendJsonAsync(HttpMethod.Post, path, body, cancellationToken);

    private async Task<JsonElement> SendJsonAsync(HttpMethod method, string path, object? body, CancellationToken cancellationToken)
    {
        using var response = await SendAsync(method, path, body, true, cancellationToken);
        return await ReadJsonAsync(response, cancellationToken);
    }

    private async Task<HttpResponseMessage> SendAsync(HttpMethod method, string path, object? body, bool authenticated, CancellationToken cancellationToken)
    {
        using var request = new HttpRequestMessage(method, path);
        if (body != null)
            request.Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json");
        if (authenticated && !string.IsNullOrWhiteSpace(_token))
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", _token);
        try
        {
            var response = await _http.SendAsync(request, cancellationToken);
            if (!response.IsSuccessStatusCode)
            {
                var message = await response.Content.ReadAsStringAsync(cancellationToken);
                var error = new ApiException(ExtractError(message, response.StatusCode), response.StatusCode);
                if (response.StatusCode == HttpStatusCode.Unauthorized) _token = null;
                response.Dispose();
                throw error;
            }
            return response;
        }
        catch (HttpRequestException ex)
        {
            throw new ApiException("تعذر الاتصال بالسيرفر. تأكد من العنوان والشبكة.", null, ex);
        }
        catch (TaskCanceledException ex) when (!cancellationToken.IsCancellationRequested)
        {
            throw new ApiException("انتهت مهلة الاتصال بالسيرفر.", null, ex);
        }
    }

    private static async Task<JsonElement> ReadJsonAsync(HttpResponseMessage response, CancellationToken cancellationToken)
    {
        await using var stream = await response.Content.ReadAsStreamAsync(cancellationToken);
        using var document = await JsonDocument.ParseAsync(stream, cancellationToken: cancellationToken);
        return document.RootElement.Clone();
    }

    private static string ExtractError(string text, HttpStatusCode statusCode)
    {
        try
        {
            using var document = JsonDocument.Parse(text);
            if (document.RootElement.TryGetProperty("error", out var error))
                return error.GetString() ?? DefaultError(statusCode);
        }
        catch (JsonException) { }
        return DefaultError(statusCode);
    }

    private static string DefaultError(HttpStatusCode statusCode) => statusCode == HttpStatusCode.Unauthorized
        ? "انتهت جلسة الدخول. سجّل الدخول مرة أخرى."
        : $"السيرفر رفض الطلب ({(int)statusCode}).";

    public void Dispose() => _http.Dispose();
}

internal sealed class ApiException : Exception
{
    public HttpStatusCode? StatusCode { get; }
    public bool IsUnauthorized => StatusCode == HttpStatusCode.Unauthorized;

    public ApiException(string message, HttpStatusCode? statusCode = null, Exception? inner = null) : base(message, inner)
    {
        StatusCode = statusCode;
    }
}
