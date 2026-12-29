using System.Net;
using System.Text.Json;
using CyberCafe.Api;
using CyberCafe.Api.Api;
using CyberCafe.Api.Services;
using Microsoft.AspNetCore.Http;
using Microsoft.Data.Sqlite;
using Microsoft.EntityFrameworkCore;

internal static class StaffRegistrationChecks
{
    private const string Password = "StaffTest!930";
    private static void Check(bool passed, string label)
    {
        if (!passed) throw new Exception("FAIL: staff join: " + label);
        Console.WriteLine("PASS: staff join: " + label);
    }

    public static async Task RunAsync()
    {
        using var connection = new SqliteConnection("Data Source=:memory:");
        await connection.OpenAsync();
        var options = new DbContextOptionsBuilder<AppDb>().UseSqlite(connection).Options;
        int firstShop, secondShop, ownerId, disabledId;
        using (var db = new AppDb(options))
        {
            await db.Database.EnsureCreatedAsync();
            var shops = new[]
            {
                new Shop { Name = "Shop A", Status = "active", ExpiresAt = Clock.Now + 86400 },
                new Shop { Name = "Shop B", Status = "active", ExpiresAt = Clock.Now + 86400 },
                new Shop { Name = "Expired shop", Status = "active", ExpiresAt = Clock.Now - 3600 },
                new Shop { Name = "Suspended shop", Status = "suspended", ExpiresAt = Clock.Now + 86400 }
            };
            db.Shops.AddRange(shops);
            await db.SaveChangesAsync();
            firstShop = shops[0].Id;
            secondShop = shops[1].Id;
            var codes = new[] { "SHOPAA", "SHOPBB", "EXPIRE", "SUSPEND" };
            db.Settings.AddRange(shops.Select((sh, i) => new Setting { ShopId = sh.Id, Key = "shopCode", Value = codes[i] }));
            var owner = new User { ShopId = firstShop, Username = "ct_owner", Role = "owner", PasswordHash = PasswordHasher.Hash(Password) };
            var disabled = new User { ShopId = firstShop, Username = "ct_disabled", Role = "cashier", Active = false, PasswordHash = PasswordHasher.Hash(Password) };
            db.Users.AddRange(owner, disabled);
            await db.SaveChangesAsync();
            ownerId = owner.Id;
            disabledId = disabled.Id;
        }

        async Task<(int Status, JsonElement Body)> Join(string code, string username, string password = Password,
            string ip = "192.0.2.1", string? name = "Original Staff")
        {
            using var db = new AppDb(options);
            var ctx = new DefaultHttpContext();
            ctx.Connection.RemoteIpAddress = IPAddress.Parse(ip);
            var result = await AuthApi.RegisterStaffAsync(new RegisterStaffReq(code, name, username, password),
                db, new AuthService(db, null!), ctx);
            var status = ((IStatusCodeHttpResult)result).StatusCode ?? 200;
            var body = JsonSerializer.SerializeToElement(((IValueHttpResult)result).Value);
            return (status, body);
        }

        async Task<int> Users(string name)
        {
            using var db = new AppDb(options);
            return await db.Users.IgnoreQueryFilters().CountAsync(u => u.Username == name);
        }

        async Task<int> Tokens(int userId)
        {
            using var db = new AppDb(options);
            return await db.AuthTokens.CountAsync(t => t.UserId == userId);
        }

        var staff = await Join(" shopaa ", " CT_staff_1 ");
        Check(staff.Status == 200 && !staff.Body.GetProperty("reused").GetBoolean(), "new staff created");
        var staffUser = staff.Body.GetProperty("user");
        var staffId = staffUser.GetProperty("id").GetInt32();
        Check(staffUser.GetProperty("shopId").GetInt32() == firstShop &&
              staffUser.GetProperty("role").GetString() == "cashier" &&
              staffUser.GetProperty("username").GetString() == "ct_staff_1", "correct tenant, role and normalized name");
        Check(staffUser.GetProperty("permissions").EnumerateArray().Select(p => p.GetString())
            .SequenceEqual(Perms.StaffDefault), "default staff permissions unchanged");
        using (var db = new AppDb(options))
        {
            var tokenHash = TokenHash.Of(staff.Body.GetProperty("token").GetString()!);
            Check(await db.AuthTokens.AnyAsync(t => t.UserId == staffId && t.Token == tokenHash), "first token committed with account");
        }
        var otherStaff = await Join("SHOPAA", "ct_staff_2");
        var thirdStaff = await Join("SHOPAA", "ct_staff_3");
        Check(otherStaff.Status == 200 && thirdStaff.Status == 200 &&
              await Users("ct_staff_2") == 1 && await Users("ct_staff_3") == 1, "three distinct names register independently");

        var retry = await Join("SHOPAA", "CT_STAFF_1", name: "Do not overwrite");
        Check(retry.Status == 200 && retry.Body.GetProperty("reused").GetBoolean() &&
              retry.Body.GetProperty("user").GetProperty("id").GetInt32() == staffId &&
              retry.Body.GetProperty("user").GetProperty("fullName").GetString() == "Original Staff" &&
              await Users("ct_staff_1") == 1 && await Tokens(staffId) == 2, "retry signs in without creating or altering staff");

        var wrong = await Join("SHOPAA", "ct_staff_1", "WrongPassword!01", ip: "192.0.2.2");
        Check(wrong.Status == 401 && wrong.Body.GetProperty("code").GetString() == "staff_credentials_rejected" &&
              !wrong.Body.TryGetProperty("token", out _) && await Tokens(staffId) == 2, "wrong password cannot sign in");
        var crossShop = await Join("SHOPBB", "ct_staff_1", ip: "192.0.2.3");
        Check(crossShop.Status == 409 && !crossShop.Body.TryGetProperty("token", out _) &&
              await Users("ct_staff_1") == 1, "other shop cannot claim even with password");
        var validSecondShop = await Join("SHOPBB", "ct_staff_other");
        Check(validSecondShop.Status == 200 && validSecondShop.Body.GetProperty("user").GetProperty("shopId").GetInt32() == secondShop,
            "second shop has independent registration");
        var ownerResult = await Join("SHOPAA", "ct_owner");
        var inactive = await Join("SHOPAA", "ct_disabled");
        Check(ownerResult.Status == 409 && inactive.Status == 409 && await Tokens(ownerId) == 0 && await Tokens(disabledId) == 0,
            "owner and inactive staff cannot join through this route");
        var invalidCode = await Join("DOESNOTEXIST", "ct_staff_1");
        Check(invalidCode.Status == 404 && invalidCode.Body.GetProperty("code").GetString() == "shop_code_not_found",
            "shop validated before duplicate username");
        var expired = await Join("EXPIRE", "ct_expired");
        var suspended = await Join("SUSPEND", "ct_suspended");
        Check(expired.Status == 403 && suspended.Status == 403 && await Users("ct_expired") == 0 && await Users("ct_suspended") == 0,
            "expired and suspended shop leave no half-created user");
        var weak = await Join("SHOPAA", "ct_weak", "11111111");
        Check(weak.Status == 400 && await Users("ct_weak") == 0, "password policy remains enforced");

        // Simulate storage failure AFTER the first SaveChanges (account insert),
        // when AuthService attempts to persist the login token.
        using (var db = new AppDb(options))
            await db.Database.ExecuteSqlRawAsync("""
                CREATE TRIGGER fail_staff_token BEFORE INSERT ON "AuthTokens"
                BEGIN SELECT RAISE(ABORT, 'test token write failure'); END;
                """);
        var failed = await Join("SHOPAA", "ct_rollback");
        Check(failed.Status == 503 && failed.Body.GetProperty("code").GetString() == "staff_storage_error" &&
              !failed.Body.TryGetProperty("token", out _) && await Users("ct_rollback") == 0,
            "failed token insert rolls back account");
        using (var db = new AppDb(options))
            await db.Database.ExecuteSqlRawAsync("DROP TRIGGER fail_staff_token;");
        var recovered = await Join("SHOPAA", "ct_rollback");
        Check(recovered.Status == 200 && await Users("ct_rollback") == 1, "same registration succeeds after storage recovers");

        for (var i = 0; i < 3; i++)
        {
            var bad = await Join("SHOPAA", "ct_staff_3", "WrongPassword!01", ip: "192.0.2.4");
            Check(bad.Status == 401, "incorrect retry password rate-limit attempt " + (i + 1));
        }
        var blocked = await Join("SHOPAA", "ct_staff_3", ip: "192.0.2.4");
        Check(blocked.Status == 429, "retries use login lockout");
    }
}
