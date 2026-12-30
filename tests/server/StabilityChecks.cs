using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using CyberCafe.Api;
using CyberCafe.Api.Api;
using CyberCafe.Api.Services;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.EntityFrameworkCore;

internal static class StabilityChecks
{
    private static void Check(bool yes,string label)
    {
        if(!yes) throw new Exception("FAIL: stability: "+label);
        Console.WriteLine("PASS: stability: "+label);
    }

    public static async Task RunAsync()
    {
        Check(SyncApi.NextAfter(200,800,null)==200 && SyncApi.NextAfter(null,null,null)==null,
            "pagination chooses smallest full-page frontier");
        var shop=new Shop { Plan="pro",DeviceLimit=30,Billing="yearly",ExpiresAt=100 };
        LicenseTransactions.ApplyCode(shop,new ActivationCode { Tier="basic",Plan="monthly",Days=30 },200);
        Check(shop.DeviceLimit==10 && shop.Billing=="monthly" && shop.ExpiresAt==200+30*86400L,"downgrade and monthly renewal");
        Check(Money.Egp(3000000000L)==30000000m,"long money totals");

        Check(SessionCalc.TierRate(new Device { HourlyRate=5000 },"سنجل")==5000,"single alias uses base rate");
        Check(!SessionCalc.CanAddItems(new Session(),1000000,5000),"large basket rejected without int overflow");
        var observed=new Device{MultiRate=10000};
        var shortSession=new Session{State="running",StartedAt=100,PlannedMinutes=1,Rate=5000};
        PadPricing.Observe(observed,shortSession,3,100);
        PadPricing.Observe(observed,shortSession,null,109);
        Check(PadPricing.Observe(observed,shortSession,3,112)==null,"missing sample resets timer");
        Check(PadPricing.Observe(observed,shortSession,3,160)==null,"no upgrade at time limit");

        var folder=Path.Combine(Path.GetTempPath(),"ct-stability-"+Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(folder);
        var dbFile=Path.Combine(folder,"test.db");
        var builder=WebApplication.CreateBuilder();
        builder.WebHost.UseUrls("http://127.0.0.1:0");
        builder.Services.AddDbContext<AppDb>(o=>o.UseSqlite("Data Source="+dbFile));
        builder.Services.AddSingleton<DiscoveryRegistry>();
        builder.Services.AddSingleton<DiscoveryService>();
        builder.Services.AddSingleton<LicenseGuard>();
        builder.Services.AddSingleton<ConsoleGateways>();
        builder.Services.AddScoped<AuthService>();
        await using var app=builder.Build();
        var now=Clock.Now;
        int shopId, expiredId, itemId, deviceId, expiredDeviceId, expiredSessionId, shiftId;
        const string ownerToken="ct-owner-fixture-0001",staffToken="ct-staff-fixture-0001",expiredToken="ct-expired-fixture-0001",platformToken="ct-platform-fixture-0001";
        using(var scope=app.Services.CreateScope())
        {
            var db=scope.ServiceProvider.GetRequiredService<AppDb>();
            await db.Database.EnsureCreatedAsync();
            await LicenseSchema.EnsureAsync(db,false);
            await LicenseSchema.EnsureAsync(db,false);
            var a=new Shop{Name="Stability",LicenseKey="FIXTURE-LICENSE-1",Status="active",ExpiresAt=now+86400,Plan="pro",DeviceLimit=30};
            var b=new Shop{Name="Expired",LicenseKey="FIXTURE-LICENSE-2",Status="active",ExpiresAt=now-4*86400,Plan="basic"};
            db.Shops.AddRange(a,b); await db.SaveChangesAsync(); shopId=a.Id;expiredId=b.Id;
            var users=new[]{
                new User{Username="owner_fixture",FullName="Owner",Role="owner",ShopId=shopId},
                new User{Username="staff_fixture",FullName="Staff",Role="cashier",ShopId=shopId,Permissions=Perms.Join(Perms.StaffDefault)},
                new User{Username="expired_fixture",FullName="Expired",Role="owner",ShopId=expiredId},
                new User{Username="platform_fixture",FullName="Platform",Role="platform",ShopId=0}
            };
            db.Users.AddRange(users); await db.SaveChangesAsync();
            var tokens=new[]{ownerToken,staffToken,expiredToken,platformToken};
            for(var i=0;i<users.Length;i++) db.AuthTokens.Add(new AuthToken{UserId=users[i].Id,Token=TokenHash.Of(tokens[i]),ExpiresAt=now+86400});
            var item=new MenuItem {ShopId=shopId,Name="Drink",Price=1000,Stock=100};
            var dev=new Device {ShopId=shopId,Name="Test device",IsVirtual=true,HourlyRate=5000};
            var expDev=new Device {ShopId=expiredId,Name="Expired device",IsVirtual=true,HourlyRate=6000};
            db.MenuItems.Add(item);db.Devices.AddRange(dev,expDev);await db.SaveChangesAsync();
            itemId=item.Id;deviceId=dev.Id;expiredDeviceId=expDev.Id;
            var shift=new Shift {ShopId=shopId,CashierId=users[0].Id,Cashier="Owner",OpenedAt=now,OpeningCash=0};
            var sess=new Session {ShopId=expiredId,DeviceId=expiredDeviceId,StartedAt=now-600,PlannedMinutes=60,Rate=6000,State="running"};
            db.Shifts.Add(shift);db.Sessions.Add(sess);
            db.Settings.Add(new Setting{ShopId=shopId,Key="shopCode",Value="PRIVATE"});
            db.Customers.Add(new Customer{ShopId=shopId,Name="Private customer"});
            for(var i=0;i<420;i++) db.MenuItems.Add(new MenuItem{ShopId=shopId,Name="Menu "+i,Price=100,Stock=1});
            for(var i=0;i<45;i++) db.Invoices.Add(new Invoice{ShopId=shopId,Number="T-"+i,IssuedAt=now,Day=ShopClock.Day(now),DeviceId=deviceId,Total=100});
            db.ActivationCodes.AddRange(
                new ActivationCode{ShopId=shopId,Code="TESTCODE-001",Tier="pro",Plan="monthly",Days=30},
                new ActivationCode{ShopId=shopId,Code="TESTCODE-002",Tier="pro",Plan="monthly",Days=30});
            await db.SaveChangesAsync(); expiredSessionId=sess.Id;shiftId=shift.Id;
        }
        app.Use(Idem.HandleConflictAsync);
        app.UseMiddleware<AuthMiddleware>();
        SessionsApi.Map(app); ShopApi.Map(app); StockApi.Map(app); ShiftApi.Map(app);
        DevicesApi.Map(app); AdvancedSessionsApi.Map(app); PayrollApi.Map(app); OperationsReportApi.Map(app);
        SyncApi.Map(app); PlatformApi.Map(app); LanRelayApi.Map(app); ConsoleApi.Map(app);
        await app.StartAsync();
        try
        {
            using var http=new HttpClient{BaseAddress=new Uri(app.Urls.Single()),Timeout=TimeSpan.FromSeconds(20)};
            async Task<(HttpStatusCode Status,JsonElement Json)> Send(string path,string? token=null,object? body=null,HttpMethod? method=null)
            {
                using var request=new HttpRequestMessage(method ?? (body==null?HttpMethod.Get:HttpMethod.Post),path);
                if(token!=null) request.Headers.Authorization=new("Bearer",token);
                if(body!=null) request.Content=JsonContent.Create(body);
                using var response=await http.SendAsync(request);
                var content=await response.Content.ReadAsStringAsync();
                if(string.IsNullOrWhiteSpace(content)) throw new Exception($"Empty response for {request.Method} {path} ({response.StatusCode})");
                using var doc=JsonDocument.Parse(content);
                return (response.StatusCode,doc.RootElement.Clone());
            }

            var stale=await Send("/api/stock/takes",ownerToken,new {lines=new[]{new{menuItemId=itemId,countedQty=98,expectedQty=97}}});
            Check(stale.Status==HttpStatusCode.Conflict,"stale count cannot overwrite stock");
            var dup=await Send("/api/stock/takes",ownerToken,new {lines=new[]{new{menuItemId=itemId,countedQty=98,expectedQty=100},new{menuItemId=itemId,countedQty=97,expectedQty=100}}});
            Check(dup.Status==HttpStatusCode.BadRequest,"duplicate count rejected");
            var good=await Send("/api/stock/takes",ownerToken,new {lines=new[]{new{menuItemId=itemId,countedQty=98,expectedQty=100}}});
            Check(good.Status==HttpStatusCode.OK,"fresh count committed");
            using(var scope=app.Services.CreateScope())
            {
                var db=scope.ServiceProvider.GetRequiredService<AppDb>();db.TenantId=shopId;
                Check((await db.MenuItems.FindAsync(itemId))!.Stock==98 && await db.StockMoves.CountAsync()==1,"one inventory adjustment");
            }
            var start=await Send($"/api/devices/{deviceId}/session",ownerToken,new {minutes=60});
            Check(start.Status==HttpStatusCode.OK,"start virtual device");
            var sid=start.Json.GetProperty("id").GetInt32();
            var prefix=$"/api/sessions/{sid}";
            var extend=new {minutes=15,requestId=Guid.NewGuid().ToString("D")};
            for(var n=0;n<2;n++)
            {
                var extension=await Send(prefix+"/extend",ownerToken,extend);
                Check(extension.Status==HttpStatusCode.OK && extension.Json.GetProperty("plannedMinutes").GetInt32()==75,"extend exactly once");
            }
            var drink=new {menuItemId=itemId,qty=2,requestId=Guid.NewGuid().ToString("D")};
            for(var n=0;n<2;n++)
            {
                var added=await Send(prefix+"/items",ownerToken,drink);
                Check(added.Status==HttpStatusCode.OK && added.Json.GetProperty("itemsTotal").GetDecimal()==20m,"drink replay charged once");
            }
            var changed=await Send(prefix+"/items",ownerToken,new{menuItemId=itemId,qty=3,drink.requestId});
            Check(changed.Status==HttpStatusCode.Conflict && changed.Json.GetProperty("code").GetString()=="request_conflict","changed quantity under same request ID rejected");
            Check((await Send(prefix+"/items",ownerToken,new{menuItemId=itemId,qty=1,requestId="bad"})).Status==HttpStatusCode.BadRequest,"invalid request ID rejected");
            var staleEdit=await Send($"/api/menu/{itemId}",ownerToken,new{stock=99,expectedStock=98},HttpMethod.Put);
            Check(staleEdit.Status==HttpStatusCode.Conflict,"editing stale stock cannot undo a sale");
            Check((await Send("/api/menu",ownerToken,new{name="Invalid price",price=1.234m})).Status==HttpStatusCode.BadRequest,"fraction of piastre rejected");
            foreach(var invalid in new object[]{new{expectedItemsPiastres=0},new{expectedDeviceId=deviceId+1},new{expectedRatePiastres=4900}})
            {
                var staleBill=await Send(prefix+"/close",ownerToken,invalid);
                Check(staleBill.Status==HttpStatusCode.Conflict && staleBill.Json.GetProperty("code").GetString()=="bill_changed","stale bill must be reviewed");
            }
            var paid=await Send(prefix+"/close",ownerToken,new{paymentMethod="cash",expectedItemsPiastres=2000,expectedRatePiastres=5000,expectedDeviceId=deviceId});
            Check(paid.Status==HttpStatusCode.OK,"updated bill accepted");
            Check((await Send(prefix+"/items",ownerToken,drink)).Status==HttpStatusCode.OK,"late replay after close acknowledges committed order");
            using(var scope=app.Services.CreateScope())
            {
                var db=scope.ServiceProvider.GetRequiredService<AppDb>();db.TenantId=shopId;
                Check((await db.MenuItems.FindAsync(itemId))!.Stock==96 && await db.StockMoves.CountAsync()==2,"drink deducted only once");
            }

            var staffStats=await Send("/api/reports/summary",staffToken);
            Check(staffStats.Status==HttpStatusCode.OK && staffStats.Json.GetProperty("todayTotal").ValueKind==JsonValueKind.Null &&
                  staffStats.Json.GetProperty("todayItems").ValueKind==JsonValueKind.Null &&
                  staffStats.Json.TryGetProperty("shiftDurationSeconds",out _),"cashier sees shift clock without daily revenue");
            var ownerStats=await Send("/api/reports/summary",ownerToken);
            Check(ownerStats.Status==HttpStatusCode.OK && ownerStats.Json.GetProperty("todayItems").GetDecimal()==20m,"drinks included in owner daily report");
            var purchaseLines=new[]{new{menuItemId=itemId,qty=2,unitCost=2.50m}};
            Check((await Send("/api/stock/purchases",ownerToken,new{lines=purchaseLines,paid=5.01m})).Status==HttpStatusCode.BadRequest,"reject purchase overpayment");
            var purchase=new{lines=purchaseLines,paid=0m,requestId=Guid.NewGuid().ToString("D")};
            var returned=new{menuItemId=itemId,qty=1,amount=2.50m,requestId=Guid.NewGuid().ToString("D")};
            for(var n=0;n<2;n++)
            {
                Check((await Send("/api/stock/purchases",ownerToken,purchase)).Status==HttpStatusCode.OK,"purchase retry");
                Check((await Send("/api/stock/returns",ownerToken,returned)).Status==HttpStatusCode.OK,"return retry");
            }
            using(var scope=app.Services.CreateScope())
            {
                var db=scope.ServiceProvider.GetRequiredService<AppDb>();db.TenantId=shopId;
                Check((await db.MenuItems.FindAsync(itemId))!.Stock==97 && await db.StockMoves.CountAsync()==4 &&
                      (await db.Purchases.SingleAsync()).Paid==0,"no duplicate inventory changes and unpaid amount stays zero");
            }

            var initialCash=(await Send($"/api/shifts/{shiftId}",ownerToken)).Json.GetProperty("expectedCash").GetDecimal();
            foreach (var kind in new[]{"pingpong","racing","foosball","pc","billiard","ps4","ps5"}) {
                var station=await Send("/api/devices",ownerToken,new {name="Test "+kind,type=kind,hourlyRate=30,isVirtual=true});
                Check(station.Status==HttpStatusCode.OK && station.Json.GetProperty("type").GetString()==kind, "save station "+kind);
            }
            var cafe1=(await Send("/api/devices",ownerToken,new{name="Cafe A",type="cafe",hourlyRate=0})).Json;
            var cafe2=(await Send("/api/devices",ownerToken,new{name="Cafe B",type="cafe",hourlyRate=50})).Json;
            Check(cafe2.GetProperty("hourlyRate").GetDecimal()==0 && cafe2.GetProperty("online").GetBoolean(),"tables cannot accrue play charges");
            var tableSession=(await Send("/api/devices/"+cafe1.GetProperty("id")+"/session",ownerToken,new{openTime=true})).Json;
            var tablePath="/api/sessions/"+tableSession.GetProperty("id");
            Check(tableSession.GetProperty("rate").GetDecimal()==0 && tableSession.GetProperty("openTime").GetBoolean(),"open table without a tariff");
            Check((await Send(tablePath+"/rate",ownerToken,new{playLabel="عادي",hourlyRate=50})).Status==HttpStatusCode.Conflict,"cannot charge table by time");
            Check((await Send(tablePath+"/transfer",ownerToken,new{targetDeviceId=deviceId})).Status==HttpStatusCode.Conflict,"cannot transfer free time to a console");
            Check((await Send(tablePath+"/items",ownerToken,new{menuItemId=itemId,qty=2,requestId=Guid.NewGuid().ToString()})).Status==HttpStatusCode.OK,"two drinks on a table");
            Check((await Send(tablePath+"/transfer",ownerToken,new{targetDeviceId=cafe2.GetProperty("id").GetInt32()})).Status==HttpStatusCode.OK,"transfer between tables");
            var tableBill=(await Send(tablePath+"/close",ownerToken,new{paymentMethod="wallet"})).Json;
            Check(tableBill.GetProperty("total").GetDecimal()==20 && tableBill.GetProperty("seconds").GetInt32()==0 &&
                tableBill.GetProperty("lines").GetArrayLength()==1,"only drinks on table invoice");
            var found=(await Send("/api/invoices?search=Drink",ownerToken)).Json;
            Check(found.GetArrayLength()==2,"filter invoice lines by product");
            var revenue=(await Send("/api/reports/operations?days=1",ownerToken)).Json;
            Check(revenue.GetProperty("wallet").GetDecimal()==20 && revenue.GetProperty("food").GetDecimal()==40 &&
                revenue.GetProperty("drawer").GetDecimal()==initialCash && initialCash==paid.Json.GetProperty("total").GetDecimal(),"wallet excluded from drawer");
            var staffList=(await Send("/api/payroll",ownerToken)).Json;
            var staffPath="/api/payroll/"+staffList[0].GetProperty("id")+"/attendance";
            var mark=new {date=ShopClock.Day(now),status="absent"};
            Check((await Send(staffPath,staffToken,mark)).Status==HttpStatusCode.Forbidden,"staff cannot edit attendance");
            Check((await Send(staffPath,ownerToken,mark)).Status==HttpStatusCode.OK,"owner can record attendance");
            Check((await Send("/api/payroll",ownerToken)).Json[0].GetProperty("absent").GetInt32()==1,"absence recorded once");

            var expenseId=Guid.NewGuid().ToString("D");
            var expense=new {amount=5,description="fixture",requestId=expenseId};
            Check((await Send($"/api/shifts/{shiftId}/expenses",ownerToken,expense)).Status==HttpStatusCode.OK,"expense recorded");
            Check((await Send($"/api/shifts/{shiftId}/expenses",ownerToken,expense)).Status==HttpStatusCode.OK,"expense replay succeeds");
            var detail=(await Send($"/api/shifts/{shiftId}",ownerToken)).Json;
            Check(detail.GetProperty("expenseTotal").GetDecimal()==5m,"expense not charged twice");
            var closeShift=await Send($"/api/shifts/{shiftId}/close",ownerToken,new {actualCash=0,counts=Array.Empty<object>(),expectedCashPiastres=detail.GetProperty("expectedCashPiastres").GetInt64()});
            Check(closeShift.Status==HttpStatusCode.OK,"empty checklist doesn't block shift close");

            var first=(await Send("/api/invoices?limit=20",ownerToken)).Json;
            var previous=first.EnumerateArray().Last().GetProperty("id").GetInt32();
            var second=(await Send("/api/invoices?limit=20&beforeId="+previous,ownerToken)).Json;
            Check(first.GetArrayLength()==20 && second.GetArrayLength()==20 && second.EnumerateArray().All(x=>x.GetProperty("id").GetInt32()<previous),"invoices page by stable ID");
            int? after=null;long? until=null;var all=new HashSet<int>();
            int pages=0;
            do {
                if(++pages>50) throw new Exception("Sync pagination did not terminate");
                var path="/api/sync/pull?since=0"+(after.HasValue?"&afterId="+after:"")+(until.HasValue?"&until="+until:"");
                var page=await Send(path,staffToken);Check(page.Status==HttpStatusCode.OK,"staff sync page returned");
                Check(page.Json.GetProperty("customers").GetArrayLength()==0 &&
                    page.Json.GetProperty("settings").EnumerateArray().All(x=>x.GetProperty("key").GetString()!="shopCode"),"staff sync hides private data");
                foreach(var row in page.Json.GetProperty("menu").EnumerateArray()) all.Add(row.GetProperty("id").GetInt32());
                until=page.Json.GetProperty("until").GetInt64();
                var next=page.Json.GetProperty("nextAfterId");
                after=next.ValueKind==JsonValueKind.Null?null:next.GetInt32();
            } while(after.HasValue);
            Check(all.Count==421,"sync retrieves every menu row across pages");

            Check((await Send("/api/devices/"+expiredDeviceId+"/session",expiredToken,new {minutes=60})).Status==HttpStatusCode.PaymentRequired,"expired subscription can't start");
            var close=await Send("/api/sessions/"+expiredSessionId+"/close",expiredToken,new {paymentMethod="cash"});
            Check(close.Status==HttpStatusCode.OK,"expired subscription may collect existing session");
            var closeRetry=await Send("/api/sessions/"+expiredSessionId+"/close",expiredToken,new {paymentMethod="cash"});
            Check(closeRetry.Status==HttpStatusCode.OK && closeRetry.Json.GetProperty("id").GetInt32()==close.Json.GetProperty("id").GetInt32(),"close replay returns same invoice");

            var ownerDup=await Send("/api/platform/shops",platformToken,new{name="Duplicate",username=" OWNER_FIXTURE ",password="Test-only-789!"});
            Check(ownerDup.Status==HttpStatusCode.Conflict,"platform checks owner case and whitespace");
            var newShop=await Send("/api/platform/shops",platformToken,new{name="New shop",username=" MiXeD_fixture ",password="Test-only-789!",price=0});
            Check(newShop.Status==HttpStatusCode.OK,"create shop and owner");
            using(var scope=app.Services.CreateScope())
            {
                var db=scope.ServiceProvider.GetRequiredService<AppDb>();
                db.TenantId=newShop.Json.GetProperty("id").GetInt32();
                Check(await db.Users.AnyAsync(u=>u.Username=="mixed_fixture" && u.Role=="owner" && u.ShopId==db.TenantId) &&
                    await db.Settings.AnyAsync(s=>s.Key=="shopCode" && s.Value.Length==6),"platform shop has owner and invitation code");
            }
            var issued=await Send("/api/platform/codes",platformToken,new {shopId,plan="monthly",tier="basic",price=250,paid=false});
            Check(issued.Status==HttpStatusCode.OK,"unpaid code created");
            var codeId=issued.Json.GetProperty("id").GetInt32();
            using(var scope=app.Services.CreateScope())
                Check(await scope.ServiceProvider.GetRequiredService<AppDb>().SubscriptionPayments.CountAsync()==0,"unpaid code is not revenue");
            Check((await Send($"/api/platform/codes/{codeId}/payment",platformToken,new {})).Status==HttpStatusCode.OK,"explicit payment");
            Check((await Send($"/api/platform/codes/{codeId}/revoke",platformToken,new {refunded=false})).Status==HttpStatusCode.Conflict,"paid code can't be silently refunded");
            Check((await Send($"/api/platform/codes/{codeId}/revoke",platformToken,new {refunded=true})).Status==HttpStatusCode.OK,"confirmed refund");
            // Routed cashier sample -> transaction -> ledger, preserving the previous tariff.
            var instance=Guid.NewGuid().ToString();
            int consoleId, runningId;
            using(var scope=app.Services.CreateScope())
            {
                var db=scope.ServiceProvider.GetRequiredService<AppDb>();db.TenantId=shopId;
                var console=new Device{ShopId=shopId,Name="Multi fixture",Type="ps4",RelayKey="fixture",
                    IsVirtual=false,HeartbeatsEnabled=true,HourlyRate=3600,DoubleRate=5400,MultiRate=7200};
                db.Devices.Add(console);await db.SaveChangesAsync();consoleId=console.Id;
                var live=new Session{ShopId=shopId,DeviceId=consoleId,StartedAt=Clock.Now-600,
                    Rate=3600,PlannedMinutes=60,State="running"};
                db.Sessions.Add(live);await db.SaveChangesAsync();runningId=live.Id;
            }
            async Task Poll(int? controllers,bool multiReady=true,bool gameLive=true,string state="unlocked") {
                var reply=await Send($"/api/relay/{consoleId}/poll",staffToken,new {key="fixture",instance,online=true,state,gameLive,controllers,multiReady});
                Check(reply.Status==HttpStatusCode.OK && reply.Json.GetProperty("writer").GetBoolean(),"staff relay heartbeat accepted");
            }
            async Task SetWindow(int age) {
                using var scope=app.Services.CreateScope();
                var db=scope.ServiceProvider.GetRequiredService<AppDb>();db.TenantId=shopId;
                var d=await db.Devices.SingleAsync(x=>x.Id==consoleId);
                d.ControllersAt=Clock.Now-15; d.LastHeartbeatAt=Clock.Now-age;
                await db.SaveChangesAsync();
            }
            async Task<(int Rate,long? Since,int? Pads)> Reading() {
                using var scope=app.Services.CreateScope();
                var db=scope.ServiceProvider.GetRequiredService<AppDb>();db.TenantId=shopId;
                var d=await db.Devices.SingleAsync(x=>x.Id==consoleId);
                return ((await db.Sessions.SingleAsync(x=>x.Id==runningId)).Rate,d.ControllersAt,d.Controllers);
            }
            await Poll(2);
            Check(await Reading()==(3600,null,2),"no automatic double charge for two controllers");
            var diag=await Send($"/api/devices/{consoleId}/diagnostics",ownerToken);
            Check(diag.Status==HttpStatusCode.OK && diag.Json.GetProperty("checks")[0].GetProperty("ok").GetBoolean(),
                "diagnostics show live controller status");
            await Poll(3);await SetWindow(20);await Poll(3);
            Check((await Reading()).Rate==3600,"lost contact resets the qualification window");
            await SetWindow(1);await Poll(4,false);
            Check((await Reading()).Rate==3600,"game-side instability cannot increase the bill");
            await Poll(3,true,false);
            Check(await Reading()==(3600,null,null),"game exit discards pending multi");
            await Poll(3,true,true,"locked");
            Check(await Reading()==(3600,null,null),"locked controller reports ignored");
            await Poll(3);await SetWindow(1);await Poll(4);await Poll(4);await Poll(1);
            Check(await Reading()==(7200,null,1),"multi survives disconnection");
            using(var scope=app.Services.CreateScope())
            {
                var db=scope.ServiceProvider.GetRequiredService<AppDb>();db.TenantId=shopId;
                var live=await db.Sessions.SingleAsync(x=>x.Id==runningId);
                Check(live.RateFromElapsed>=600 && live.RateBaseCharge==live.RateFromElapsed &&
                    SessionCalc.TimeCharge(live,live.StartedAt+live.RateFromElapsed+60)==live.RateBaseCharge+120,
                    "exact old charge retained and only next minute billed at multi");
                Check(await db.Alarms.CountAsync(x=>x.DeviceId==consoleId && x.Type=="auto_rate")==1 &&
                    await db.SessionAudits.CountAsync(x=>x.SessionId==runningId && x.Kind.StartsWith("auto_rate"))==1,
                    "one cashier alarm and audit after repeated polls");
            }
            const string displayToken="ct-integration-test-direct";
            using(var scope=app.Services.CreateScope()){
                var db=scope.ServiceProvider.GetRequiredService<AppDb>();db.TenantId=shopId;
                var d=await db.Devices.SingleAsync(x=>x.Id==consoleId);
                d.RelayKey=null;d.Token=displayToken;d.Controllers=null;d.ControllersAt=null;
                var live=await db.Sessions.SingleAsync(x=>x.Id==runningId);
                SessionCalc.ChangeRate(live,Clock.Now,3600,"سنجل");
                await db.SaveChangesAsync();
            }
            async Task Direct(bool ready) {
                var reply=await Send("/console/events",displayToken,new {status=new {controllers=3, multiReady=ready, state="running",lockInput=false}});
                Check(reply.Status==HttpStatusCode.OK,"direct controller report accepted");
            }
            await Direct(false); await SetWindow(1); await Direct(false);
            Check((await Reading()).Rate==3600,"unstable direct count ignored");
            await Direct(true);
            Check((await Reading()).Rate==7200,"direct report switches tariff");
            // Actual concurrent HTTP calls, each with its own DbContext, same tenant.
            var renewals=await Task.WhenAll(Send("/api/license/redeem",null,new {code="TESTCODE-001"}),Send("/api/license/redeem",null,new {code="TESTCODE-002"}));
            Check(renewals.All(x=>x.Status==HttpStatusCode.OK),"concurrent distinct renewals accepted");
            using(var scope=app.Services.CreateScope())
            {
                var db=scope.ServiceProvider.GetRequiredService<AppDb>();
                var sh=await db.Shops.IgnoreQueryFilters().SingleAsync(x=>x.Id==shopId);
                Check(sh.ExpiresAt==now+61*86400L,"concurrent renewals both add their full period");
            }
        }
        finally
        {
            await app.StopAsync();
            // DbContexts are disposed; SQLite pool may keep temporary handles until process exit.
            Microsoft.Data.Sqlite.SqliteConnection.ClearAllPools();
            try {Directory.Delete(folder,true);}catch(IOException){}
        }
    }
}
