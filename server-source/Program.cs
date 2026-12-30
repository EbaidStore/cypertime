using Microsoft.AspNetCore.DataProtection;
using CyberCafe.Api;
using CyberCafe.Api.Api;
using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;

// Diagnostic: capture any fatal exception to a file we can retrieve over FTP, since locked-down
// shared hosting may make the app folder read-only and may not surface stdout/ANCM logs. Try a few
// locations and use the first that is writable. Writes only on failure.
static void CrashWrite(string tag, object? err)
{
    var bd = AppContext.BaseDirectory;
    foreach (var p in new[]
    {
        System.IO.Path.Combine(bd, "logs", "boot-error.txt"),
        System.IO.Path.Combine(bd, "wwwroot", "boot-error.txt"),
        System.IO.Path.Combine(bd, "App_Data", "boot-error.txt"),
        System.IO.Path.Combine(bd, "boot-error.txt"),
        System.IO.Path.Combine(System.IO.Path.GetTempPath(), "cybertime-boot-error.txt"),
    })
    {
        try
        {
            System.IO.Directory.CreateDirectory(System.IO.Path.GetDirectoryName(p)!);
            System.IO.File.AppendAllText(p, $"\n==== {DateTime.UtcNow:o} {tag} ====\n{err}\n");
            return;
        }
        catch { }
    }
}
AppDomain.CurrentDomain.UnhandledException += (_, e) => CrashWrite("UNHANDLED", e.ExceptionObject);
System.Threading.Tasks.TaskScheduler.UnobservedTaskException += (_, e) => { CrashWrite("UNOBSERVED", e.Exception); e.SetObserved(); };

// Installed (Windows service) mode: settings live in %ProgramData%\CyberTime\cybertime.env as KEY=VALUE
// lines, so the service needs no machine-wide environment variables. Real env vars still win.
var dataHome = Environment.GetEnvironmentVariable("CYBERCAFE_HOME")
    ?? (OperatingSystem.IsWindows()
        ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "CyberTime")
        : null);
if (dataHome != null && Environment.GetEnvironmentVariable("CYBERCAFE_DEMO") != "1" && File.Exists(Path.Combine(dataHome, "cybertime.env")))
{
    foreach (var line in File.ReadAllLines(Path.Combine(dataHome, "cybertime.env")))
    {
        var t = line.Trim();
        if (t.Length == 0 || t.StartsWith('#')) continue;
        var eq = t.IndexOf('=');
        if (eq <= 0) continue;
        var key = t[..eq].Trim();
        if (Environment.GetEnvironmentVariable(key) == null) Environment.SetEnvironmentVariable(key, t[(eq + 1)..].Trim());
    }
}
var installed = Environment.GetEnvironmentVariable("CYBERCAFE_INSTALLED") == "1";
if (installed && dataHome != null)
{
    Directory.CreateDirectory(dataHome);
    if (Environment.GetEnvironmentVariable("CYBERCAFE_DB") == null)
        Environment.SetEnvironmentVariable("CYBERCAFE_DB", Path.Combine(dataHome, "cybercafe.db"));
    if (Environment.GetEnvironmentVariable("CYBERCAFE_DATA_KEYS") == null)
        Environment.SetEnvironmentVariable("CYBERCAFE_DATA_KEYS", Path.Combine(dataHome, "keys"));
}

var builder = installed
    ? WebApplication.CreateBuilder(new WebApplicationOptions { Args = args, ContentRootPath = AppContext.BaseDirectory })
    : WebApplication.CreateBuilder(args);
// Hosted under IIS / ASP.NET Core Module (MonsterASP etc.): the host controls binding,
// so we must NOT call UseUrls or register as a Windows service. Auto-detected from the
// env vars the ASP.NET Core Module injects, or forced with CYBERCAFE_HOSTED=1.
var hosted = Environment.GetEnvironmentVariable("CYBERCAFE_HOSTED") == "1"
             || Environment.GetEnvironmentVariable("ASPNETCORE_IIS_HTTPAUTH") != null
             || Environment.GetEnvironmentVariable("ASPNETCORE_IIS_PHYSICAL_PATH") != null;
if (OperatingSystem.IsWindows() && !hosted) builder.Host.UseWindowsService(o => o.ServiceName = "CyberTime");

var port = int.TryParse(Environment.GetEnvironmentVariable("CYBERCAFE_PORT"), out var p) ? p : 5080;
var simulatorChannel = Environment.GetEnvironmentVariable("CYBERCAFE_SIMULATOR_CHANNEL") == "1";
if (hosted)
{
    // IIS / ASP.NET Core Module owns the listening endpoint; leave Kestrel URLs to the host.
}
else if (simulatorChannel)
{
    var certPath = builder.Configuration["Kestrel:Certificates:Default:Path"];
    if (string.IsNullOrWhiteSpace(certPath)) throw new InvalidOperationException("The simulator channel requires a TLS certificate.");
    builder.WebHost.UseUrls($"https://127.0.0.1:{port}");
}
else if (Environment.GetEnvironmentVariable("CYBERCAFE_LAN_LAB") == "1")
{
    if (Environment.GetEnvironmentVariable("CYBERCAFE_DEMO") != "1" || !LinkFtp.LocalIp(Environment.GetEnvironmentVariable("CYBERCAFE_LAN_IP"),out var labIp) ||
        (Environment.GetEnvironmentVariable("CYBERCAFE_LAB_PASSWORD")?.Length ?? 0) < 16 || string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable("CYBERCAFE_DB")))
        throw new InvalidOperationException("LAN lab needs its own database, a private IPv4 address and a strong password.");
    builder.WebHost.UseUrls($"http://{labIp}:{port}");
}
else builder.WebHost.UseUrls($"http://{(Environment.GetEnvironmentVariable("CYBERCAFE_LOOPBACK") == "1" || Environment.GetEnvironmentVariable("CYBERCAFE_DEMO") == "1" ? "127.0.0.1" : "0.0.0.0")}:{port}");

var dbPath = Environment.GetEnvironmentVariable("CYBERCAFE_DB")
             ?? Path.Combine(builder.Environment.ContentRootPath, "cybercafe.db");
var postgres = Environment.GetEnvironmentVariable("CYBERCAFE_DEMO") == "1" ? null : builder.Configuration.GetConnectionString("CyberCafe");
var usePostgres = !string.IsNullOrWhiteSpace(postgres);
builder.Services.AddDbContext<AppDb>(o =>
{
    if (usePostgres) o.UseNpgsql(postgres!);
    else o.UseSqlite($"Data Source={dbPath}");
});

var keys = Environment.GetEnvironmentVariable("CYBERCAFE_DATA_KEYS");
var protector = builder.Services.AddDataProtection().SetApplicationName("CyberCafe");
if (!string.IsNullOrWhiteSpace(keys))
{
    Directory.CreateDirectory(keys);
    protector.PersistKeysToFileSystem(new DirectoryInfo(keys));
}
builder.Services.AddScoped<AuthService>();
// Never let a background worker's unhandled exception take down the whole host (which would
// surface as HTTP 500.30). Log and keep serving — critical on shared/free hosting.
builder.Services.Configure<HostOptions>(o =>
    o.BackgroundServiceExceptionBehavior = BackgroundServiceExceptionBehavior.Ignore);
builder.Services.AddSingleton<ConsoleGateways>();
builder.Services.AddSingleton<DiscoveryRegistry>();
builder.Services.AddSingleton<DiscoveryService>();
// Background services that talk to consoles on the shop LAN (discovery, monitor, lease, the UDP
// beacon, the FTP driver) are useless on a cloud host that can't reach the LAN — the on-site
// controller (phone/PC) does console control. Skip them all when hosted, so the cloud server just
// serves auth/data/subscriptions and nothing can take the host down trying to reach consoles.
if (!hosted)
{
    builder.Services.AddHostedService(sp => sp.GetRequiredService<DiscoveryService>());
    builder.Services.AddHostedService<MonitorWorker>();
    builder.Services.AddHostedService<LeaseWorker>();
    builder.Services.AddHostedService<ServerBeacon>();
    builder.Services.AddHostedService<Ps4FtpDriver>();
}
builder.Services.AddSingleton<LicenseGuard>();
builder.Services.AddHostedService<LicenseRefreshWorker>();
builder.Services.AddHostedService<CyberCafe.Api.Api.BackupScheduler>();

// CORS: closed by default (the web UI is served from the same origin). Extra origins, e.g. a hosted
// admin console, must be listed explicitly in CYBERCAFE_CORS_ORIGINS (comma separated).
var corsOrigins = (Environment.GetEnvironmentVariable("CYBERCAFE_CORS_ORIGINS") ?? "")
    .Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
builder.Services.AddCors(o => o.AddDefaultPolicy(policy =>
{
    if (corsOrigins.Length > 0) policy.WithOrigins(corsOrigins).AllowAnyHeader().AllowAnyMethod();
}));

// Abuse protection for every unauthenticated endpoint (login, sign-up, shop code, license, guest orders).
builder.Services.AddRateLimiter(o =>
{
    o.RejectionStatusCode = 429;
    o.OnRejected = async (ctx, ct) =>
        await ctx.HttpContext.Response.WriteAsJsonAsync(new { error = "طلبات كتير. استنى دقيقة وجرب تاني." }, ct);
    var publicPaths = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
    {
        "/api/auth/login", "/api/auth/shop", "/api/auth/register/owner", "/api/auth/register/staff",
        "/api/license/check", "/api/license/activate", "/api/license/redeem", "/api/cafe/guest",
        "/api/license/machine-activate", "/api/license/machine-refresh", "/api/license/local/activate"
    };
    o.GlobalLimiter = System.Threading.RateLimiting.PartitionedRateLimiter.Create<HttpContext, string>(http =>
    {
        var path = (http.Request.Path.Value ?? "").TrimEnd('/');
        if (!publicPaths.Contains(path)) return System.Threading.RateLimiting.RateLimitPartition.GetNoLimiter("auth");
        return System.Threading.RateLimiting.RateLimitPartition.GetFixedWindowLimiter(
            (http.Connection.RemoteIpAddress?.ToString() ?? "unknown") + path,
            _ => new System.Threading.RateLimiting.FixedWindowRateLimiterOptions { PermitLimit = 15, Window = TimeSpan.FromMinutes(1), QueueLimit = 0 });
    });
});
builder.WebHost.ConfigureKestrel(k =>
{
    k.AddServerHeader = false;
    k.Limits.MaxRequestBodySize = 16 * 1024 * 1024; // ELF uploads arrive base64-encoded (8 MB max)
});

var app = builder.Build();

try
{
    using var scope = app.Services.CreateScope();
    var db = scope.ServiceProvider.GetRequiredService<AppDb>();
    db.Database.EnsureCreated();
    if (!usePostgres) await Schema.EnsureColumnsAsync(db);
    await AdvancedSessionSchema.EnsureAsync(db, usePostgres);
    await DeviceLinkSchema.EnsureAsync(db, usePostgres);
    await ShiftSchema.EnsureAsync(db, usePostgres);
    await CustomerSchema.EnsureAsync(db, usePostgres);
    await LicenseSchema.EnsureAsync(db, usePostgres);
    await SyncSchema.EnsureAsync(db, usePostgres);
    await IdempotencySchema.EnsureAsync(db, usePostgres);
    await Seed.RunAsync(db);
    CyberCafe.Api.BootStatus.DbOk = true;
}
catch (Exception ex)
{
    // Don't crash the whole host (HTTP 500.30) on a database problem: boot anyway so
    // /api/health can report the reason and we can diagnose it from the browser.
    CyberCafe.Api.BootStatus.DbOk = false;
    CyberCafe.Api.BootStatus.DbError = ex.GetBaseException().Message;
    app.Logger.LogError(ex, "Database initialization failed at startup");
    FileLog.Error("Database initialization failed at startup", ex);
}

app.UseForwardedHeaders(new ForwardedHeadersOptions
{
    ForwardedHeaders = Microsoft.AspNetCore.HttpOverrides.ForwardedHeaders.XForwardedFor | Microsoft.AspNetCore.HttpOverrides.ForwardedHeaders.XForwardedProto
});
// Global safety net: any unhandled error during a request is written to the persistent
// file log (for in-shop diagnosis) and returned as a clean JSON 500 instead of crashing
// the request. This never swallows handled 4xx/5xx the endpoints return themselves.
app.Use(async (ctx, next) =>
{
    try { await next(); }
    catch (Exception ex)
    {
        FileLog.Error($"unhandled {ctx.Request.Method} {ctx.Request.Path}", ex);
        app.Logger.LogError(ex, "unhandled request error");
        if (!ctx.Response.HasStarted)
        {
            ctx.Response.StatusCode = 500;
            ctx.Response.ContentType = "application/json; charset=utf-8";
            await ctx.Response.WriteAsync("{\"error\":\"حصل خطأ غير متوقع في السيرفر؛ اتسجّل في اللوج للمراجعة\"}");
        }
    }
});
app.UseRateLimiter();
app.Use(async (ctx, next) =>
{
    var h = ctx.Response.Headers;
    h["X-Content-Type-Options"] = "nosniff";
    h["X-Frame-Options"] = "DENY";
    h["Referrer-Policy"] = "no-referrer";
    h["Permissions-Policy"] = "camera=(), microphone=(), geolocation=()";
    h["Content-Security-Policy"] = "default-src 'self'; img-src 'self' data: blob:; style-src 'self' 'unsafe-inline'; script-src 'self' 'wasm-unsafe-eval'; worker-src 'self' blob:; font-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'self'; form-action 'self'";
    if (ctx.Request.Path.StartsWithSegments("/api")) h["Cache-Control"] = "no-store";
    await next();
});
app.UseCors();
app.MapGet("/cafe/", (IWebHostEnvironment env) => Results.File(Path.Combine(env.WebRootPath, "cafe", "index.html"), "text/html; charset=utf-8"));
// Serve app-download files (.apk / .zip / .exe) that aren't in the default known MIME types.
var ctp = new Microsoft.AspNetCore.StaticFiles.FileExtensionContentTypeProvider();
ctp.Mappings[".apk"] = "application/vnd.android.package-archive";
ctp.Mappings[".zip"] = "application/zip";
ctp.Mappings[".exe"] = "application/octet-stream";
ctp.Mappings[".msi"] = "application/octet-stream";
app.UseStaticFiles(new StaticFileOptions { ContentTypeProvider = ctp });
// Never accept partial writes after an unsuccessful schema upgrade.
app.Use(async (ctx,next) =>
{
    if(!CyberCafe.Api.BootStatus.DbOk && (ctx.Request.Path.StartsWithSegments("/api") || ctx.Request.Path.StartsWithSegments("/console")) && ctx.Request.Path.Value != "/api/health")
    {
        ctx.Response.StatusCode=503;
        await ctx.Response.WriteAsJsonAsync(new {error="قاعدة البيانات غير جاهزة؛ راجع سجل السيرفر"});
        return;
    }
    await next();
});
app.Use(Idem.HandleConflictAsync);
app.UseMiddleware<AuthMiddleware>();

AuthApi.Map(app);
DevicesApi.Map(app);
DeviceLinkApi.Map(app);
LanRelayApi.Map(app);
RouterShiftApi.Map(app);
SessionsApi.Map(app);
AdvancedSessionsApi.Map(app);
ShopApi.Map(app);
StockApi.Map(app);
ShiftApi.Map(app);
CustomerApi.Map(app);
CafeApi.Map(app);
CyberCafe.Api.Api.BackupApi.Map(app);
SyncApi.Map(app);
StoreApi.Map(app);
WifiApi.Map(app);
PayrollApi.Map(app);
BookingApi.Map(app);
OperationsReportApi.Map(app);
DailyReportApi.Map(app);
ConsoleApi.Map(app);
PlatformApi.Map(app);
LicenseApi.Map(app);
MachineLicenseApi.Map(app);
if (simulatorChannel) SimulatorChannel.Map(app);

// Unknown /api paths answer with JSON, not the app shell.
app.Map("/api/{**rest}", () => Results.Json(new { error = "المسار ده مش موجود" }, statusCode: 404));

// The marketing landing page lives at the site root; the app (sign-up, login, cashier,
// owner dashboard) lives under /dashboard. landing.html falls back to the app shell if missing.
app.MapGet("/", (IWebHostEnvironment env) =>
{
    var landing = Path.Combine(env.WebRootPath, "landing.html");
    var file = System.IO.File.Exists(landing) ? landing : Path.Combine(env.WebRootPath, "index.html");
    return Results.File(file, "text/html; charset=utf-8");
});
app.MapGet("/dashboard", (IWebHostEnvironment env) =>
    Results.File(Path.Combine(env.WebRootPath, "index.html"), "text/html; charset=utf-8"));

app.MapFallbackToFile("/platform/{**path}", "platform/index.html");
app.MapFallbackToFile("index.html");

Console.WriteLine();
Console.WriteLine("  سيبر تايم - نظام الكافيه");
Console.WriteLine(simulatorChannel ? $"  Simulator test endpoint: https://127.0.0.1:{port}" : $"  افتح من المتصفح:  http://localhost:{port}");
Console.WriteLine($"  عنوان الأجهزة:     http://{Net.LanIp()}:{port}/console/events");
Console.WriteLine($"  قاعدة البيانات:    {(usePostgres ? "PostgreSQL" : dbPath)}");
Console.WriteLine();

FileLog.Info($"CyberTime server started on port {port} ({(usePostgres ? "PostgreSQL" : "SQLite")})");
try { app.Run(); }
catch (Exception ex)
{
    CrashWrite("RUN CRASH", ex);
    FileLog.Error("server run crashed", ex);
    throw;
}
