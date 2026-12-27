using Microsoft.EntityFrameworkCore;

namespace CyberCafe.Api;

public class AppDb : DbContext
{
    public AppDb(DbContextOptions<AppDb> options) : base(options) { }

    /// <summary>Shop of the signed-in user. 0 = platform owner (cross-shop queries use IgnoreQueryFilters).</summary>
    public int TenantId { get; set; }

    public DbSet<Shop> Shops => Set<Shop>();
    public DbSet<IdempotencyKey> IdempotencyKeys => Set<IdempotencyKey>();
    public DbSet<User> Users => Set<User>();
    public DbSet<Device> Devices => Set<Device>();
    public DbSet<Session> Sessions => Set<Session>();
    public DbSet<SessionItem> SessionItems => Set<SessionItem>();
    public DbSet<MenuItem> MenuItems => Set<MenuItem>();
    public DbSet<Invoice> Invoices => Set<Invoice>();
    public DbSet<InvoiceLine> InvoiceLines => Set<InvoiceLine>();
    public DbSet<Alarm> Alarms => Set<Alarm>();
    public DbSet<ConsoleEvent> ConsoleEvents => Set<ConsoleEvent>();
    public DbSet<AuthToken> AuthTokens => Set<AuthToken>();
    public DbSet<Setting> Settings => Set<Setting>();
    public DbSet<SimCommand> SimCommands => Set<SimCommand>();
    public DbSet<SimConsole> SimConsoles => Set<SimConsole>();
    public DbSet<ActivationCode> ActivationCodes => Set<ActivationCode>();
    public DbSet<SubscriptionPayment> SubscriptionPayments => Set<SubscriptionPayment>();
    public DbSet<Supplier> Suppliers => Set<Supplier>();
    public DbSet<Purchase> Purchases => Set<Purchase>();
    public DbSet<StockTake> StockTakes => Set<StockTake>();
    public DbSet<StockMove> StockMoves => Set<StockMove>();

    public DbSet<Customer> Customers => Set<Customer>();
    public DbSet<CustomerMove> CustomerMoves => Set<CustomerMove>();
    public DbSet<WifiVoucher> WifiVouchers => Set<WifiVoucher>();
    public DbSet<CafePass> CafePasses => Set<CafePass>();
    public DbSet<CafeOrder> CafeOrders => Set<CafeOrder>();
    public DbSet<SessionAudit> SessionAudits => Set<SessionAudit>();
    public DbSet<PayrollMove> PayrollMoves => Set<PayrollMove>();
    public DbSet<Booking> Bookings => Set<Booking>();
    public DbSet<Shift> Shifts => Set<Shift>();
    public DbSet<ShiftExpense> ShiftExpenses => Set<ShiftExpense>();
    public DbSet<CountItem> CountItems => Set<CountItem>();
    public DbSet<ShiftCount> ShiftCounts => Set<ShiftCount>();

    protected override void OnModelCreating(ModelBuilder b)
    {
        b.Entity<SimCommand>().HasIndex(c => new { c.ConsoleId, c.State, c.ExpiresAt });
        b.Entity<SimCommand>().HasIndex(c => c.ConsoleId).IsUnique()
            .HasFilter("\"State\" IN ('pending', 'claimed')");
        b.Entity<User>().HasIndex(u => u.Username).IsUnique();
        b.Entity<Device>().HasIndex(d => new { d.ShopId, d.Name }).IsUnique();
        b.Entity<Setting>().HasKey(s => new { s.ShopId, s.Key });
        b.Entity<AuthToken>().HasIndex(t => t.Token).IsUnique();
        b.Entity<SubscriptionPayment>().HasIndex(p => p.CreatedAt);
        b.Entity<Purchase>().HasMany(p => p.Lines).WithOne().HasForeignKey(l => l.PurchaseId).OnDelete(DeleteBehavior.Cascade);
        b.Entity<StockTake>().HasMany(t => t.Lines).WithOne().HasForeignKey(l => l.StockTakeId).OnDelete(DeleteBehavior.Cascade);
        b.Entity<StockMove>().HasIndex(m => new { m.ShopId, m.MenuItemId, m.CreatedAt });

        b.Entity<Shift>().HasIndex(x => x.ShopId).IsUnique().HasFilter("\"ClosedAt\" IS NULL");
        b.Entity<Invoice>().HasIndex(x => new { x.ShopId, x.ShiftId });
        b.Entity<Customer>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<CustomerMove>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<CustomerMove>().HasIndex(x => new { x.ShopId, x.RequestId }).IsUnique();
        b.Entity<WifiVoucher>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<WifiVoucher>().HasIndex(x => new { x.ShopId, x.InvoiceId }).IsUnique();
        b.Entity<CafePass>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<CafePass>().HasIndex(x => x.Hash).IsUnique();
        b.Entity<CafeOrder>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<CafeOrder>().HasIndex(x => new { x.SessionId, x.RequestId }).IsUnique();
        b.Entity<SessionAudit>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<SessionAudit>().HasIndex(x => new { x.ShopId, x.SessionId });
        b.Entity<PayrollMove>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<PayrollMove>().HasIndex(x => new { x.ShopId, x.RequestId }).IsUnique();
        b.Entity<Booking>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<Booking>().HasIndex(x => new {x.ShopId, x.DeviceId, x.StartAt});
        b.Entity<Shift>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<ShiftExpense>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<CountItem>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<ShiftCount>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<Shop>().HasQueryFilter(x => x.Id == TenantId);
        b.Entity<User>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<Device>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<Session>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<MenuItem>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<Invoice>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<Alarm>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<ConsoleEvent>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<IdempotencyKey>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<IdempotencyKey>().HasIndex(x => new { x.ShopId, x.RequestId }).IsUnique();
        b.Entity<Setting>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<Supplier>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<Purchase>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<StockTake>().HasQueryFilter(x => x.ShopId == TenantId);
        b.Entity<StockMove>().HasQueryFilter(x => x.ShopId == TenantId);

        b.Entity<Session>()
            .HasMany(s => s.Items)
            .WithOne()
            .HasForeignKey(i => i.SessionId)
            .OnDelete(DeleteBehavior.Cascade);
        b.Entity<Session>().HasIndex(s => s.DeviceId);
        b.Entity<Invoice>()
            .HasMany(i => i.Lines)
            .WithOne()
            .HasForeignKey(l => l.InvoiceId)
            .OnDelete(DeleteBehavior.Cascade);
        b.Entity<Invoice>().HasIndex(i => i.Day);
        b.Entity<Alarm>().HasIndex(a => a.CreatedAt);
        b.Entity<ConsoleEvent>().HasIndex(e => e.At);
    }

    private void Stamp()
    {
        var now = Clock.Now;
        foreach (var entry in ChangeTracker.Entries())
        {
            if (entry.State == EntityState.Added && entry.Entity is ITenantEntity t && t.ShopId == 0)
                t.ShopId = TenantId;
            // Stamp sync version on create and update so clients can pull only what changed.
            if ((entry.State == EntityState.Added || entry.State == EntityState.Modified)
                && entry.Entity is ISyncable sy)
                sy.UpdatedAt = now;
        }
    }

    public override int SaveChanges()
    {
        Stamp();
        return base.SaveChanges();
    }

    public override Task<int> SaveChangesAsync(CancellationToken cancellationToken = default)
    {
        Stamp();
        return base.SaveChangesAsync(cancellationToken);
    }
}
