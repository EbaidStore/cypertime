#!/usr/bin/env python3
"""End-to-end test of one-click linking WITHOUT a PlayStation (Linux lab).

A fake payload loader (like elfldr / GoldHEN BinLoader) listens on the "console" address. When the CyberTime
server hands it the payload, it starts the real Linux build of the payload. The test then checks that the
server paired the device, heartbeats arrive, a session drives the console timer, and that killing the payload
(simulated reboot) raises an alarm and the server relaunches it automatically.

Setup (Linux, root): two private addresses on loopback, e.g.
    ip addr add 10.77.0.1/24 dev lo; ip addr add 10.77.0.2/24 dev lo
Server: LAN lab mode on 10.77.0.1:5082 (see README). Then:
    python3 tests/auto_link_e2e.py --server http://10.77.0.1:5082 --console 10.77.0.2 --password <lab password>
"""
import argparse, json, os, socket, subprocess, sys, tempfile, threading, time, urllib.request, urllib.error

ap = argparse.ArgumentParser()
ap.add_argument('--server', required=True)
ap.add_argument('--console', required=True)
ap.add_argument('--password', required=True)
ap.add_argument('--payload', default=os.path.join(os.path.dirname(__file__), '..', 'build', 'playtime-guard-linux-test'))
ap.add_argument('--relaunch-wait', type=int, default=0, help='seconds to wait for automatic relaunch (needs >=120)')
a = ap.parse_args()
fails = 0
cfg_dir = tempfile.mkdtemp(prefix='ct-console-')
cfg = os.path.join(cfg_dir, 'lan.json')
proc = {'p': None}
launches = []

def check(name, ok):
    global fails
    print(('PASS: ' if ok else 'FAIL: ') + name); fails += 0 if ok else 1

def start_payload():
    if proc['p'] and proc['p'].poll() is None: return
    proc['p'] = subprocess.Popen([a.payload, '--config', cfg, '--lan'], stdout=open(cfg + '.screen', 'a'), stderr=subprocess.DEVNULL)

def loader():
    srv = socket.socket(); srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind((a.console, 9021)); srv.listen(4)
    while True:
        c, _ = srv.accept(); data = b''
        while True:
            chunk = c.recv(65536)
            if not chunk: break
            data += chunk
        c.close()
        launches.append(len(data))
        if data[:4] == b'\x7fELF': start_payload()

threading.Thread(target=loader, daemon=True).start()

def device(did, t):
    s, d = call(f'/api/devices/{did}', None, t)
    return (d or {}).get('device') or {}

def call(path, body=None, token=None, method=None):
    hdr = {'Content-Type': 'application/json'}
    if token: hdr['Authorization'] = 'Bearer ' + token
    req = urllib.request.Request(a.server + path, headers=hdr, method=method, data=None if body is None else json.dumps(body).encode())
    try:
        with urllib.request.urlopen(req, timeout=60) as r: return r.status, json.loads(r.read() or b'null')
    except urllib.error.HTTPError as e:
        try: return e.code, json.loads(e.read())
        except Exception: return e.code, None

try:
    s, auth = call('/api/auth/login', {'username': 'admin', 'password': a.password})
    t = auth['token']
    s, dev = call('/api/devices', {'name': f'PS4-LAB-{int(time.time())%100000}', 'type': 'ps4', 'hourlyRate': 25, 'defaultMinutes': 60}, t)
    check('create console device', s == 200)
    did = dev['id']
    s, _ = call(f'/api/devices/{did}/link/config', {'ip': a.console, 'port': 34288}, t, 'PUT')
    check('save console address', s == 200)

    s, res = call(f'/api/devices/{did}/link/auto', {}, t)
    check('one-click link: payload sent to loader', len(launches) == 1 and launches[0] > 1000)
    if s == 409 and res and 'توكن' in (res.get('error') or ''):
        # A real PS4 hands the token over GoldHEN FTP (lan.json). The lab has no FTP, so pass it like the manual fallback.
        token = json.load(open(cfg))['token']
        call(f'/api/devices/{did}/link/config', {'ip': a.console, 'port': 34288, 'token': token}, t, 'PUT')
        s, res = call(f'/api/devices/{did}/link/auto', {}, t)
    check('one-click link: paired', s == 200 and res and res.get('configured') is True)
    if s != 200: print('   server said:', s, res)

    online = False
    for _ in range(20):
        d = device(did, t)
        if d.get('online'): online = True; break
        time.sleep(1)
    check('heartbeats arrive, device online', online)
    if not online: print('   device:', {k: d.get(k) for k in ('online','heartbeatFresh','lastHeartbeatAt','consoleState','paired')})

    s, _ = call(f'/api/devices/{did}/session', {'minutes': 30, 'mode': 'session', 'scope': 'session'}, t)
    check('start session on linked console', s == 200)
    state = None
    for _ in range(15):
        state = device(did, t).get('consoleState')
        if state == 'running': break
        time.sleep(1)
    check('console timer running', state == 'running')
    if state != 'running': print('   state:', state)

    s, _ = call(f'/api/devices/{did}/link/auto', {}, t)
    check('second auto-link while busy is refused', s == 409)

    # --- 3 controllers plugged in -> session switches to MULTI automatically ---
    call(f'/api/devices/{did}', {'doubleRate': 35, 'multiRate': 50}, t, 'PUT')
    pads = {'n': 3, 'on': True}
    def pad_writer():
        while pads['on']:
            open(cfg + '.input-pads', 'w').write(f"CTP1 {pads['n']} {int(time.monotonic() * 1000)}\n"); time.sleep(0.4)
    threading.Thread(target=pad_writer, daemon=True).start()
    rate = None
    for _ in range(40):
        sess = device(did, t).get('session') or {}
        rate = sess.get('rate')
        if rate == 50: break
        time.sleep(1)
    check('3 controllers -> session switched to multi rate automatically', rate == 50)
    check('cashier sees the controller count', device(did, t).get('controllers') == 3)
    pads['n'] = 1; time.sleep(16)
    check('unplugging controllers does not lower the price', (device(did, t).get('session') or {}).get('rate') == 50)
    screen = open(cfg + '.screen').read()
    check('mode change shown on the TV', 'مالتي' in screen)
    pads['on'] = False

    # --- close: the bill is shown on the TV ---
    sid = (device(did, t).get('session') or {}).get('id')
    s, inv = call(f'/api/sessions/{sid}/close', {'paymentMethod': 'cash', 'powerAction': 'none'}, t)
    check('close session', s == 200)
    time.sleep(2)
    check('bill shown on the TV after closing', 'فاتورة' in open(cfg + '.screen').read() and 'الإجمالي' in open(cfg + '.screen').read())
    st = json.load(urllib.request.urlopen(urllib.request.Request(f'http://{a.console}:34288/api/status',
          headers={'Authorization': 'Bearer ' + json.load(open(cfg))['token']}), timeout=5))
    check('after closing, console is locked (idle)', st['state'] == 'idle')

    # --- open time on a real console ---
    s, os_ = call(f'/api/devices/{did}/session', {'mode': 'session', 'scope': 'session', 'openTime': True}, t)
    if s == 409 and 'وردية' in (os_ or {}).get('error', ''):
        call('/api/shifts/open', {'openingCash': 0}, t)
        s, os_ = call(f'/api/devices/{did}/session', {'mode': 'session', 'scope': 'session', 'openTime': True}, t)
    check('open time works on a linked console', s == 200 and os_.get('openTime') in (True, None))

    if proc['p']: proc['p'].kill(); proc['p'].wait()
    alarm = False
    for _ in range(70):
        s, al = call('/api/alarms?open=true&limit=50', None, t)
        if any(x.get('deviceId') == did and x.get('type') == 'offline_mid_session' for x in (al or [])): alarm = True; break
        time.sleep(1)
    check('payload killed mid-session raises alarm', alarm)

    if a.relaunch_wait:
        # Payload was killed mid-session (simulated console reboot). The server must relaunch it and push the
        # remaining time back, so the timer runs again without the cashier touching anything.
        before = len(launches); back = False
        for _ in range(a.relaunch_wait):
            d = device(did, t)
            if len(launches) > before and d.get('online') and d.get('consoleState') == 'running': back = True; break
            time.sleep(1)
        check('rebooted console: payload relaunched automatically', len(launches) > before)
        check('rebooted console: session timer restored automatically', back)
        st = json.load(urllib.request.urlopen(urllib.request.Request(f'http://{a.console}:34288/api/status',
              headers={'Authorization': 'Bearer ' + json.load(open(cfg))['token']}), timeout=5))
        server_left = (device(did, t).get('session') or {}).get('remainingSeconds') or 0
        check('restored timer keeps the remaining time (not a fresh start)', 0 < st['remainingSeconds'] <= server_left + 60)
finally:
    if proc['p'] and proc['p'].poll() is None: proc['p'].kill()

print('\n' + ('All auto-link checks passed.' if fails == 0 else f'{fails} auto-link check(s) FAILED.'))
sys.exit(1 if fails else 0)
