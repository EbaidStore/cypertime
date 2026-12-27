"""End-to-end two-process test: actual game state progression / freeze / resume."""
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
import http.client,json,pathlib,socket,subprocess,tempfile,threading,time
root=pathlib.Path(__file__).resolve().parents[1]
payload=root/'build/playtime-guard-linux-test'
probe=root/'build/freeze-probe'
class Agent(BaseHTTPRequestHandler):
    def do_POST(self):
        self.rfile.read(int(self.headers['Content-Length']))
        out=b'{"ok":true,"intervalMs":1000}'
        self.send_response(200);self.send_header('Content-Length',str(len(out)))
        self.end_headers();self.wfile.write(out)
    def log_message(self,*args):pass
agent=ThreadingHTTPServer(('127.0.0.1',0),Agent)
threading.Thread(target=agent.serve_forever,daemon=True).start()
def freeport():
    with socket.socket() as s:s.bind(('127.0.0.1',0));return s.getsockname()[1]
def wait(fn,seconds=8):
    end=time.monotonic()+seconds
    while time.monotonic()<end:
        try:
            v=fn()
            if v is not None and v is not False:return v
        except (OSError,http.client.HTTPException,FileNotFoundError,ValueError):pass
        time.sleep(.07)
    raise AssertionError('timeout')
with tempfile.TemporaryDirectory() as d:
    cfg=pathlib.Path(d)/'lan.json';port=freeport();token=None
    p=None;game=None
    def call(path,body=None):
        c=http.client.HTTPConnection('127.0.0.1',port,timeout=4)
        try:
            headers={}
            if token:headers['Authorization']='Bearer '+token
            if body is not None:headers['Content-Type']='application/json'
            c.request('GET' if body is None else 'POST',path,None if body is None else json.dumps(body),headers)
            r=c.getresponse();j=json.loads(r.read());assert r.status==200,(path,r.status,j)
            return j
        finally:c.close()
    def applied(mode):
        st=call('/api/status')
        assert st['capabilities']['gameFreeze'] is False and st['capabilities']['hardwareVerified'] is False
        x=st['gameGate']['probe']
        if x['acknowledged'] and x['applied']==mode:return x['ticks']
        return None
    def frozen():
        tick=wait(lambda:applied('frozen'));time.sleep(1.1)
        assert applied('frozen')==tick
        return tick
    def playing(prior):
        def progressed():
            t=applied('playing')
            return t if t is not None and t>prior else None
        return wait(progressed)
    def start_payload():
        return subprocess.Popen([str(payload),'--config',str(cfg),'--port',str(port)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    def stop_process(proc,kill=False):
        if proc and proc.poll() is None:
            (proc.kill if kill else proc.terminate)();proc.wait(timeout=5)
    def ack_tick():
        d=(pathlib.Path(str(cfg)+'.gate-ack')).read_text().split()
        return int(d[3]),int(d[5])
    try:
        p=start_payload()
        wait(lambda:call('/api/health'));token=json.loads(cfg.read_text())['token']
        assert call('/api/status')['gameGate']['probe']['acknowledged'] is False
        game=subprocess.Popen([str(probe),str(cfg)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        assert frozen()==0;print('PASS no session: actual test-game state stays at zero, probe acknowledgement received')
        call('/api/agent',{'url':f'http://127.0.0.1:{agent.server_port}/console/events','enabled':True,'intervalMs':1000})
        start={'minutes':3,'mode':'session','scope':'session','leaseSeconds':30,'clearBill':True}
        call('/api/session/start',start);t=playing(0)
        call('/api/session/pause',{});t0=frozen();assert t0>=t
        call('/api/session/extend',{'minutes':1});assert frozen()==t0
        call('/api/session/resume',{});t1=playing(t0)
        call('/api/session/stop',{'powerAction':'none'});t2=frozen();assert t2>=t1
        print('PASS start/pause/extend while paused/resume/close: no reset and no movement while frozen')
        call('/api/session/start',dict(start,leaseSeconds=1))
        # No acknowledged lease renewal from agent; local deadline closes gate.
        time.sleep(1.4);t3=frozen();assert t3>=t2
        print('PASS lease expired: test-game state freezes and remains frozen')
        wait(lambda:call('/api/status')['state']=='idle')
        time.sleep(1.2)
        call('/api/session/start',start);playing(t3)
        stop_process(p,kill=True);p=None
        # The remaining permission expires even if controller is killed without shutdown.
        def local_frozen():
            a,t=ack_tick()
            return t if a==0 else None
        t4=wait(local_frozen,seconds=9);time.sleep(1.1);assert ack_tick()==(0,t4)
        print('PASS controller crash: stale grant expires and test-game freezes independently')
        p=start_payload();wait(lambda:call('/api/health'));assert frozen()==t4
        stop_process(game);game=None
        time.sleep(2.7);assert call('/api/status')['gameGate']['probe']['acknowledged'] is False
        print('PASS reboot and probe loss: restart locked; dead consumer no longer acknowledged')
    finally:
        stop_process(game);stop_process(p)
agent.shutdown();agent.server_close()
