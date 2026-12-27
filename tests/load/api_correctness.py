import json, time, urllib.request, urllib.error
from concurrent.futures import ThreadPoolExecutor, as_completed
BASE="http://127.0.0.1:5090"; TOKEN=None
def call(path, body=None, method=None):
    data=json.dumps(body).encode() if body is not None else None
    m=method or ("POST" if body is not None else "GET")
    req=urllib.request.Request(BASE+path, data=data, method=m); req.add_header("Accept","application/json")
    if data is not None: req.add_header("Content-Type","application/json")
    if TOKEN: req.add_header("Authorization","Bearer "+TOKEN)
    try:
        with urllib.request.urlopen(req, timeout=30) as r: return r.status, json.loads(r.read().decode())
    except urllib.error.HTTPError as e:
        try: d=json.loads(e.read().decode())
        except: d={}
        return e.code, d
ts=int(time.time())
st,dd=call("/api/auth/register/owner",{"shopName":"Corr","username":f"c{ts}","password":"Str0ng!Pass9","deviceCount":1000}); TOKEN=dd["token"]
DEV=[]
for i in range(70):
    s,d=call("/api/devices",{"name":f"D{i}","type":"ps4","isVirtual":True}); DEV.append(d["id"])
s,d=call("/api/menu",{"name":"tea","price":1000,"stock":100000,"active":True}); MI=d["id"]

print("=== RACE: 2 cashiers start SAME idle device simultaneously x50 ===")
dbl=0; rej=0; oks=0
def start1(dev,out):
    s,d=call(f"/api/devices/{dev}/session",{"minutes":10}); out.append(s)
for dev in DEV[:50]:
    out=[]
    with ThreadPoolExecutor(max_workers=2) as ex:
        list(as_completed([ex.submit(start1,dev,out), ex.submit(start1,dev,out)]))
    o=sum(1 for x in out if x==200); r=sum(1 for x in out if x!=200)
    oks+=o; rej+=r
    if o!=1: dbl+=1
print(f"rounds=50 | exactly-one-success={50-dbl}/50 | 200s={oks} | 409-rejected={rej} | DOUBLE_STARTS={dbl}")

print("\n=== DUP CLOSE + DUP INVOICE: 5 concurrent closes of same session x10 ===")
bad=0; revenue_ok=0
for dev in DEV[50:60]:
    s,d=call(f"/api/devices/{dev}/session",{"minutes":10}); sid=d.get("id")
    call(f"/api/sessions/{sid}/items",{"menuItemId":MI,"qty":2})
    inv=[]
    def close1():
        s,d=call(f"/api/sessions/{sid}/close",{"paymentMethod":"cash"}); inv.append(d.get("id"))
    with ThreadPoolExecutor(max_workers=5) as ex:
        list(as_completed([ex.submit(close1) for _ in range(5)]))
    ids=set(i for i in inv if i)
    if len(ids)>1: bad+=1
print(f"sessions=10 | sessions_with_more_than_one_invoice={bad} (must be 0) | distinct invoice ids returned per session all equal = {bad==0}")

print("\n=== STOCK INTEGRITY: 40 concurrent single-unit sales of one item ===")
s,before=call("/api/menu"); stock0=[m for m in before if m["id"]==MI][0]["stock"]
# open 40 sessions then sell 1 unit each concurrently
sids=[]
for dev in DEV[:40]:
    call(f"/api/sessions/close-noop",None)  # noop
for dev in DEV[:40]:
    s,d=call(f"/api/devices/{dev}/session",{"minutes":10})
    if s==200: sids.append(d.get("id"))
def sell(sid): call(f"/api/sessions/{sid}/items",{"menuItemId":MI,"qty":1})
with ThreadPoolExecutor(max_workers=40) as ex:
    list(as_completed([ex.submit(sell,sid) for sid in sids]))
s,after=call("/api/menu"); stock1=[m for m in after if m["id"]==MI][0]["stock"]
print(f"stock before={stock0} after={stock1} | sold concurrently={len(sids)} | decrement={stock0-stock1} | exact={stock0-stock1==len(sids)}")
