#!/usr/bin/env python3
"""End-to-end test: a shop server (web or phone) + the payload simulator.

    python3 e2e_test.py --base http://127.0.0.1:5080 --console http://127.0.0.1:34288 \
        --token a91f2c7d4e6b8a0c1d3e5f7092a4b6c8 --user admin --password 1234

Covers: pairing, session start, extend, pad lock, drinks, invoice, and the
dead-man switch (lease lost -> session ends + pad locks + journal entry).
"""
import argparse
import json
import sys
import time
import urllib.error
import urllib.request

PASS, FAIL = "\033[92m✓\033[0m", "\033[91m✗\033[0m"
results = []


def call(base, method, path, body=None, token=None, timeout=10):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(base + path, data=data, method=method)
    req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", "Bearer " + token)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, json.loads(r.read().decode() or "null")
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read().decode() or "null")
    except Exception as e:
        return 0, {"error": str(e)}


def check(name, ok, detail=""):
    results.append((name, ok, detail))
    print(f"  {PASS if ok else FAIL} {name}" + (f" — {detail}" if detail else ""))
    return ok


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", default="http://127.0.0.1:5080")
    ap.add_argument("--console", default="http://127.0.0.1:34288")
    ap.add_argument("--token", default="a91f2c7d4e6b8a0c1d3e5f7092a4b6c8")
    ap.add_argument("--user", default="admin")
    ap.add_argument("--password", default="1234")
    ap.add_argument("--name", default="PS4-SIM")
    ap.add_argument("--skip-lease", action="store_true")
    args = ap.parse_args()

    print(f"\n== {args.base}  ⇄  simulator {args.console}\n")

    st, r = call(args.base, "POST", "/api/auth/login", {"username": args.user, "password": args.password})
    if st != 200:
        # a fresh install has no shop yet: register one, then carry on with those credentials
        import random, string
        args.user = "shop" + "".join(random.choice(string.ascii_lowercase) for _ in range(6))
        args.password = "1234"
        st2, reg = call(args.base, "POST", "/api/auth/register/owner",
                        {"shopName": "محل اختبار", "ownerName": "اختبار", "username": args.user, "password": args.password})
        if st2 == 200:
            r = reg
            st = 200
            print("  (registered a fresh shop: %s)" % args.user)
    if not check("login", st == 200, r.get("error", "")):
        return 1
    tok = r["token"]

    # clean slate: close anything left open from an earlier run
    st, devs = call(args.base, "GET", "/api/devices", token=tok)
    for d in devs or []:
        if d.get("session") and d["session"].get("state") != "closed":
            call(args.base, "POST", f"/api/sessions/{d['session']['id']}/close", {"paymentMethod": "cash"}, tok)
    call(args.console, "POST", "/api/session/stop", {"powerAction": "none"}, token=args.token)

    st, health = call(args.console, "GET", "/api/health")
    check("simulator answers /api/health", st == 200 and health.get("service") == "playtime-guard")

    st, r = call(args.console, "POST", "/api/session/start", {"minutes": 10}, token="wrong-token")
    check("simulator rejects a wrong token", st == 403, f"status {st}")

    st, r = call(args.base, "POST", "/api/devices/pair-found",
                 {"name": args.name, "ip": "127.0.0.1", "port": 34288, "token": args.token}, tok)
    if not check("pair console from discovery", st == 200, r.get("error", "")):
        return 1
    dev = r["id"]

    st, cfg = call(args.console, "GET", "/api/journal", token=args.token)
    paired_url = next((entry.get("detail", "") for entry in reversed(cfg.get("journal", [])) if entry.get("type") == "agent_set"), "")
    initial_seen = r.get("device", {}).get("lastSeenAt")
    check("pairing wrote the agent url into the payload", st == 200 and "/console/events" in paired_url)

    st, s = call(args.base, "POST", f"/api/devices/{dev}/session", {"minutes": 30, "playerName": "اختبار"}, tok)
    if not check("start session from the app", st == 200, s.get("error", "")):
        return 1
    sid = s["id"]
    st, cs = call(args.console, "GET", "/api/status", token=args.token)
    check("payload is running the session", cs.get("state") == "running",
          f"remaining={cs.get('remainingSeconds')}")

    planned = s.get("plannedMinutes")
    check("same duration on the app and the console", cs.get("limitSeconds") == (planned or 0) * 60,
          f"app planned={planned} min, console limit={cs.get('limitSeconds')}s")
    st, s = call(args.base, "POST", f"/api/sessions/{sid}/extend", {"minutes": 15}, tok)
    st, cs = call(args.console, "GET", "/api/status", token=args.token)
    check("extend reaches the payload", st == 200 and cs.get("limitSeconds") == (planned + 15) * 60,
          f"limit={cs.get('limitSeconds')}s for {planned}+15 min")

    st, r = call(args.base, "POST", f"/api/devices/{dev}/lock", {"locked": True}, tok)
    st, cs = call(args.console, "GET", "/api/status", token=args.token)
    check("pad lock reaches the payload", cs.get("lockInput") is True)

    st, menu = call(args.base, "GET", "/api/menu", token=tok)
    seeded_menu = not menu
    if seeded_menu:
        # a brand new shop has no drinks yet: add one so the drink step has something to sell
        call(args.base, "POST", "/api/menu",
             {"name": "بيبسي", "category": "مشروبات باردة", "price": 15, "stock": 24, "lowStockAt": 5}, tok)
        st, menu = call(args.base, "GET", "/api/menu", token=tok)
    st, s = call(args.base, "POST", f"/api/sessions/{sid}/items",
                 {"menuItemId": menu[0]["id"], "qty": 2}, tok)
    check("add drinks to the session", st == 200 and len(s.get("items", [])) == 1 and (s.get("itemsTotal") == 30 if seeded_menu else True),
          f"items={s.get('itemsTotal')}")

    st, inv = call(args.base, "POST", f"/api/sessions/{sid}/close", {"paymentMethod": "cash"}, tok)
    check("close session to an invoice", st == 200 and inv.get("total", 0) > 0,
          f"{inv.get('number')} = {inv.get('total')}")
    st, cs = call(args.console, "GET", "/api/status", token=args.token)
    check("payload stopped and locked the pad", cs.get("state") == "idle" and cs.get("lockInput") is True)

    st, inv2 = call(args.base, "GET", f"/api/invoices/{inv['id']}", token=tok)
    check("invoice stored with its lines", st == 200 and len(inv2.get("lines", [])) >= 2,
          f"{len(inv2.get('lines', []))} lines")

    deadline = time.monotonic() + 23
    fresh = False
    seen = None
    while time.monotonic() < deadline:
        st, devices = call(args.base, "GET", "/api/devices", token=tok)
        d = next((x for x in devices if x["id"] == dev), None) if isinstance(devices, list) else None
        seen = d.get("lastSeenAt") if d else None
        fresh = bool(d and d.get("online") and seen and seen != initial_seen)
        if fresh:
            break
        time.sleep(1)
    check("console shows online from a heartbeat after pairing", fresh, f"lastSeen={seen}")

    # Disconnect = idle payload, not unpairing: heartbeats stop, pairing/session stay.
    st, r = call(args.base, "POST", f"/api/devices/{dev}/disconnect", {}, tok)
    check("disconnect puts the payload in idle mode",
          st == 200 and r.get("heartbeatsEnabled") is False, r.get("error", ""))
    st, devices = call(args.base, "GET", "/api/devices", token=tok)
    dormant = next((x for x in devices if x["id"] == dev), None) if isinstance(devices, list) else None
    dormant_seen = dormant.get("lastSeenAt") if dormant else None
    check("disconnect keeps pairing but marks the device dormant",
          st == 200 and dormant is not None and dormant.get("paired") and
          dormant.get("heartbeatsEnabled") is False and dormant.get("online") is False)

    time.sleep(7)
    st, devices = call(args.base, "GET", "/api/devices", token=tok)
    still = next((x for x in devices if x["id"] == dev), None) if isinstance(devices, list) else None
    check("no heartbeats arrive while dormant",
          still is not None and still.get("lastSeenAt") == dormant_seen,
          f"lastSeen={still.get('lastSeenAt') if still else None}")

    st, r = call(args.base, "POST", f"/api/devices/{dev}/reconnect", {}, tok)
    check("reconnect re-enables the payload",
          st == 200 and r.get("heartbeatsEnabled") is True, r.get("error", ""))
    deadline = time.monotonic() + 12
    revived, seen2 = False, None
    while time.monotonic() < deadline:
        st, devices = call(args.base, "GET", "/api/devices", token=tok)
        d = next((x for x in devices if x["id"] == dev), None) if isinstance(devices, list) else None
        seen2 = d.get("lastSeenAt") if d else None
        revived = bool(d and d.get("heartbeatsEnabled") and d.get("online") and
                       seen2 and seen2 != dormant_seen)
        if revived:
            break
        time.sleep(1)
    check("heartbeats resume after reconnect", revived, f"lastSeen={seen2}")

    if not args.skip_lease:
        st, _ = call(args.console, "POST", "/api/session/start",
                     {"minutes": 10, "leaseSeconds": 4}, token=args.token)
        check("session started straight on the payload", st == 200)
        time.sleep(7)
        st, cs = call(args.console, "GET", "/api/status", token=args.token)
        st, j = call(args.console, "GET", "/api/journal", token=args.token)
        types = [x["type"] for x in j.get("journal", [])]
        check("lease lost ends the session by itself", cs.get("state") == "idle" and cs.get("lockInput") is True)
        check("payload journals lease_lost", "lease_lost" in types, f"journal={types[-3:]}")

    ok = sum(1 for _, p, _ in results if p)
    print(f"\n{ok}/{len(results)} checks passed\n")
    return 0 if ok == len(results) else 1


if __name__ == "__main__":
    sys.exit(main())
