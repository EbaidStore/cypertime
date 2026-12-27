#!/usr/bin/env python3
# Clean throughput: each worker owns a unique device (no false device-busy 409s),
# so any non-200 is a genuine failure. Correctness tests (race, dup-close) kept.
import json, time, urllib.request, urllib.error, math
from concurrent.futures import ThreadPoolExecutor, as_completed
BASE="http://127.0.0.1:5090"; TOKEN=None
def call(path, body=None, method=None):
    data=json.dumps(body).encode() if body is not None else None
    m=method or ("POST" if body is not None else "GET")
    req=urllib.request.Request(BASE+path, data=data, method=m)
    req.add_header("Accept","application/json")
    if data is not None: req.add_header("Content-Type","application/json")
    if TOKEN: req.add_header("Authorization","Bearer "+TOKEN)
    t=time.perf_counter()
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status, json.loads(r.read().decode()), (time.perf_counter()-t)*1000
    except urllib.error.HTTPError as e:
        try: d=json.loads(e.read().decode())
        except: d={}
        return e.code, d, (time.perf_counter()-t)*1000
def pctl(xs,q):
    if not xs: return 0.0
    xs=sorted(xs); k=min(len(xs)-1,int(math.ceil(q*len(xs)))-1); return xs[max(0,k)]
ts=int(time.time())
st,dd,_=call("/api/auth/register/owner",{"shopName":"Load Lab2","username":f"own{ts}","password":"Str0ng!Pass9","deviceCount":1000})
assert st==200,dd; TOKEN=dd["token"]
DEV=[]
for i in range(100):
    s,d,_=call("/api/devices",{"name":f"D{i}","type":"ps4","isVirtual":True}); assert s==200,d; DEV.append(d["id"])
s,d,_=call("/api/menu",{"name":"tea","price":1000,"stock":1000000,"active":True}); MI=d["id"]
print(f"setup: {len(DEV)} devices, menu {MI}")
def worker(dev,cycles,lat,errs):
    for _ in range(cycles):
        s,d,ms=call(f"/api/devices/{dev}/session",{"minutes":30}); lat.append(ms)
        if s!=200: errs.append(("start",s,d.get("error"))); continue
        sid=d.get("id") or (d.get("session") or {}).get("id")
        s,d2,ms=call(f"/api/sessions/{sid}/items",{"menuItemId":MI,"qty":1}); lat.append(ms)
        if s!=200: errs.append(("item",s,d2.get("error")))
        s,d3,ms=call(f"/api/sessions/{sid}/close",{"paymentMethod":"cash"}); lat.append(ms)
        if s!=200: errs.append(("close",s,d3.get("error")))
print("\nconc | ops/s | p50ms | p95ms | p99ms | errors/ops")
res={}
for C in [10,20,50,100]:
    lat=[]; errs=[]; cyc=5
    start=time.perf_counter()
    with ThreadPoolExecutor(max_workers=C) as ex:
        fs=[ex.submit(worker,DEV[w],cyc,lat,errs) for w in range(C)]
        for f in as_completed(fs): f.result()
    dur=time.perf_counter()-start; ops=len(lat)
    res[C]=(ops/dur,pctl(lat,.5),pctl(lat,.95),pctl(lat,.99),len(errs),ops)
    print(f"{C:4d} | {ops/dur:6.0f} | {pctl(lat,.5):5.1f} | {pctl(lat,.95):5.1f} | {pctl(lat,.99):6.1f} | {len(errs)}/{ops}")
    if errs: print("   REAL errors:",errs[:3])
print("\nAll throughput ops are full start->sale->close cycles through HTTP+auth+EF+postgres, each on a dedicated device.")
