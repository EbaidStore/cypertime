#!/usr/bin/env python3
"""End-to-end (Linux lab, no PlayStation): "no time = no play" and the bill on the TV.

A stand-in game process (`sleep`) is listed to the payload through CT_FAKE_GAMES, like a CUSA title on a PS4.
Checks:
  * paired, no paid time  -> the game process is frozen (SIGSTOP) and the "no time" panel reaches the console
  * cashier opens time    -> the game resumes and the panel is removed
  * plugin alive in game  -> no freeze (controller lock + panel inside the game instead)
  * plugin gone           -> frozen again
  * cashier closes        -> the itemised bill (CTO1 picture) reaches the console
Setup: same as tests/auto_link_e2e.py (server in LAN lab mode, console address on loopback).
"""
import argparse, json, os, socket, subprocess, tempfile, threading, time, urllib.request, urllib.error

ap = argparse.ArgumentParser()
ap.add_argument('--server', required=True)
ap.add_argument('--console', required=True)
ap.add_argument('--password', required=True)
ap.add_argument('--payload', default=os.path.join(os.path.dirname(__file__), '..', 'build', 'playtime-guard-linux-test'))
a = ap.parse_args()
fails = 0
work = tempfile.mkdtemp(prefix='ct-freeze-')
cfg = os.path.join(work, 'lan.json')
games = os.path.join(work, 'games.txt')
game = subprocess.Popen(['sleep', '1000'])
open(games, 'w').write(f'{game.pid} CUSA00001\n')
proc = {'p': None}

def check(name, ok):
    global fails
    print(('PASS: ' if ok else 'FAIL: ') + name); fails += 0 if ok else 1

def state(pid):
    try: return open(f'/proc/{pid}/stat').read().split(')')[1].split()[0]
    except Exception: return '?'

def wait(fn, secs=20):
    end = time.time() + secs
    while time.time() < end:
        v = fn()
        if v: return v
        time.sleep(0.25)
    return fn()

def start_payload():
    if proc['p'] and proc['p'].poll() is None: return
    env = dict(os.environ, CT_FAKE_GAMES=games)
    proc['p'] = subprocess.Popen([a.payload, '--config', cfg, '--lan'], env=env, stdout=open(cfg + '.screen', 'a'), stderr=subprocess.DEVNULL)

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
        if data[:4] == b'\x7fELF': start_payload()
threading.Thread(target=loader, daemon=True).start()

def call(path, body=None, token=None, method=None):
    hdr = {'Content-Type': 'application/json'}
    if token: hdr['Authorization'] = 'Bearer ' + token
    req = urllib.request.Request(a.server + path, headers=hdr, method=method, data=None if body is None else json.dumps(body).encode())
    try:
        with urllib.request.urlopen(req, timeout=60) as r: return r.status, json.loads(r.read() or b'null')
    except urllib.error.HTTPError as e:
        try: return e.code, json.loads(e.read())
        except Exception: return e.code, None

def console_status():
    return json.load(urllib.request.urlopen(urllib.request.Request(f'http://{a.console}:34288/api/status',
        headers={'Authorization': 'Bearer ' + json.load(open(cfg))['token']}), timeout=5))

def panel():
    try:
        d = open(cfg + '.overlay', 'rb').read()
        return d if d[:4] == b'CTO1' else None
    except FileNotFoundError: return None

alive = {'on': False}
def plugin():
    while True:
        if alive['on']:
            open(cfg + '.plugin-alive.tmp', 'w').write(f'CTA1 {game.pid} {int(time.monotonic() * 1000)}\n')
            os.replace(cfg + '.plugin-alive.tmp', cfg + '.plugin-alive')
        time.sleep(0.5)
threading.Thread(target=plugin, daemon=True).start()

try:
    s, auth = call('/api/auth/login', {'username': 'admin', 'password': a.password}); t = auth['token']
    s, dev = call('/api/devices', {'name': f'PS4-FRZ-{int(time.time())%100000}', 'type': 'ps4', 'hourlyRate': 25, 'defaultMinutes': 60}, t)
    did = dev['id']
    call(f'/api/devices/{did}/link/config', {'ip': a.console, 'port': 34288}, t, 'PUT')
    s, res = call(f'/api/devices/{did}/link/auto', {}, t)
    if s == 409:
        token = json.load(open(cfg))['token']
        call(f'/api/devices/{did}/link/config', {'ip': a.console, 'port': 34288, 'token': token}, t, 'PUT')
        s, res = call(f'/api/devices/{did}/link/auto', {}, t)
    check('linked', s == 200)
    s, diag = call(f'/api/devices/{did}/diagnostics', None, t)
    check('device check lists payload and version', s == 200 and diag['checks'][0]['ok'] and diag['checks'][1]['ok'])

    check('no paid time: the game is frozen', wait(lambda: state(game.pid) == 'T'))
    st = console_status()
    check('console reports the freeze', st['enforcement']['frozen'] == 1 and st['enforcement']['games'] == 1)
    check('"no time" panel delivered to the console', wait(panel, 25) is not None)

    s, _ = call(f'/api/devices/{did}/session', {'minutes': 30, 'mode': 'session', 'scope': 'session'}, t)
    if s == 409:
        call('/api/shifts/open', {'openingCash': 0}, t)
        s, _ = call(f'/api/devices/{did}/session', {'minutes': 30, 'mode': 'session', 'scope': 'session'}, t)
    check('cashier opens time', s == 200)
    check('time opened: the game resumes at once', wait(lambda: state(game.pid) in ('S', 'R'), 5))
    check('panel removed while playing', wait(lambda: panel() is None, 25))

    sid = None
    s, d = call(f'/api/devices/{did}', None, t)
    sid = ((d or {}).get('device') or {}).get('session', {}).get('id')
    s, menu = call('/api/menu', None, t)
    items = menu if isinstance(menu, list) else (menu or {}).get('items', [])
    if items and sid:
        call(f'/api/sessions/{sid}/items', {'menuItemId': items[0]['id'], 'qty': 2}, t)

    alive['on'] = True
    time.sleep(1.5)
    s, _ = call(f'/api/sessions/{sid}/pause', {}, t)
    time.sleep(3)
    st = console_status()
    check('plugin running in the game: no freeze (lock + panel inside the game)', state(game.pid) in ('S', 'R') and st['enforcement']['plugin']['live'])
    alive['on'] = False
    check('plugin gone: game frozen again', wait(lambda: state(game.pid) == 'T', 15))
    call(f'/api/sessions/{sid}/resume', {}, t)

    before = panel()
    s, inv = call(f'/api/sessions/{sid}/close', {'paymentMethod': 'cash', 'powerAction': 'none'}, t)
    check('close session', s == 200)
    bill = wait(lambda: (panel() if panel() != before else None), 25)
    check('bill picture delivered after closing', bill is not None and len(bill) > 1000)
    if bill:
        open(os.path.join(work, 'bill.cto'), 'wb').write(bill)
        print('bill picture:', os.path.join(work, 'bill.cto'))
    check('after closing: frozen again (no time)', wait(lambda: state(game.pid) == 'T', 10))
finally:
    if proc['p']: proc['p'].terminate()
    time.sleep(0.5)
    check('payload exit never leaves a game frozen', state(game.pid) in ('S', 'R'))
    game.kill()
    print('RESULT:', 'ALL PASS' if fails == 0 else f'{fails} FAILED')
    raise SystemExit(1 if fails else 0)
