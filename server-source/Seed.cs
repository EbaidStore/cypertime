using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api;

public static class Seed
{
    public static async Task RunAsync(AppDb db)
    {
        if (await db.Users.IgnoreQueryFilters().AnyAsync()) return;

        var now = Clock.Now;
        if (Environment.GetEnvironmentVariable("CYBERCAFE_DEMO") != "1")
        {
            var password = Environment.GetEnvironmentVariable("CYBERCAFE_PLATFORM_PASSWORD");
            if (string.IsNullOrEmpty(password) && Environment.GetEnvironmentVariable("CYBERCAFE_INSTALLED") == "1")
            {
                // Shop install: no one types a platform password. Generate a strong one and leave it
                // in the protected data folder (admins only) for support use.
                password = Convert.ToHexString(System.Security.Cryptography.RandomNumberGenerator.GetBytes(16)).ToLowerInvariant();
                var home = Path.GetDirectoryName(Environment.GetEnvironmentVariable("CYBERCAFE_DB")!)!;
                File.WriteAllText(Path.Combine(home, "platform-account.txt"), $"username: platform\npassword: {password}\n");
            }
            if (string.IsNullOrEmpty(password) || password.Length < 16)
                throw new InvalidOperationException("Set CYBERCAFE_PLATFORM_PASSWORD to a unique password with at least 16 characters before initializing the database.");
            db.Users.Add(new User
            {
                Username = "platform", FullName = "مالك النظام", Role = "platform", ShopId = 0,
                PasswordHash = PasswordHasher.Hash(password), CreatedAt = now
            });
            await db.SaveChangesAsync();
            return;
        }
        var labPassword = Environment.GetEnvironmentVariable("CYBERCAFE_LAN_LAB")=="1"? Environment.GetEnvironmentVariable("CYBERCAFE_LAB_PASSWORD")! : "1234";
        string OtherPassword() => Environment.GetEnvironmentVariable("CYBERCAFE_LAN_LAB")=="1" ? Convert.ToHexString(System.Security.Cryptography.RandomNumberGenerator.GetBytes(24)) : "1234";
        var shop1 = new Shop
        {
            Name = "سيبر تايم", OwnerName = "أمير هشام", Phone = "01000000000",
            Plan = "pro", Status = "active", ExpiresAt = now + 365 * 86400, CreatedAt = now - 30 * 86400,
            LicenseKey = "CYBER-TIME-0001-0001-0001-0001", DeviceLimit = 12
        };
        var shop2 = new Shop
        {
            Name = "جيم زون", OwnerName = "محمد سيد", Phone = "01100000000",
            Plan = "basic", Status = "active", ExpiresAt = now + 120 * 86400, CreatedAt = now - 10 * 86400,
            LicenseKey = "GYMZ-0002-0002-0002-0002", DeviceLimit = 4
        };
        db.Shops.AddRange(shop1, shop2);
        await db.SaveChangesAsync();

        db.Users.AddRange(
            new User { Username = "platform", FullName = "مالك النظام", Role = "platform", ShopId = 0, PasswordHash = PasswordHasher.Hash(OtherPassword()), CreatedAt = now },
            new User { Username = "admin", FullName = "مدير الاختبار", Role = "owner", ShopId = shop1.Id, PasswordHash = PasswordHasher.Hash(labPassword), CreatedAt = now },
            new User { Username = "cashier", FullName = "كاشير الوردية", Role = "cashier", ShopId = shop1.Id, Permissions = "sessions,items,invoices", PasswordHash = PasswordHasher.Hash(OtherPassword()), CreatedAt = now },
            new User { Username = "gymzone", FullName = "محمد سيد", Role = "owner", ShopId = shop2.Id, PasswordHash = PasswordHasher.Hash(OtherPassword()), CreatedAt = now });
        await db.SaveChangesAsync();

        foreach (var shop in new[] { shop1, shop2 })
        {
            db.Settings.AddRange(
                new Setting { ShopId = shop.Id, Key = "shopName", Value = shop.Name },
                new Setting { ShopId = shop.Id, Key = "defaultMinutes", Value = "60" },
                new Setting { ShopId = shop.Id, Key = "powerAction", Value = "none" },
                new Setting { ShopId = shop.Id, Key = "autoLock", Value = "true" },
                new Setting { ShopId = shop.Id, Key = "closeGame", Value = "true" });
        }
        await db.SaveChangesAsync();

        var devices = new List<Device>();
        for (var i = 1; i <= 6; i++)
            devices.Add(new Device
            {
                ShopId = shop1.Id, Name = $"PS4-{i:00}", Type = "ps4", IsVirtual = i <= 2,
                HourlyRate = 2500, DefaultMinutes = 60, SortOrder = i,
                Notes = i <= 2 ? "جهاز تجريبي (من غير بلايستيشن)" : null
            });
        devices.Add(new Device { ShopId = shop1.Id, Name = "PC-01", Type = "pc", IsVirtual = true, HourlyRate = 2000, DefaultMinutes = 60, SortOrder = 7 });
        devices.Add(new Device { ShopId = shop1.Id, Name = "PC-02", Type = "pc", HourlyRate = 2000, DefaultMinutes = 60, SortOrder = 8 });
        db.Devices.AddRange(devices);

        var menu = new List<MenuItem>
        {
            new() { ShopId = shop1.Id, Name = "بيبسي", Category = "مشروبات باردة", Price = 1500, Stock = 48, SortOrder = 1 },
            new() { ShopId = shop1.Id, Name = "كوكاكولا", Category = "مشروبات باردة", Price = 1500, Stock = 36, SortOrder = 2 },
            new() { ShopId = shop1.Id, Name = "مياه معدنية", Category = "مشروبات باردة", Price = 500, Stock = 60, SortOrder = 3 },
            new() { ShopId = shop1.Id, Name = "ريد بول", Category = "مشروبات باردة", Price = 3500, Stock = 12, SortOrder = 4 },
            new() { ShopId = shop1.Id, Name = "شاي", Category = "مشروبات ساخنة", Price = 1000, Stock = 99, SortOrder = 5 },
            new() { ShopId = shop1.Id, Name = "قهوة تركي", Category = "مشروبات ساخنة", Price = 1500, Stock = 99, SortOrder = 6 },
            new() { ShopId = shop1.Id, Name = "نسكافيه", Category = "مشروبات ساخنة", Price = 2000, Stock = 30, SortOrder = 7 },
            new() { ShopId = shop1.Id, Name = "شيبسي", Category = "سناكس", Price = 1000, Stock = 40, SortOrder = 8 },
            new() { ShopId = shop1.Id, Name = "اندومي", Category = "سناكس", Price = 2000, Stock = 18, SortOrder = 9 },
            new() { ShopId = shop1.Id, Name = "ساندوتش تونة", Category = "سناكس", Price = 2500, Stock = 4, SortOrder = 10 }
        };
        db.MenuItems.AddRange(menu);

        db.Devices.AddRange(
            new Device { ShopId = shop2.Id, Name = "GYM-PS-01", Type = "ps5", HourlyRate = 3000, DefaultMinutes = 60, SortOrder = 1 },
            new Device { ShopId = shop2.Id, Name = "GYM-PS-02", Type = "ps4", HourlyRate = 2500, DefaultMinutes = 60, SortOrder = 2 });
        db.MenuItems.AddRange(
            new MenuItem { ShopId = shop2.Id, Name = "قهوة", Category = "مشروبات ساخنة", Price = 2000, Stock = 20, SortOrder = 1 },
            new MenuItem { ShopId = shop2.Id, Name = "مياه", Category = "مشروبات باردة", Price = 500, Stock = 40, SortOrder = 2 });
        await db.SaveChangesAsync();

        if (Environment.GetEnvironmentVariable("CYBERCAFE_DEMO_EMPTY") == "1")
        {
            db.CountItems.AddRange(
                new CountItem { ShopId = shop1.Id, Name = "دراعات تجريبية", Kind = "controller", Expected = 6 },
                new CountItem { ShopId = shop1.Id, Name = "بيبسي - جرد الثلاجة", Kind = "fridge", MenuItemId = menu[0].Id });
            await db.SaveChangesAsync();
            return;
        }

        var rnd = new Random(7);
        var names = new[] { "PS4-03", "PS4-04", "PS4-05", "PC-02", "PS4-06" };
        var players = new[] { "محمد", "كريم", "عمر", "يوسف", "زياد", "حسن", null };
        for (var back = 7; back >= 0; back--)
        {
            var dayStart = ShopClock.StartOfDay(ShopClock.Day(now)) - back * 86400;
            var count = rnd.Next(3, 7);
            for (var k = 0; k < count; k++)
            {
                var issued = dayStart + 13 * 3600 + rnd.Next(0, 7) * 3600 + rnd.Next(0, 59) * 60;
                if (back == 0) issued = Math.Min(issued, now - 1800);
                var seconds = rnd.Next(4, 13) * 900;
                var time = (int)Math.Round(2500 * (decimal)seconds / 3600m);
                var lines = new List<InvoiceLine>();
                var itemsTotal = 0;
                for (var l = 0; l < rnd.Next(0, 3); l++)
                {
                    var m = menu[rnd.Next(0, menu.Count)];
                    var qty = rnd.Next(1, 3);
                    itemsTotal += m.Price * qty;
                    lines.Add(new InvoiceLine { Description = m.Name, Qty = qty, UnitPrice = m.Price, Total = m.Price * qty });
                }
                var inv = new Invoice
                {
                    ShopId = shop1.Id,
                    DeviceName = names[rnd.Next(0, names.Length)],
                    IssuedAt = issued, Day = ShopClock.Day(issued), Seconds = seconds,
                    TimeAmount = time, ItemsAmount = itemsTotal, Total = time + itemsTotal,
                    PaymentMethod = rnd.Next(0, 5) == 0 ? "wallet" : "cash",
                    CashierName = "كاشير الوردية",
                    PlayerName = players[rnd.Next(0, players.Length)],
                    Lines = lines
                };
                db.Invoices.Add(inv);
                await db.SaveChangesAsync();
                inv.Number = $"INV-{ShopClock.Local(issued):yyyyMMdd}-{inv.Id:D4}";
            }
        }
        await db.SaveChangesAsync();

        var ps = devices.First(d => d.Name == "PS4-01");
        var pc = devices.First(d => d.Name == "PC-01");
        var pepsi = menu.First(m => m.Name == "بيبسي");
        var coffee = menu.First(m => m.Name == "قهوة تركي");

        var s1 = new Session
        {
            ShopId = shop1.Id, DeviceId = ps.Id, PlayerName = "محمد", StartedAt = now - 38 * 60,
            PlannedMinutes = 120, Rate = ps.HourlyRate, State = "running", OpenedBy = "كاشير الوردية"
        };
        s1.Items.Add(new SessionItem { MenuItemId = pepsi.Id, Name = pepsi.Name, UnitPrice = pepsi.Price, Qty = 2, AddedAt = now - 30 * 60, AddedBy = "كاشير الوردية" });

        var s2 = new Session
        {
            ShopId = shop1.Id, DeviceId = pc.Id, PlayerName = "زياد", StartedAt = now - 12 * 60,
            PlannedMinutes = 60, Rate = pc.HourlyRate, State = "running", OpenedBy = "كاشير الوردية"
        };
        s2.Items.Add(new SessionItem { MenuItemId = coffee.Id, Name = coffee.Name, UnitPrice = coffee.Price, Qty = 1, AddedAt = now - 8 * 60, AddedBy = "كاشير الوردية" });

        db.Sessions.AddRange(s1, s2);
        await db.SaveChangesAsync();

    }
}
