using System.Security.Cryptography;
using System.Text;
using Microsoft.EntityFrameworkCore;
using CyberCafe.Api.Services;

namespace CyberCafe.Api.Api;

// Lab contract only. These endpoints only operate on simulator records, not shop devices.
public static class SimulatorChannel
{
    public record EnrollReq(string? Name);
    public record CommandReq(string? Id, string? Kind, int? Minutes);
    public record AckReq(string? Outcome);
    private static string Hash(string value) => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(value)));
    private static IResult Denied() => Results.Json(new { error = "Not authorized" }, statusCode: 403);
    private static IResult Missing() => Results.NotFound(new { error = "Not found" });

    private static async Task<SimConsole?> Authenticate(HttpContext context, AppDb db, Guid id)
    {
        var header = context.Request.Headers.Authorization.ToString();
        if (!header.StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase) || header.Length != 71) return null;
        var hash = Hash(header[7..]);
        return await (from console in db.SimConsoles
                      join shop in db.Shops.IgnoreQueryFilters() on console.ShopId equals shop.Id
                      where console.Id == id && console.CredentialHash == hash && !console.Revoked &&
                            shop.Status == "active" && (shop.ExpiresAt == 0 || shop.ExpiresAt > Clock.Now)
                      select console).AsNoTracking().SingleOrDefaultAsync(context.RequestAborted);
    }

    public static void Map(WebApplication app)
    {
        var g = app.MapGroup("/api/lab/consoles");
        g.MapPost("/", async (EnrollReq req, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.IsOwner() || db.TenantId <= 0) return Denied();
            var name = req.Name?.Trim();
            if (string.IsNullOrEmpty(name) || name.Length > 60) return Results.BadRequest(new { error = "Name required (60 characters max)" });
            var secret = Convert.ToHexString(RandomNumberGenerator.GetBytes(32));
            var row = new SimConsole { Id = Guid.NewGuid(), ShopId = db.TenantId, Name = name, CredentialHash = Hash(secret) };
            db.SimConsoles.Add(row);
            await db.SaveChangesAsync(ctx.RequestAborted);
            ctx.Response.Headers.CacheControl = "no-store";
            return Results.Json(new { id = row.Id, token = secret });
        });
        g.MapPost("/{id:guid}/revoke", async (Guid id, HttpContext ctx, AppDb db) =>
        {
            if (!ctx.IsOwner() || db.TenantId <= 0) return Denied();
            var n = await db.SimConsoles.Where(x => x.Id == id && x.ShopId == db.TenantId)
                .ExecuteUpdateAsync(s => s.SetProperty(x => x.Revoked, true), ctx.RequestAborted);
            return n == 1 ? Results.Json(new { ok = true }) : Missing();
        });
        g.MapPost("/{id:guid}/commands", async (Guid id, CommandReq req, HttpContext ctx, AppDb db) =>
        {
            if (db.TenantId <= 0 || !ctx.Can(Perms.Sessions)) return Denied();
            if (!Guid.TryParse(req.Id, out var commandId) || commandId == Guid.Empty ||
                req.Kind is not ("start" or "extend" or "stop" or "pause" or "resume"))
                return Results.BadRequest(new { error = "Unsupported command" });
            if ((req.Kind is "pause" or "resume") && !ctx.IsOwner()) return Denied();
            if ((req.Kind is "start" or "extend") != (req.Minutes is >= 1 and <= 600))
                return Results.BadRequest(new { error = "Invalid duration" });
            if (req.Kind is not ("start" or "extend") && req.Minutes != null)
                return Results.BadRequest(new { error = "Unexpected duration" });
            if (!await db.SimConsoles.AnyAsync(c => c.Id == id && c.ShopId == db.TenantId && !c.Revoked, ctx.RequestAborted)) return Missing();
            var now = Clock.Now;
            var prior = await db.SimCommands.AsNoTracking().SingleOrDefaultAsync(c => c.Id == commandId && c.ShopId == db.TenantId && c.ConsoleId == id, ctx.RequestAborted);
            if (prior != null)
                return prior.Kind == req.Kind && prior.Minutes == req.Minutes ? Results.Json(Describe(prior, now)) : Results.Conflict(new { error = "Command ID already used" });
            if (await db.SimCommands.AnyAsync(c => c.ConsoleId == id &&
                (c.State == "claimed" || (c.State == "pending" && c.ExpiresAt > now)), ctx.RequestAborted))
                return Results.Conflict(new { error = "An earlier result still needs checking" });
            await db.SimCommands.Where(c => c.ConsoleId == id && c.State == "pending" && c.ExpiresAt <= now)
                .ExecuteUpdateAsync(s => s.SetProperty(c => c.State, "expired"), ctx.RequestAborted);
            var row = new SimCommand { Id = commandId, ConsoleId = id, ShopId = db.TenantId,
                Kind = req.Kind, Minutes = req.Minutes, CreatedAt = now, ExpiresAt = now + 30 };
            db.SimCommands.Add(row);
            try { await db.SaveChangesAsync(ctx.RequestAborted); }
            catch (DbUpdateException)
            {
                return Results.Conflict(new { error = "Command not confirmed. Check its ID before retrying." });
            }
            return Results.Json(Describe(row, now), statusCode: 202);
        });
        g.MapGet("/{id:guid}/commands/{commandId:guid}", async (Guid id, Guid commandId, HttpContext ctx, AppDb db) =>
        {
            var row = await db.SimCommands.AsNoTracking().SingleOrDefaultAsync(c => c.Id == commandId && c.ConsoleId == id && c.ShopId == db.TenantId, ctx.RequestAborted);
            return row == null ? Missing() : Results.Json(Describe(row, Clock.Now));
        });
        g.MapPost("/{id:guid}/poll", async (Guid id, HttpContext ctx, AppDb db) =>
        {
            var device = await Authenticate(ctx, db, id);
            if (device == null) return Results.Unauthorized();
            var now = Clock.Now;
            var ct = ctx.RequestAborted;
            // Revoke/expiry prevents subsequent polls and claims. A claim already returned cannot be recalled.
            var queued = await db.SimCommands.AsNoTracking().Where(c => c.ConsoleId == id && c.ShopId == device.ShopId &&
                c.State == "pending" && c.ExpiresAt > now).OrderBy(c => c.CreatedAt).FirstOrDefaultAsync(ct);
            if (queued == null) return Results.Json(new { command = (object?)null });
            var claimed = await db.SimCommands.Where(c => c.Id == queued.Id && c.ConsoleId == id && c.State == "pending" && c.ExpiresAt > Clock.Now &&
                db.SimConsoles.Any(d => d.Id == id && !d.Revoked && d.CredentialHash == device.CredentialHash) &&
                !db.SimCommands.Any(other => other.ConsoleId == id && other.State == "claimed"))
                .ExecuteUpdateAsync(s => s.SetProperty(c => c.State, "claimed"), ct);
            return Results.Json(new { command = claimed == 1 ? new { id = queued.Id, kind = queued.Kind, minutes = queued.Minutes, expiresAt = queued.ExpiresAt } : null });
        });
        g.MapPost("/{id:guid}/commands/{commandId:guid}/ack", async (Guid id, Guid commandId, AckReq req, HttpContext ctx, AppDb db) =>
        {
            var device = await Authenticate(ctx, db, id);
            if (device == null) return Results.Unauthorized();
            if (req.Outcome is not ("applied" or "rejected")) return Results.BadRequest(new { error = "Invalid outcome" });
            var query = db.SimCommands.Where(c => c.Id == commandId && c.ConsoleId == id && c.ShopId == device.ShopId);
            var updated = await query.Where(c => c.State == "claimed").ExecuteUpdateAsync(s => s.SetProperty(x => x.State, req.Outcome), ctx.RequestAborted);
            if (updated == 1 || await query.AnyAsync(c => c.State == req.Outcome, ctx.RequestAborted)) return Results.Json(new { ok = true });
            return Results.Conflict(new { error = "Command not claimed or outcome conflicts" });
        });
    }

    private static object Describe(SimCommand row, long now) => new
    {
        id = row.Id, kind = row.Kind, minutes = row.Minutes, expiresAt = row.ExpiresAt,
        state = row.ExpiresAt <= now && row.State == "claimed" ? "unknown" :
            row.ExpiresAt <= now && row.State == "pending" ? "expired" : row.State
    };
}
