namespace CyberCafe.Api;

public static class Dto
{
    public static object User(User u) => new
    {
        id = u.Id,
        shopId = u.ShopId,
        username = u.Username,
        fullName = u.FullName,
        role = u.Role,
        active = u.Active,
        permissions = u.Role == "owner" ? Services.Perms.All : Services.Perms.Parse(u.Permissions)
    };

    public static object Shop(Shop s) => new
    {
        id = s.Id,
        name = s.Name,
        ownerName = s.OwnerName,
        phone = s.Phone,
        plan = s.Plan,
        billing = s.Billing,
        status = s.Status,
        deviceLimit = s.DeviceLimit,
        archived = s.Status == "archived",
        expiresAt = Clock.Iso(s.ExpiresAt),
        createdAt = Clock.Iso(s.CreatedAt),
        notes = s.Notes,
        expired = s.ExpiresAt > 0 && s.ExpiresAt < Clock.Now,
        daysLeft = s.ExpiresAt == 0 ? (int?)null : (int)Math.Ceiling((s.ExpiresAt - Clock.Now) / 86400.0)
    };

    public static object Device(Device d, Session? s, long now) => new
    {
        id = d.Id,
        name = d.Name,
        type = d.Type,
        ip = d.Ip,
        port = d.Port,
        tokenHint = d.TokenHint,
        paired = d.PairedAt != null,
        relay = d.RelayKey != null,
        isVirtual = d.IsVirtual,
        // Real PS consoles are "connected" only while the local agent keeps reporting them (fresh
        // heartbeat within 60s); billiards is always on; PCs and virtual devices keep their raw flag.
        online = d.Type is "billiard" or "pingpong" or "cafe" or "racing" or "foosball" || (d.Type == "pc" && d.IsVirtual) ? true
            : d.IsVirtual ? d.Online
            : (d.Type == "ps4" || d.Type == "ps5")
                ? Api.LanRelayApi.Connected(d, now)
                : d.Online,
        heartbeatsEnabled = d.HeartbeatsEnabled,
        consoleState = d.ConsoleState,
        lastSeenAt = Clock.Iso(d.LastSeenAt),
        lastHeartbeatAt = Clock.Iso(d.LastHeartbeatAt),
        heartbeatFresh = !d.IsVirtual && d.HeartbeatsEnabled && d.LastHeartbeatAt is long hb && now - hb <= 45 && now >= hb,
        lastError = d.LastError,
        hourlyRate = Money.Egp(d.HourlyRate),
        doubleRate = d.DoubleRate is int dr ? Money.Egp(dr) : (decimal?)null,
        multiRate = d.MultiRate is int mr ? Money.Egp(mr) : (decimal?)null,
        controllers = !d.IsVirtual && d.HeartbeatsEnabled && d.LastHeartbeatAt is long cb && now >= cb && now - cb <= Services.PadPricing.MaxGap ? d.Controllers : null,
        defaultMinutes = d.DefaultMinutes,
        active = d.Active,
        sortOrder = d.SortOrder,
        notes = d.Notes,
        padLocked = d.IsVirtual ? d.PadLocked > 0 : InputLockReport.Fresh(d,now) == "locked",
        inputLockStatus = InputLockReport.Fresh(d,now),
        controlPending = d.RelayKey!=null && s?.State=="running" && SessionCalc.Remaining(s,now)>0 && InputLockReport.Fresh(d,now)!="unlocked",
        controlConfirmed = d.IsVirtual || (s?.State=="running" && SessionCalc.Remaining(s,now)>0
                ? InputLockReport.Fresh(d,now)=="unlocked" : InputLockReport.Fresh(d,now)=="locked"),
        inputLockReportedAt = Clock.Iso(d.InputLockReportedAt),
        autoLock = d.AutoLock,
        session = s == null ? null : Session(s, now)
    };

    public static object Session(Session s, long now)
    {
        var time = SessionCalc.TimeCharge(s, now);
        var items = SessionCalc.ItemsTotal(s);
        return new
        {
            id = s.Id,
            deviceId = s.DeviceId,
            playerName = s.PlayerName,
            state = s.State,
            startedAt = Clock.Iso(s.StartedAt),
            endedAt = Clock.Iso(s.EndedAt),
            plannedMinutes = s.PlannedMinutes,
            rate = Money.Egp(s.Rate),
            openTime = s.OpenTime,
            playLabel = s.PlayLabel,
            rateFromElapsed = s.RateFromElapsed,
            rateBaseCharge = Money.Egp(s.RateBaseCharge),
            mergedTimeCharge = Money.Egp(s.MergedTimeCharge),
            mergedSeconds = s.MergedSeconds,
            mergedIntoSessionId = s.MergedIntoSessionId,
            mode = s.Mode,
            scope = s.Scope,
            elapsedSeconds = SessionCalc.OwnBillableSeconds(s, now),
            billableSeconds = SessionCalc.BillableSeconds(s, now),
            serverTime = now,
            remainingSeconds = SessionCalc.Remaining(s, now),
            timeCharge = Money.Egp(time),
            itemsTotal = Money.Egp(items),
            total = Money.Egp(time + items),
            expired = SessionCalc.Remaining(s, now) == 0,
            openedBy = s.OpenedBy,
            invoiceId = s.InvoiceId,
            items = s.Items.OrderBy(i => i.Id).Select(i => new
            {
                id = i.Id,
                menuItemId = i.MenuItemId,
                name = i.Name,
                qty = i.Qty,
                unitPrice = Money.Egp(i.UnitPrice),
                total = Money.Egp(i.UnitPrice * i.Qty),
                addedAt = Clock.Iso(i.AddedAt)
            }).ToList()
        };
    }

    public static object MenuItem(MenuItem m) => new
    {
        id = m.Id,
        name = m.Name,
        category = m.Category,
        price = Money.Egp(m.Price),
        stock = m.Stock,
        lowStockAt = m.LowStockAt,
        active = m.Active,
        emoji = m.Emoji,
        image = m.Image,
        sortOrder = m.SortOrder,
        low = m.Stock <= m.LowStockAt
    };

    public static object Invoice(Invoice i) => new
    {
        id = i.Id,
        number = i.Number,
        deviceId = i.DeviceId,
        deviceName = i.DeviceName,
        sessionId = i.SessionId,
        shiftId = i.ShiftId,
        customerId = i.CustomerId,
        deferredPaid = Money.Egp(i.DeferredPaid),
        prepaidMinutes = i.PrepaidSeconds / 60m,
        issuedAt = Clock.Iso(i.IssuedAt),
        day = i.Day,
        seconds = i.Seconds,
        timeAmount = Money.Egp(i.TimeAmount),
        itemsAmount = Money.Egp(i.ItemsAmount),
        total = Money.Egp(i.Total),
        paymentMethod = i.PaymentMethod,
        cashierName = i.CashierName,
        playerName = i.PlayerName,
        lines = i.Lines.OrderBy(l => l.Id).Select(l => new
        {
            description = l.Description,
            qty = l.Qty,
            unitPrice = Money.Egp(l.UnitPrice),
            total = Money.Egp(l.Total)
        }).ToList()
    };

    public static object Alarm(Alarm a) => new
    {
        id = a.Id,
        deviceId = a.DeviceId,
        deviceName = a.DeviceName,
        type = a.Type,
        message = a.Message,
        createdAt = Clock.Iso(a.CreatedAt),
        resolvedAt = Clock.Iso(a.ResolvedAt),
        acked = a.Acked
    };
}
