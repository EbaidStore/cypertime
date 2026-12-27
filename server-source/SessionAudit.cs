using CyberCafe.Api.Services;
using Microsoft.EntityFrameworkCore;
namespace CyberCafe.Api;

public class SessionAudit : ITenantEntity
{
    public int Id {get;set;}
    public int ShopId {get;set;}
    public int SessionId {get;set;}
    public string Kind {get;set;} = "";
    public int? ActorId {get;set;}
    public string Actor {get;set;} = "";
    public int? Minutes {get;set;}
    public long At {get;set;}
    public static void Add(AppDb db, Session session, string kind, HttpContext? ctx = null, int? minutes = null) =>
        db.SessionAudits.Add(new SessionAudit { ShopId = session.ShopId, SessionId = session.Id, Kind = kind,
            ActorId = ctx?.Current().Id, Actor = ctx?.Current().FullName ?? "السيستم", At = Clock.Now, Minutes = minutes });
}
