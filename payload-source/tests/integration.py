from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import http.client, json, pathlib, socket, subprocess, tempfile, threading, time, os, sys
root=pathlib.Path(__file__).resolve().parents[1]
exe=root/'build/playtime-guard-linux-test'
received=[]
respond=True
class Agent(BaseHTTPRequestHandler):
    protocol_version='HTTP/1.1'
    def do_POST(self):
        raw=self.rfile.read(int(self.headers['Content-Length']))
        received.append((self.path,self.headers.get('Authorization'),json.loads(raw)))
        payload=b'{"ok":true,"intervalMs":1000,"serverTime":1760000000}' if respond else b'{"ok":false}'
        self.send_response(200 if respond else 503)
        self.send_header('Transfer-Encoding','chunked');self.send_header('Connection','close');self.end_headers()
        self.wfile.write(('%x\r\n'%len(payload)).encode()+payload+b'\r\n0\r\n\r\n')
    def log_message(self,*args):pass
def freeport():
    with socket.socket() as s:s.bind(('127.0.0.1',0));return s.getsockname()[1]
def wait(fn,seconds=6):
    deadline=time.monotonic()+seconds
    while time.monotonic()<deadline:
        try:
            v=fn()
            if v:return v
        except (OSError,http.client.HTTPException,FileNotFoundError):pass
        time.sleep(.05)
    raise AssertionError('timeout')
agent=ThreadingHTTPServer(('127.0.0.1',0),Agent)
threading.Thread(target=agent.serve_forever,daemon=True).start()
with tempfile.TemporaryDirectory() as tmp:
    config=pathlib.Path(tmp)/'lan.json'
    port=freeport();token=None;proc=None
    def launch():
        return subprocess.Popen([str(exe),'--config',str(config),'--port',str(port)],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
    def call(path,body=None,auth=True,chunk=False,expected=200):
        c=http.client.HTTPConnection('127.0.0.1',port,timeout=4)
        headers={}
        if auth and token:headers['Authorization']='Bearer '+token
        if body is None:method='GET';data=None
        else:
            method='POST';data=json.dumps(body) if isinstance(body,dict) else body
            headers['Content-Type']='application/json'
            if chunk: data=[data[:5].encode(),data[5:].encode()]
        try:
            c.request(method,path,body=data,headers=headers,encode_chunked=chunk)
            r=c.getresponse();out=json.loads(r.read());assert r.status==expected,(path,r.status,out,expected)
            return out
        finally:c.close()
    def stop():
        proc.terminate()
        try:return proc.communicate(timeout=5)[0]
        except subprocess.TimeoutExpired:proc.kill();return proc.communicate()[0]
    try:
        proc=launch()
        h=wait(lambda:call('/api/health',auth=False));assert h['service']=='playtime-guard' and h['proto']==1 and h['platform']=='linux-test'
        token=json.loads(config.read_text())['token'];assert len(token)==64 and (config.stat().st_mode&0o777)==0o600
        call('/api/status',auth=False,expected=401)
        token,tmp_token='f'*64,token;call('/api/status',expected=401);token=tmp_token
        assert call('/api/status')['capabilities']['inputLock'] is False
        call('/api/device',{'name':'روم 01'},chunk=True);assert call('/api/status')['deviceName']=='روم 01'
        call('/api/device','{"name":"x","name":"y"}',expected=400)
        call('/api/agent',{'enabled':True,'url':'http://8.8.8.8:5082/console/events','intervalMs':1000},expected=400)
        call('/api/agent',{'enabled':True,'url':'http://127.0.0.1:1234/other','intervalMs':1000},expected=400)
        url=f'http://127.0.0.1:{agent.server_port}/console/events'
        call('/api/agent',{'enabled':True,'url':url,'intervalMs':1000},chunk=True)
        wait(lambda:received and received[-1][1]=='Bearer '+token)
        assert received[-1][2]['status']['deviceName']=='روم 01'
        call('/api/notification/test',{})
        start={'minutes':3,'mode':'session','scope':'session','leaseSeconds':30,'clearBill':True}
        call('/api/session/start',dict(start,mode='in_game'),expected=501)
        call('/api/session/start',start,chunk=True)
        call('/api/session/start',start,expected=409)
        assert call('/api/status')['state']=='running'
        call('/api/session/pause',{});p=call('/api/status')['remainingSeconds'];time.sleep(1.1)
        assert call('/api/status')['remainingSeconds']==p
        call('/api/session/extend',{'minutes':1});assert call('/api/status')['remainingSeconds']==p+60
        call('/api/session/resume',{});assert call('/api/status')['state']=='running'
        call('/api/lock',{'locked':True},expected=501)
        call('/api/session/stop',{'powerAction':'rest_mode'},expected=501);assert call('/api/status')['state']=='running'
        call('/api/session/stop',{'powerAction':'none'});assert call('/api/status')['state']=='idle'
        # Simulate link failure. Event must be held/retried until explicit acknowledgement.
        respond=False
        call('/api/session/start',dict(start,leaseSeconds=1));time.sleep(1.4)
        assert call('/api/status')['state']=='idle';call('/api/session/start',start,expected=409)
        wait(lambda:any(x[2]['events'] and x[2]['events'][0]['type']=='lease_lost' for x in received))
        respond=True
        time.sleep(1.4);call('/api/session/start',start);call('/api/session/stop',{'powerAction':'none'})
        print('PASS HTTP: health / token auth / private callback / chunked HTTP / pairing / Unicode / heartbeat / timer / unsupported commands / notification simulation / lease event retry')
        logs=stop();proc=None
        assert 'SIMULATED NOTIFICATION' in logs and token not in logs
        proc=launch();wait(lambda:call('/api/health',auth=False))
        assert json.loads(config.read_text())['token']==token and call('/api/status')['deviceName']=='روم 01'
        assert call('/api/status')['state']=='idle'
        print('PASS persistence: secure local token & pairing config / restart idle / no token in logs')
    finally:
        if proc is not None:stop()
agent.shutdown();agent.server_close()
