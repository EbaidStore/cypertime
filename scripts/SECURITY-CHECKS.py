#!/usr/bin/env python3
"""Attack-style checks against a DISPOSABLE demo server (DEMO-WINDOWS / port 5081).
Run after SMOKE-DEMO.py:  python scripts/SECURITY-CHECKS.py --confirm-disposable-demo"""
import base64, json, sys, urllib.request, urllib.error

BASE = "http://127.0.0.1:5081"
if "--confirm-disposable-demo" not in sys.argv:
    sys.exit("Refusing: pass --confirm-disposable-demo (this creates users and locks accounts).")
fails = 0

def call(path, body=None, token=None, method=None, headers=None):
    hdr = {"Content-Type": "application/json", **(headers or {})}
    if token: hdr["Authorization"] = "Bearer " + token
    req = urllib.request.Request(BASE + path, headers=hdr, method=method,
                                 data=None if body is None else json.dumps(body).encode())
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            raw = r.read(); return r.status, (json.loads(raw) if raw[:1] in (b"{", b"[") else raw.decode()), dict(r.headers)
    except urllib.error.HTTPError as e:
        raw = e.read()
        try: data = json.loads(raw)
        except Exception: data = raw.decode(errors="replace")
        return e.code, data, dict(e.headers)

def check(name, ok):
    global fails
    print(("PASS: " if ok else "FAIL: ") + name)
    fails += 0 if ok else 1

s, owner, _ = call("/api/auth/login", {"username": "admin", "password": "1234"})
check("owner can log in", s == 200)
ot = owner["token"]

# Privilege escalation: a staff manager (non-owner) must not create or promote owners.
s, u, _ = call("/api/users", {"username": "mgr1", "password": "Mgr-pass-2026", "fullName": "مدير وردية",
                             "role": "cashier", "permissions": ["sessions", "staff"]}, ot)
check("owner creates staff manager", s == 200)
s, mgr, _ = call("/api/auth/login", {"username": "mgr1", "password": "Mgr-pass-2026"})
mt = mgr["token"]
s, _, _ = call("/api/users", {"username": "evil", "password": "Evil-pass-2026", "role": "owner"}, mt)
check("staff manager cannot create an owner", s == 403)
s, _, _ = call(f"/api/users/{u['id']}", {"role": "owner"}, mt, method="PUT")
check("staff manager cannot promote self to owner", s in (403, 409))
s, _, _ = call("/api/users", {"username": "evil2", "password": "Evil-pass-2026", "role": "cashier", "permissions": ["revenue", "settings"]}, mt)
check("staff manager cannot grant permissions they lack", s == 403)
s, users, _ = call("/api/users", None, ot)
owner_id = next(x["id"] for x in users if x["role"] == "owner")
s, _, _ = call(f"/api/users/{owner_id}", {"password": "Hijack-pass-2026"}, mt, method="PUT")
check("staff manager cannot change the owner password", s == 403)

# Password policy
s, _, _ = call("/api/users", {"username": "weak1", "password": "1234", "role": "cashier"}, ot)
check("4-character passwords rejected", s == 400)

# Tokens: hashed at rest, so the raw token must not appear in the database dump through any API.
s, devs, _ = call("/api/auth/devices", None, ot)
check("session list does not expose tokens", s == 200 and ot not in json.dumps(devs))

# Open-route prefix bypass
s, _, _ = call("/api/auth/login-x/../../users")
check("no prefix bypass on open routes", s in (401, 404))
s, _, _ = call("/api/auth/loginzzz")
check("prefix of an open route is still protected", s == 401)

# License signatures are ECDSA (cannot be forged with a shared secret)
s, pem, _ = call("/api/license/public-key")
check("license public key published", s == 200 and "BEGIN PUBLIC KEY" in pem)
s, lic, _ = call("/api/license/check", {"licenseKey": "CYBER-TIME-0001-0001-0001-0001"})
check("license check signs with ES256", s == 200 and lic.get("signatureAlg") == "ES256" and len(base64.b64decode(lic["signature"])) == 64)

# CORS closed by default
s, _, h = call("/api/health", headers={"Origin": "https://evil.example"})
check("no CORS grant to unknown sites", "Access-Control-Allow-Origin" not in h)

# Brute force: per-IP lockout / rate limit on login
codes = [call("/api/auth/login", {"username": f"ghost{i}", "password": "wrong-password"})[0] for i in range(16)]
check("login brute force gets throttled (429)", 429 in codes)

print("\n" + ("All security checks passed." if fails == 0 else f"{fails} security check(s) FAILED."))
sys.exit(1 if fails else 0)
