#!/usr/bin/env python3
"""Playtime Guard payload simulator.

Speaks PROTOCOL.md the way the real payload does: UDP discovery beacon, the full
HTTP API with token auth, its own countdown, a 1-second heartbeat with an event
queue, and the dead-man switch (lease) that ends the session when the shop
system stops renewing.

    python3 payload_sim.py --name PS4-01 --port 34288 --token <32 hex>

It is a simulator, not the payload: it proves the contract, not the console.
"""
import argparse
import hashlib
import hmac
import json
import socket
import socketserver
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler

VERSION = "1.1.0"


class Sim:
    def __init__(self, name, port, token, lease_default=300):
        self.name = name
        self.port = port
        self.token = token
        self.lease_default = lease_default
        self.lock = threading.RLock()
        self.state = "idle"          # idle | armed | running | paused | expiring
        self.mode = "session"
        self.scope = "session"
        self.limit = 0
        self.remaining = 0
        self.started = 0
        self.paused_at = 0
        self.lease_seconds = lease_default
        self.lease_deadline = 0
        self.lock_input = False
        self.game_running = False
        self.agent_url = ""
        self.agent_interval = 1.0
        self.agent_enabled = False
        self.local_start_locked = False
        self.events = []
        self.journal = []
        self.seq = 0
        self.bill = {"currency": "EGP", "sessionCharge": 0, "items": [], "total": 0}
        self.last_error = ""

    # ---- journal ----
    def log(self, kind, detail=""):
        prev = self.journal[-1]["sig"] if self.journal else "0" * 64
        self.seq += 1
        msg = f"{self.seq}|{int(time.time())}|{kind}|{detail}|{prev}"
        sig = hmac.new(self.token.encode(), msg.encode(), hashlib.sha256).hexdigest()
        self.journal.append({"seq": self.seq, "ts": int(time.time()), "type": kind,
                             "detail": detail, "prev": prev, "sig": sig})

    def push(self, kind):
        self.events.append({"type": kind})

    # ---- status ----
    def status(self):
        with self.lock:
            remaining = self.remaining if self.state in ("running", "paused") else 0
            return {
                "version": VERSION, "deviceName": self.name, "state": self.state,
                "mode": self.mode, "scope": self.scope,
                "limitSeconds": self.limit, "remainingSeconds": remaining,
                "dailyRemainingSeconds": remaining,
                "gameRunning": self.game_running, "gameActive": self.game_running,
                "gameTitleId": "CUSA00419" if self.game_running else "",
                "lockInput": self.lock_input, "autoLockOnExpiry": True,
                "leaseSeconds": self.lease_seconds,
                "leaseRemainingSeconds": max(0, int(self.lease_deadline - time.time())) if self.lease_deadline else 0,
                "heartbeatOnline": self.agent_enabled, "lanEnabled": True,
                "localStartLocked": self.local_start_locked,
                "billTotal": self.bill.get("total", 0), "billCurrency": "EGP",
                "billVisible": False, "billItemCount": len(self.bill.get("items", [])),
                "powerAction": "rest_mode", "closeGame": True, "parentalEnabled": False,
                "restAvailable": True, "shutdownAvailable": True, "autorunEnabled": True,
                "lastError": self.last_error,
            }

    # ---- session ops ----
    def start(self, minutes, mode, scope, lease, clear_bill):
        with self.lock:
            if self.state in ("running", "paused"):
                return False, "جلسة مفتوحة بالفعل", 409
            self.mode = mode
            self.scope = scope
            self.limit = int(minutes) * 60
            self.remaining = self.limit
            self.started = time.time()
            self.paused_at = 0
            self.state = "running"
            self.game_running = True
            self.lock_input = False
            self.lease_seconds = int(lease or self.lease_default)
            self.lease_deadline = time.time() + self.lease_seconds
            if clear_bill:
                self.bill = {"currency": "EGP", "sessionCharge": 0, "items": [], "total": 0}
            self.log("session_start", f"minutes={minutes} mode={mode} lease={lease}")
            self.push("session_start")
            return True, None, 200

    def extend(self, minutes):
        with self.lock:
            if self.state not in ("running", "paused"):
                return False, "مفيش جلسة", 409
            self.limit += int(minutes) * 60
            self.remaining += int(minutes) * 60
            self.log("session_extend", f"minutes={minutes}")
            self.push("session_extend")
            return True, None, 200

    def pause(self):
        with self.lock:
            if self.state != "running":
                return False, "مفيش جلسة شغالة", 409
            self.state = "paused"
            self.paused_at = time.time()
            self.log("session_pause")
            self.push("session_pause")
            return True, None, 200

    def resume(self):
        with self.lock:
            if self.state != "paused":
                return False, "الجلسة مش موقوفة", 409
            self.state = "running"
            self.paused_at = 0
            self.log("session_resume")
            self.push("session_resume")
            return True, None, 200

    def stop(self, power_action="none", reason="session_stop"):
        with self.lock:
            if self.state not in ("running", "paused"):
                return False, "مفيش جلسة", 409
            self.state = "idle"
            self.remaining = 0
            self.game_running = False
            self.lock_input = True
            self.lease_deadline = 0
            self.log(reason, f"powerAction={power_action}")
            self.push(reason)
            return True, None, 200

    def lease(self, seconds):
        with self.lock:
            self.lease_seconds = int(seconds or self.lease_default)
            if self.state in ("running", "paused"):
                self.lease_deadline = time.time() + self.lease_seconds
            return True, None, 200

    # ---- background loops ----
    def tick(self):
        while True:
            time.sleep(0.5)
            with self.lock:
                if self.state == "running":
                    self.remaining -= 0.5
                    if self.remaining <= 0:
                        self.stop("rest_mode", "session_expired")
                        continue
                if self.state in ("running", "paused") and self.lease_deadline and time.time() > self.lease_deadline:
                    self.stop("rest_mode", "lease_lost")
                    self.last_error = "lease lost"
                    self.push("lease_lost")

    def heartbeat(self):
        while True:
            time.sleep(self.agent_interval)
            if not self.agent_enabled or not self.agent_url:
                continue
            with self.lock:
                payload = {"service": "playtime-guard", "proto": 1, "heartbeat": True,
                           "ts": int(time.time()), "events": list(self.events),
                           "status": {"deviceName": self.name, "state": self.state,
                                      "remainingSeconds": self.remaining,
                                      "lockInput": self.lock_input,
                                      "leaseSeconds": self.lease_seconds,
                                      "billTotal": self.bill.get("total", 0)}}
            try:
                req = urllib.request.Request(self.agent_url, data=json.dumps(payload).encode(),
                                             headers={"Content-Type": "application/json",
                                                      "Authorization": "Bearer " + self.token}, method="POST")
                with urllib.request.urlopen(req, timeout=1.5) as r:
                    if 200 <= r.status < 300:
                        with self.lock:
                            self.events = []
            except Exception as e:
                self.last_error = str(e)

    def beacon(self, beacon_port):
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        try:
            s.bind(("0.0.0.0", beacon_port))
        except Exception:
            pass
        payload = json.dumps({"service": "playtime-guard", "proto": 1, "name": self.name,
                              "port": self.port, "version": VERSION,
                              "tokenHint": self.token[:4]}).encode()

        def listener():
            while True:
                try:
                    data, addr = s.recvfrom(2048)
                    if data.decode(errors="ignore").strip() == "PGUARD-DISCOVER":
                        s.sendto(payload, addr)
                except Exception:
                    time.sleep(0.2)

        threading.Thread(target=listener, daemon=True).start()
        while True:
            for target in ("255.255.255.255", "127.0.0.1"):
                try:
                    s.sendto(payload, (target, beacon_port))
                except Exception:
                    pass
            time.sleep(5)


def make_handler(sim):
    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, *a):
            pass

        def _send(self, code, obj):
            body = json.dumps(obj, ensure_ascii=False).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def _auth(self):
            h = self.headers.get("Authorization", "")
            tok = h[7:].strip() if h.startswith("Bearer ") else self.headers.get("X-Guard-Token", "")
            if not tok:
                return False
            if not hmac.compare_digest(tok, sim.token):
                return False
            return True

        def _body(self):
            te = (self.headers.get("Transfer-Encoding") or "").lower()
            if "chunked" in te:
                out = b""
                while True:
                    line = self.rfile.readline().strip()
                    try:
                        n = int(line.split(b";")[0], 16)
                    except Exception:
                        break
                    if n == 0:
                        self.rfile.readline()
                        break
                    out += self.rfile.read(n)
                    self.rfile.readline()
                raw = out.decode() or "{}"
            else:
                n = int(self.headers.get("Content-Length") or 0)
                raw = self.rfile.read(n).decode() if n else "{}"
            try:
                return json.loads(raw or "{}")
            except Exception:
                return {}

        def do_OPTIONS(self):
            self.send_response(204)
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Headers", "*")
            self.send_header("Access-Control-Allow-Methods", "GET,POST,OPTIONS")
            self.send_header("Content-Length", "0")
            self.end_headers()

        def do_GET(self):
            path = self.path.split("?")[0]
            if path == "/api/health":
                return self._send(200, {"service": "playtime-guard", "proto": 1, "name": sim.name,
                                        "port": sim.port, "version": VERSION, "state": sim.state})
            if path == "/api/config":
                if self.client_address[0] in ("127.0.0.1", "::1"):
                    return self._send(200, {"enabled": True, "port": sim.port, "token": sim.token,
                                            "name": sim.name, "localStartLocked": sim.local_start_locked})
                return self._send(403, {"error": "loopback only"})
            if not self._auth():
                return self._send(401, {"error": "missing or wrong token"})
            if path == "/api/status":
                return self._send(200, sim.status())
            if path == "/api/journal":
                return self._send(200, {"journal": sim.journal})
            return self._send(404, {"error": "not found"})

        def do_POST(self):
            path = self.path.split("?")[0]
            body = self._body()

            if path == "/api/device":
                if not self._auth():
                    return self._send(401, {"error": "missing or wrong token"})
                sim.name = body.get("name", sim.name)
                sim.log("device_name", sim.name)
                return self._send(200, {"ok": True, "name": sim.name})

            if path == "/api/agent":
                if not self._auth():
                    return self._send(401, {"error": "missing or wrong token"})
                sim.agent_url = body.get("url", "")
                sim.agent_interval = max(0.2, int(body.get("intervalMs", 1000)) / 1000.0)
                sim.agent_enabled = bool(body.get("enabled", True))
                sim.local_start_locked = bool(sim.agent_url)
                sim.log("agent_set", "%s interval=%dms" % (sim.agent_url, int(sim.agent_interval * 1000)))
                return self._send(200, {"ok": True, "url": sim.agent_url})

            if path.startswith("/api/session/"):
                if not self._auth():
                    return self._send(403, {"error": "session endpoints need the token"})
                action = path.rsplit("/", 1)[-1]
                if action == "start":
                    ok, err, code = sim.start(body.get("minutes", 60), body.get("mode", "session"),
                                              body.get("scope", "session"),
                                              body.get("leaseSeconds", sim.lease_default),
                                              body.get("clearBill", True))
                elif action == "extend":
                    ok, err, code = sim.extend(body.get("minutes", 15))
                elif action == "pause":
                    ok, err, code = sim.pause()
                elif action == "resume":
                    ok, err, code = sim.resume()
                elif action == "stop":
                    ok, err, code = sim.stop(body.get("powerAction", "none"))
                else:
                    return self._send(404, {"error": "not found"})
                return self._send(code if not ok else 200, sim.status() if ok else {"error": err})

            if path == "/api/lock":
                if not self._auth():
                    return self._send(403, {"error": "session endpoints need the token"})
                sim.lock_input = bool(body.get("locked", True))
                sim.log("lock_on" if sim.lock_input else "lock_off")
                sim.push("lock_on" if sim.lock_input else "lock_off")
                return self._send(200, sim.status())

            if path == "/api/lease":
                if not self._auth():
                    return self._send(403, {"error": "session endpoints need the token"})
                sim.lease(body.get("seconds", sim.lease_default))
                return self._send(200, {"ok": True, "leaseSeconds": sim.lease_seconds})

            if path == "/api/bill":
                if not self._auth():
                    return self._send(401, {"error": "missing or wrong token"})
                sim.bill = body
                sim.push("bill_update")
                return self._send(200, {"ok": True})

            if path in ("/api/bill/clear", "/api/test-notify"):
                if not self._auth():
                    return self._send(401, {"error": "missing or wrong token"})
                if path.endswith("clear"):
                    sim.bill = {"currency": "EGP", "sessionCharge": 0, "items": [], "total": 0}
                return self._send(200, {"ok": True})

            if path == "/api/stop":
                if not self._auth():
                    return self._send(401, {"error": "missing or wrong token"})
                sim.log("payload_stop")
                return self._send(200, {"ok": True})

            return self._send(404, {"error": "not found"})

    return Handler


def ftp_server(sim, port=2121):
    """GoldHEN-style anonymous FTP so pairing can read lan.json without typing the token."""
    def handle(conn):
        try:
            f = conn.makefile("rwb")
            f.write(b"220 GoldHEN FTP\r\n"); f.flush()
            pasv = None
            while True:
                line = f.readline()
                if not line:
                    break
                up = line.decode(errors="ignore").strip().upper()
                if up.startswith("USER"):
                    f.write(b"331 ok\r\n")
                elif up.startswith("PASS"):
                    f.write(b"230 ok\r\n")
                elif up.startswith("TYPE"):
                    f.write(b"200 ok\r\n")
                elif up.startswith("PASV"):
                    pasv = socket.socket(); pasv.bind(("0.0.0.0", 0)); pasv.listen(1)
                    p = pasv.getsockname()[1]
                    f.write(f"227 Entering Passive Mode (127,0,0,1,{p // 256},{p % 256})\r\n".encode())
                elif up.startswith("RETR"):
                    body = json.dumps({"enabled": True, "port": sim.port, "token": sim.token,
                                       "name": sim.name, "localStartLocked": sim.local_start_locked}).encode()
                    f.write(b"150 opening\r\n"); f.flush()
                    d, _ = pasv.accept(); d.sendall(body); d.close(); pasv.close()
                    f.write(b"226 done\r\n")
                elif up.startswith("QUIT"):
                    f.write(b"221 bye\r\n"); f.flush(); break
                else:
                    f.write(b"200 ok\r\n")
                f.flush()
        except Exception:
            pass
        finally:
            try: conn.close()
            except Exception: pass

    def serve():
        s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            s.bind(("0.0.0.0", port)); s.listen(5)
        except Exception:
            return
        while True:
            c, _ = s.accept()
            threading.Thread(target=handle, args=(c,), daemon=True).start()

    threading.Thread(target=serve, daemon=True).start()


class ThreadingServer(socketserver.ThreadingMixIn, socketserver.TCPServer):
    allow_reuse_address = True
    daemon_threads = True


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--name", default="PS4-01")
    ap.add_argument("--port", type=int, default=34288)
    ap.add_argument("--token", default="a91f2c7d4e6b8a0c1d3e5f7092a4b6c8")
    ap.add_argument("--beacon-port", type=int, default=34290)
    ap.add_argument("--lease", type=int, default=300)
    ap.add_argument("--no-beacon", action="store_true")
    ap.add_argument("--ftp-port", type=int, default=2121)
    args = ap.parse_args()

    sim = Sim(args.name, args.port, args.token, args.lease)
    threading.Thread(target=sim.tick, daemon=True).start()
    threading.Thread(target=sim.heartbeat, daemon=True).start()
    if args.ftp_port:
        ftp_server(sim, args.ftp_port)
    if not args.no_beacon:
        threading.Thread(target=sim.beacon, args=(args.beacon_port,), daemon=True).start()

    server = ThreadingServer(("0.0.0.0", args.port), make_handler(sim))
    print(f"payload-sim {args.name} on :{args.port} token {args.token[:4]}… beacon :{args.beacon_port}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
