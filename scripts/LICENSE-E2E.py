#!/usr/bin/env python3
"""End-to-end licensing test with two real servers (cloud + shop). Linux/WSL lab.

    python3 scripts/LICENSE-E2E.py --server-dll server-source/bin/Release/net8.0/CyberCafe.Api.dll

Starts a CyberTime CLOUD (issues licenses) and a SHOP server (uses them) in temp folders, then checks:
trial, paid code, one-computer binding, tamper detection, offline operation, suspension -> read-only.
"""
import argparse, json, os, shutil, signal, subprocess, sys, tempfile, time, urllib.request, urllib.error

ap = argparse.ArgumentParser()
ap.add_argument('--server-dll', required=True)
a = ap.parse_args()
dll = os.path.abspath(a.server_dll)
content = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(dll))))
work = tempfile.mkdtemp(prefix='ct-license-')
CLOUD, SHOP = 'http://127.0.0.1:5090', 'http://127.0.0.1:5091'
PLATFORM_PASS = 'Platform-Pass-2026-xyz'
procs = {}
fails = 0

def check(name, ok, extra=''):
    global fails
    print(('PASS: ' if ok else 'FAIL: ') + name + (f'  ({extra})' if extra and not ok else '')); fails += 0 if ok else 1

def start(name, port, env):
    d = os.path.join(work, name); os.makedirs(d, exist_ok=True)
    e = dict(os.environ, CYBERCAFE_PORT=str(port), CYBERCAFE_LOOPBACK='1', CYBERCAFE_DB=os.path.join(d, 'db.sqlite'),
             CYBERCAFE_DATA_KEYS=os.path.join(d, 'keys'), **env)
    procs[name] = subprocess.Popen(['dotnet', dll, '--contentRoot', content], env=e, stdout=open(os.path.join(d, 'log'), 'w'), stderr=subprocess.STDOUT)
    for _ in range(60):
        try:
            urllib.request.urlopen(f'http://127.0.0.1:{port}/api/health', timeout=1); return
        except Exception: time.sleep(0.5)
    raise SystemExit(f'{name} did not start')

def stop(name):
    p = procs.pop(name, None)
    if p: p.send_signal(signal.SIGINT); p.wait(timeout=20)

def call(base, path, body=None, token=None, method=None):
    hdr = {'Content-Type': 'application/json'}
    if token: hdr['Authorization'] = 'Bearer ' + token
    req = urllib.request.Request(base + path, headers=hdr, method=method, data=None if body is None else json.dumps(body).encode())
    try:
        with urllib.request.urlopen(req, timeout=30) as r: return r.status, json.loads(r.read() or b'null')
    except urllib.error.HTTPError as e:
        try: return e.code, json.loads(e.read())
        except Exception: return e.code, None

SHOP_ENV = dict(CYBERCAFE_DEMO='1', CYBERCAFE_DEMO_EMPTY='1', CYBERTIME_CLOUD_URL=CLOUD, CYBERTIME_MACHINE_ID='shop-pc-1')
try:
    start('cloud', 5090, dict(CYBERCAFE_PLATFORM_PASSWORD=PLATFORM_PASS))
    start('shop', 5091, SHOP_ENV)
    _, owner = call(SHOP, '/api/auth/login', {'username': 'admin', 'password': '1234'}); t = owner['token']
    _, devs = call(SHOP, '/api/devices', None, t)
    pc = next(d for d in devs if d['isVirtual'])
    _, st = call(SHOP, '/api/license/status')
    check('fresh install is not activated', st['required'] and st['status'] == 'unlicensed', st)
    s, r = call(SHOP, f"/api/devices/{pc['id']}/session", {'minutes': 30}, t)
    check('no license: starting a session is blocked (402)', s == 402 and r.get('code') == 'license', (s, r))

    s, st = call(SHOP, '/api/license/local/activate', {'code': 'TRIAL'})
    check('free trial activates (14 days)', s == 200 and st['status'] == 'trial' and 13 <= st['daysLeft'] <= 14, (s, st))
    s, _ = call(SHOP, f"/api/devices/{pc['id']}/session", {'minutes': 30}, t)
    check('trial: sessions work', s == 200)
    s, st2 = call(SHOP, '/api/license/local/activate', {'code': 'TRIAL'})
    check('trial cannot be restarted on the same computer', st2['expiresAt'] == st['expiresAt'])

    # Tamper: extend the expiry inside license.json by hand
    lic_path = os.path.join(work, 'shop', 'keys', 'license.json')
    lic = json.load(open(lic_path)); payload = json.loads(lic['payload'])
    payload['expiresAt'] += 3650 * 86400; lic['payload'] = json.dumps(payload, separators=(',', ':'))
    stop('cloud')  # offline, so the shop cannot simply re-download a good license
    stop('shop'); json.dump(lic, open(lic_path, 'w')); start('shop', 5091, SHOP_ENV)
    _, owner = call(SHOP, '/api/auth/login', {'username': 'admin', 'password': '1234'}); t = owner['token']
    _, st = call(SHOP, '/api/license/status')
    check('hand-edited license file is detected', st['status'] == 'invalid', st)
    s, _ = call(SHOP, '/api/devices/' + str(pc['id']) + '/session', {'minutes': 30}, t)
    _, sess = call(SHOP, '/api/sessions/active', None, t)
    check('tampered license: login still works, new sessions blocked', s in (402, 409))

    # Back online: the genuine license comes back from the cloud
    start('cloud', 5090, dict(CYBERCAFE_PLATFORM_PASSWORD=PLATFORM_PASS))
    s, st = call(SHOP, '/api/license/local/activate', {'code': 'TRIAL'})
    check('reconnecting restores the genuine license', s == 200 and st['status'] == 'trial', st)

    # Paid code from the platform owner, redeemed from the app's subscription screen
    _, plat = call(CLOUD, '/api/auth/login', {'username': 'platform', 'password': PLATFORM_PASS}); pt = plat['token']
    _, shops = call(CLOUD, '/api/platform/shops', None, pt)
    trial_shop = next(x for x in (shops if isinstance(shops, list) else shops.get('shops', [])) if x.get('plan') == 'trial')
    s, code = call(CLOUD, '/api/platform/codes', {'shopId': trial_shop['id'], 'plan': 'monthly', 'tier': 'pro', 'price': 300}, pt)
    check('platform owner creates a paid code', s == 200 and code['code'].startswith('CYB-'), (s, code))
    s, r = call(SHOP, '/api/license/redeem', {'code': code['code']}, t)
    _, st = call(SHOP, '/api/license/status')
    check('paid code activates PRO and keeps trial days', s == 200 and st['status'] == 'active' and st['plan'] == 'pro' and st['daysLeft'] >= 40, (s, r, st))
    s, r = call(CLOUD, '/api/license/machine-activate', {'code': code['code'], 'machineId': 'AAAAA-BBBBB-CCCCC-DDDDD'})
    check('the same code cannot activate a second computer', s == 409)
    s, r = call(CLOUD, '/api/license/machine-refresh', {'shopId': trial_shop['id'], 'machineId': 'AAAAA-BBBBB-CCCCC-DDDDD'})
    check('another computer cannot pull this shop\'s license', s == 409)
    _, me = call(SHOP, '/api/auth/me', None, t)
    check('app screens see the plan (mirrored into the shop)', me['shop']['plan'] == 'pro', me.get('shop'))

    # Offline days: cloud down, shop restarts and keeps working from the signed file
    stop('cloud'); stop('shop'); start('shop', 5091, SHOP_ENV)
    _, owner = call(SHOP, '/api/auth/login', {'username': 'admin', 'password': '1234'}); t = owner['token']
    _, st = call(SHOP, '/api/license/status')
    check('internet down: shop keeps working on the signed license', st['status'] == 'active' and st['canStartSessions'], st)

    # Suspension on the cloud -> next refresh -> read-only
    start('cloud', 5090, dict(CYBERCAFE_PLATFORM_PASSWORD=PLATFORM_PASS))
    _, plat = call(CLOUD, '/api/auth/login', {'username': 'platform', 'password': PLATFORM_PASS}); pt = plat['token']
    call(CLOUD, f"/api/platform/shops/{trial_shop['id']}/status", {'status': 'suspended'}, pt)
    stop('shop'); start('shop', 5091, SHOP_ENV)   # refresh runs at start
    time.sleep(3)
    _, owner = call(SHOP, '/api/auth/login', {'username': 'admin', 'password': '1234'}); t = owner['token']
    _, st = call(SHOP, '/api/license/status')
    check('suspended on the cloud -> shop goes read-only', st['status'] == 'expired' and not st['canStartSessions'], st)
    _, active = call(SHOP, '/api/sessions/active', None, t)
    open_sessions = [x['session'] for x in active] if isinstance(active, list) else []
    check('the session opened during the trial is still open', len(open_sessions) == 1)
    if open_sessions:
        s, inv = call(SHOP, f"/api/sessions/{open_sessions[0]['id']}/close", {'paymentMethod': 'cash', 'powerAction': 'none'}, t)
        check('read-only still lets the cashier close and bill open sessions', s == 200 and 'number' in inv, (s, inv))
    s, r = call(SHOP, f"/api/devices/{pc['id']}/session", {'minutes': 30}, t)
    check('read-only: new sessions refused with a clear message', s == 402 and 'الاشتراك' in r['error'], (s, r))
finally:
    for n in list(procs): stop(n)
    shutil.rmtree(work, ignore_errors=True)

print('\n' + ('All licensing checks passed.' if fails == 0 else f'{fails} licensing check(s) FAILED.'))
sys.exit(1 if fails else 0)
