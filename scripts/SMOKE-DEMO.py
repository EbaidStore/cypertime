"""Run only against a fresh, disposable DEMO-WINDOWS instance; creates test bills."""
import argparse, json, time, urllib.request, urllib.error
p=argparse.ArgumentParser()
p.add_argument("--confirm-disposable-demo",action="store_true")
args=p.parse_args()
if not args.confirm_disposable_demo:
    raise SystemExit("Refusing: pass --confirm-disposable-demo only on a fresh demo database.")
BASE="http://127.0.0.1:5081"
token=None
def call(path, body=None, *, expected_error=None):
    hdr={"Content-Type":"application/json"}
    if token: hdr["Authorization"]="Bearer "+token
    r=urllib.request.Request(BASE+path,headers=hdr,data=None if body is None else json.dumps(body).encode())
    try:
        with urllib.request.urlopen(r,timeout=15) as response:
            out=json.load(response)
        if expected_error: raise AssertionError("Unexpected successful request "+path)
        return out
    except urllib.error.HTTPError as e:
        if expected_error==e.code: return
        raise RuntimeError(f"{path}: {e.code} {e.read().decode()}") from e
def check(cond, name):
    if not cond: raise AssertionError(name)
    print("PASS:",name)
auth=call("/api/auth/login",{"username":"admin","password":"1234"})
token=auth["token"]
check(auth["shop"]["name"]=="سيبر تايم","demo owner")
# Refuse to touch previously used demo data.
check(not call("/api/sessions/active"),"no active sessions")
check(not call("/api/invoices?limit=1"),"no existing invoices")
check(not call("/api/shifts"),"no existing shifts")
devices=[d for d in call("/api/devices") if d["isVirtual"] and d["session"] is None]
check(len(devices)>=3,"three virtual devices")
call("/api/shifts/open",{"openingCash":100})
a=call(f'/api/devices/{devices[0]["id"]}/session',{"openTime":True,"playerName":"demo"})
check(a["openTime"] and a["plannedMinutes"]==1440,"open-time session")
time.sleep(2)
call(f'/api/sessions/{a["id"]}/rate',{"hourlyRate":80,"playLabel":"مالتي"})
a1=call(f'/api/sessions/{a["id"]}')
check(a1["rate"]==80 and a1["playLabel"]=="مالتي","rate change")
call(f'/api/sessions/{a["id"]}/transfer',{"targetDeviceId":devices[1]["id"]})
a2=call(f'/api/sessions/{a["id"]}')
check(a2["deviceId"]==devices[1]["id"] and a2["rate"]==80,"transfer preserving session and tariff")
b=call(f'/api/devices/{devices[2]["id"]}/session',{"minutes":15})
menu=next(m for m in call("/api/menu") if m["active"] and m["stock"]>0)
call(f'/api/sessions/{a["id"]}/items',{"menuItemId":menu["id"],"qty":1})
a3=call(f'/api/sessions/{a["id"]}')
merged=call(f'/api/sessions/{a["id"]}/merge',{"targetSessionId":b["id"]})
check(merged["itemsTotal"]==a3["itemsTotal"] and merged["mergedTimeCharge"]>=a3["timeCharge"],"merge preserves item and time charges")
call(f'/api/sessions/{a["id"]}/close',{"paymentMethod":"cash","powerAction":"none"},expected_error=409)
bill=call(f'/api/sessions/{b["id"]}/close',{"paymentMethod":"cash","powerAction":"none"})
again=call(f'/api/sessions/{b["id"]}/close',{"paymentMethod":"cash","powerAction":"none"})
check(bill["id"]==again["id"],"close retry does not create duplicate invoice")
print("Demo smoke passed. Test database now contains transactions; do not use it for real work.")
