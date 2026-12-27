"""Two-process integration: game loop keeps moving but only unlocked input changes state."""
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
import http.client,json,pathlib,socket,subprocess,tempfile,threading,time
root=pathlib.Path(__file__).resolve().parents[1]
class Agent(BaseHTTPRequestHandler):
    def do_POST(self):
        self.rfile.read(int(self.headers['Content-Length']))
        out=b'{"ok":true,"intervalMs":1000}'
        self.send_response(200);self.send_header('Content-Length',str(len(out)));self.end_headers();self.wfile.write(out)
    def log_message(self,*args):pass
agent=ThreadingHTTPServer(('127.0.0.1',0),Agent);threading.Thread(target=agent.serve_forever,daemon=True).start()
def wait(fn,sec=6):
    end=time.monotonic()+sec
    while time.monotonic()<end:
        try:
            v=fn()
            if v is not None and v is not False:return v
        except (OSError,http.client.HTTPException):pass
        time.sleep(.07)
    raise AssertionError('timeout')
with tempfile.TemporaryDirectory() as d:
    base=pathlib.Path(d);cfg=base/'lan.json';arm=base/'lan.json.input-arm';log=base/'game.log'
    with socket.socket() as s:s.bind(('127.0.0.1',0));port=s.getsockname()[1]
    token=None;p=None;g=None;f=None
    def call(path,body=None):
        headers={} if token is None else {'Authorization':'Bearer '+token}
        if body is not None:headers['Content-Type']='application/json'
        c=http.client.HTTPConnection('127.0.0.1',port,timeout=4)
        try:
            c.request('GET' if body is None else 'POST',path,None if body is None else json.dumps(body),headers)
            r=c.getresponse();data=json.loads(r.read());assert r.status==200,(path,r.status,data);return data
        finally:c.close()
    def state(mode):
        st=call('/api/status');x=st['inputGate']
        assert st['capabilities']['inputLock'] is False and st['lockInput'] is False
        if x['applied']==mode and (x['acknowledged'] or mode in ('unarmed','unknown')):return x
    def counters(mode):
        for row in reversed(log.read_text().splitlines()):
            parts=row.split()
            if len(parts)==4 and parts[0]==mode:
                return int(parts[1].split('=')[1]),int(parts[2].split('=')[1]),int(parts[3].split('=')[1])
    def same_commands_while_frames_advance():
        wait(lambda:state('locked'));a=wait(lambda:counters('LOCKED'))
        time.sleep(1.1);b=wait(lambda:counters('LOCKED'))
        assert b[0]>a[0] and b[1]==a[1] and a[2]==b[2]==1,(a,b)
        return b
    def stop(x,kill=False):
        if x and x.poll() is None:(x.kill if kill else x.terminate)();x.wait(timeout=5)
    try:
        p=subprocess.Popen([str(root/'build/playtime-guard-linux-test'),'--config',str(cfg),'--port',str(port)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        wait(lambda:call('/api/health'));token=json.loads(cfg.read_text())['token']
        f=log.open('w')
        g=subprocess.Popen([str(root/'build/input-probe'),str(cfg)],stdout=f,stderr=f)
        wait(lambda:state('unarmed'));wait(lambda:counters('UNLOCKED'))
        arm.write_text('CYBERTIME_INPUT_LAB_ENABLE_V1\n');b=same_commands_while_frames_advance()
        print('PASS arm/no invoice: frames advance, buttons/axes/triggers/touch filtered, connection metadata stays 1')
        call('/api/agent',{'url':f'http://127.0.0.1:{agent.server_port}/console/events','enabled':True,'intervalMs':1000})
        start={'minutes':3,'mode':'session','scope':'session','leaseSeconds':30,'clearBill':True}
        call('/api/session/start',start);wait(lambda:state('unlocked'))
        time.sleep(.8);a=wait(lambda:counters('UNLOCKED'));assert a[1]>b[1]
        call('/api/session/pause',{});b=same_commands_while_frames_advance()
        call('/api/session/resume',{});wait(lambda:state('unlocked'));time.sleep(.8);assert counters('UNLOCKED')[1]>b[1]
        call('/api/session/stop',{'powerAction':'none'});same_commands_while_frames_advance()
        print('PASS start/pause/resume/close: game continues but input toggles; acknowledgement reports lab only')
        call('/api/session/start',dict(start,leaseSeconds=1));time.sleep(1.3);same_commands_while_frames_advance()
        print('PASS local lease expiration blocks input')
        time.sleep(1.2);call('/api/session/start',start);wait(lambda:state('unlocked'));stop(p,True);p=None
        # no control response needed; grant expires locally within 5s
        prev=counters('LOCKED')[0]
        wait(lambda:(counters('LOCKED') or (0,0,0))[0]>prev,8)
        a=counters('LOCKED');time.sleep(1.1);b=counters('LOCKED');assert b[0]>a[0] and a[1]==b[1]
        arm.unlink();wait(lambda:(counters('UNLOCKED') or (0,0,0))[0]>b[0])
        print('PASS controller crash fails closed, emergency removal restores input')
        p=subprocess.Popen([str(root/'build/playtime-guard-linux-test'),'--config',str(cfg),'--port',str(port)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        wait(lambda:call('/api/health'))
        assert wait(lambda:call('/api/status')['controllers']==1)
        (base/'lan.json.pads-n').write_text('3')
        assert wait(lambda:call('/api/status')['controllers']==3)
        (base/'lan.json.pads-n').write_text('2')
        assert wait(lambda:call('/api/status')['controllers']==2,8)  # a pad that stops reporting drops out after 3 s
        print('PASS controller count reported live: 1 -> 3 -> 2 pads (double/multi pricing input)')
        r=call('/api/notify',{'text':'Bill: 60 min = 25 EGP + drinks 15 EGP = 40 EGP'})
        assert r['ok'] is True
        print('PASS on-screen bill message accepted by the console')
        assert g.poll() is None
    finally:
        stop(g);stop(p)
        if f:f.close()
agent.shutdown();agent.server_close()
