import json, time, urllib.request, urllib.error
from concurrent.futures import ThreadPoolExecutor, as_completed
BASE="http://127.0.0.1:5090"; TOKEN=None
def call(path, body=None):
    data=json.dumps(body).encode() if body is not None else None
    req=urllib.request.Request(BASE+path, data=data, method="POST" if body is not None else "GET")
    req.add_header("Accept","application/json")
    if data is not None: req.add_header("Content-Type","application/json")
    if TOKEN: req.add_header("Authorization","Bearer "+TOKEN)
    try:
        with urllib.request.urlopen(req,timeout=30) as r: return r.status,json.loads(r.read().decode())
    except urllib.error.HTTPError as e:
        try: d=json.loads(e.read().decode())
        except: d={}
        return e.code,d
ts=int(time.time())
_,dd=call("/api/auth/register/owner",{"shopName":"Stock","username":f"s{ts}","password":"Str0ng!Pass9","deviceCount":1000}); TOKEN=dd["token"]
DEV=[]
for i in range(40):
    s,d=call("/api/devices",{"name":f"D{i}","type":"ps4","isVirtual":True}); DEV.append(d["id"])
s,d=call("/api/menu",{"name":"tea","price":1000,"stock":100000,"active":True}); MI=d["id"]
sids=[]
for dev in DEV:
    s,d=call(f"/api/devices/{dev}/session",{"minutes":10})
    if s==200: sids.append(d.get("id"))
s,before=call("/api/menu"); stock0=[m for m in before if m["id"]==MI][0]["stock"]
def sell(sid): call(f"/api/sessions/{sid}/items",{"menuItemId":MI,"qty":1})
with ThreadPoolExecutor(max_workers=40) as ex:
    list(as_completed([ex.submit(sell,sid) for sid in sids]))
s,after=call("/api/menu"); stock1=[m for m in after if m["id"]==MI][0]["stock"]
print(f"=== STOCK INTEGRITY (fresh devices): {len(sids)} concurrent single-unit sales ===")
print(f"stock before={stock0} after={stock1} | decrement={stock0-stock1} | expected={len(sids)} | EXACT={stock0-stock1==len(sids)}")
# revenue integrity: close all, sum invoice totals vs expected (time + 1 tea each)
tot=0
for sid in sids:
    s,d=call(f"/api/sessions/{sid}/close",{"paymentMethod":"cash"})
    if s==200: tot += (d.get("total") or 0)
print(f"closed {len(sids)} sessions | sum invoice totals = {tot} (each = time charge + 1000 tea)")
