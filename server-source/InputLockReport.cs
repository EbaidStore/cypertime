using System.Text.Json;
namespace CyberCafe.Api;

/// <summary>Fresh device-reported interception, not synthetic timer state or a hardware attestation.</summary>
public sealed record InputLockReport(string State,string Requested,string Source,bool Acknowledged,long Samples)
{
    static string S(JsonElement x,string key) => x.ValueKind==JsonValueKind.Object&&x.TryGetProperty(key,out var a)&&a.ValueKind==JsonValueKind.String?a.GetString()??"":"";
    static bool B(JsonElement x,string key) => x.ValueKind==JsonValueKind.Object&&x.TryGetProperty(key,out var a)&&a.ValueKind==JsonValueKind.True;
    public static InputLockReport Read(JsonElement body)
    {
        if(body.ValueKind!=JsonValueKind.Object||!body.TryGetProperty("inputGate",out var g)||g.ValueKind!=JsonValueKind.Object)
            return new("unknown","unknown","none",false,0);
        var requested=S(g,"requested");if(requested!="locked"&&requested!="unlocked")requested="unknown";
        var applied=S(g,"applied");var source=S(g,"source");
        if(!B(g,"armed"))return new("unarmed",requested,"none",false,0);
        if(!B(g,"acknowledged")||!g.TryGetProperty("samples",out var count)||count.ValueKind!=JsonValueKind.Number||!count.TryGetInt64(out long samples)||samples<=0||
           (applied!="locked"&&applied!="unlocked")||applied!=requested)
            return new("unknown",requested,"none",false,0);
        var platform=S(body,"platform");
        if(platform=="ps4"&&source=="ps4-hook")return new(applied,requested,source,true,samples);
        if(platform=="ps4"&&source=="ps4-freeze")return new(applied,requested,source,true,samples);
        if(platform=="ps5"&&source=="ps5-freeze")return new(applied,requested,source,true,samples);
        if(platform=="linux-test"&&(source=="linux-test"||source=="linux-freeze"))return new("lab-"+applied,requested,source,true,samples);
        return new("unknown",requested,"none",false,0);
    }
    public static string Fresh(Device d,long now)
    {
        if(d.IsVirtual)return "manual";
        if(!d.Online||d.PairedAt==null||!d.HeartbeatsEnabled||d.InputLockReportedAt is not long t||t>now||now-t>45)return "unknown";
        return d.InputLockState??"unknown";
    }
}
