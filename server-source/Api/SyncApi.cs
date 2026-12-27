using Microsoft.EntityFrameworkCore;
using CyberCafe.Api.Services;

namespace CyberCafe.Api.Api;

// v2 offline foundation: a client pulls everything that changed since its last sync, so it can keep
// a local copy and keep working when the internet drops. Incremental after the first (since=0) pull.
public static class SyncApi
{
    const int Cap = 1000; // safety cap per table per pull

    public static void Map(WebApplication app)
    {
        app.MapGet("/api/sync/pull", async (long? since, HttpContext ctx, AppDb db) =>
        {
            if (ctx.CurrentShop() == null) return Results.StatusCode(403);
            var s = since ?? 0;
            var now = Clock.Now;

            var devices = await db.Devices.Where(d => d.Active).OrderBy(d => d.Id).ToListAsync();
            var activeByDevice = await db.Sessions.Include(x => x.Items)
                .Where(x => x.State == "running" || x.State == "paused" || x.State == "ended")
                .ToDictionaryAsync(x => x.DeviceId, x => x);

            var menu = await db.MenuItems.Where(m => m.UpdatedAt >= s)
                .OrderBy(m => m.UpdatedAt).Take(Cap)
                .Select(m => new { m.Id, m.Name, m.Category, price = Money.Egp(m.Price), m.Stock,
                    m.LowStockAt, m.Active, m.Emoji, m.SortOrder, m.UpdatedAt }).ToListAsync();

            var settings = await db.Settings.Where(x => x.UpdatedAt >= s)
                .OrderBy(x => x.UpdatedAt).Take(Cap)
                .Select(x => new { x.Key, x.Value, x.UpdatedAt }).ToListAsync();

            var customers = await db.Customers.Where(c => c.UpdatedAt >= s)
                .OrderBy(c => c.UpdatedAt).Take(Cap)
                .Select(c => new { c.Id, c.Name, c.Phone, creditLimit = Money.Egp(c.CreditLimit),
                    balance = Money.Egp((int)c.Balance), debt = Money.Egp((int)c.Debt),
                    c.PrepaidSeconds, c.Points, c.UpdatedAt }).ToListAsync();

            var shifts = await db.Shifts.Where(sh => sh.UpdatedAt >= s)
                .OrderByDescending(sh => sh.UpdatedAt).Take(200).ToListAsync();

            // Highest UpdatedAt returned → the client sends it back as `since` next time.
            long max = s;
            foreach (var v in menu) if (v.UpdatedAt > max) max = v.UpdatedAt;
            foreach (var v in settings) if (v.UpdatedAt > max) max = v.UpdatedAt;
            foreach (var v in customers) if (v.UpdatedAt > max) max = v.UpdatedAt;
            foreach (var v in shifts) if (v.UpdatedAt > max) max = v.UpdatedAt;

            return Results.Json(new
            {
                ok = true,
                serverTime = now,
                cursor = max,
                devices = devices.Select(d => Dto.Device(d,
                    activeByDevice.TryGetValue(d.Id, out var se) ? se : null, now)),
                menu,
                settings,
                customers,
                shifts
            });
        });
    }
}
