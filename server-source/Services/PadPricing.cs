namespace CyberCafe.Api.Services;

public static class PadPricing
{
    public const int StableFor = 10;
    public const int MaxGap = 8;
    public record Tier(int Rate, string Label);

    // DoubleRate remains an explicit cashier choice. Never fall back to it.
    public static Tier? TierFor(Device d, int pads) =>
        pads is 3 or 4 && d.MultiRate is int multi && multi > 0
            ? new(multi, "مالتي") : null;

    public static Tier? Observe(Device d, Session? live, int? pads, long now, bool ready=true)
    {
        if (pads is not int count || count is <0 or >4 || d.IsVirtual || d.Type is not ("ps4" or "ps5"))
        {
            d.Controllers=null;
            d.ControllersAt=null;
            return null;
        }
        var previouslyMulti = d.Controllers is 3 or 4;
        d.Controllers=count;
        if (live == null || live.State!="running" || SessionCalc.Remaining(live,now)<=0 ||
            count<3 || d.MultiRate is not >0 || d.MultiRate<=live.Rate)
        {
            d.ControllersAt=null;
            return null;
        }
        if (!previouslyMulti || d.ControllersAt is not long since || since>now || since<live.StartedAt)
        {
            d.ControllersAt=now;
            return null;
        }
        if (!ready || now-since<StableFor) return null;
        return TierFor(d,count);
    }

    // All transports call this inside the shop's billing transaction, before
    // advancing LastHeartbeatAt. Never count disconnected time as stable time.
    public static Tier? Apply(AppDb db, Device d, Session? live, int? count, long now, bool ready)
    {
        if (d.LastHeartbeatAt is not long prior || prior>now || now-prior>MaxGap)
            d.ControllersAt=null;
        var tier=Observe(d,live,count,now,ready);
        if(tier==null || live==null) return null;
        var previous=live.Rate;
        SessionCalc.ChangeRate(live,now,tier.Rate,tier.Label);
        d.ControllersAt=null;
        SessionAudit.Add(db,live,$"auto_rate:pads={count}:{previous}->{tier.Rate}:{tier.Label}");
        db.Alarms.Add(new Alarm { ShopId=d.ShopId, DeviceId=d.Id, DeviceName=d.Name, Type="auto_rate",
            Message=$"اتصل {count} دراعات. اتحوّلت الجلسة مالتي بسعر {Money.Label(tier.Rate)} ج.م/ساعة من دلوقتي", CreatedAt=now });
        return tier;
    }

    public static (int? Count,bool Ready) ReadBeat(string prior,string current)
    {
        var a=prior.Split(' ',StringSplitOptions.RemoveEmptyEntries);
        var b=current.Split(' ',StringSplitOptions.RemoveEmptyEntries);
        if(a.Length!=4 || b.Length!=4 ||
           !uint.TryParse(a[0],out var seq0) || !uint.TryParse(b[0],out var seq1) || seq1<=seq0 ||
           !long.TryParse(a[1],out var t0) || !long.TryParse(b[1],out var t1) ||
           t0<0 || t1<=t0 || t1-t0>MaxGap*1000 ||
           !int.TryParse(b[2],out var n) || n is <0 or >4 || b[3] is not ("0" or "1"))
            return (null,false);
        return (n,n>=3 && b[3]=="1");
    }
}
