"""Integration test for the HTTPS loopback simulator channel. Uses a clean lab DB."""
import concurrent.futures
import json
import os
import ssl
import sys
import time
import urllib.error
import urllib.request
import uuid

from payload_sim import Sim

BASE, CERT = sys.argv[1:3]
if BASE not in ('https://127.0.0.1:55083', 'https://127.0.0.1:55084'):
    raise SystemExit('Use a fresh loopback test deployment, never a shop server.')
TLS = ssl.create_default_context(cafile=CERT)


def request(path, body=None, token=None):
    headers = {'Content-Type': 'application/json'}
    if token:
        headers['Authorization'] = 'Bearer ' + token
    req = urllib.request.Request(BASE + path, json.dumps(body).encode() if body is not None else None, headers)
    try:
        with urllib.request.urlopen(req, context=TLS, timeout=5) as r:
            return r.status, json.load(r)
    except urllib.error.HTTPError as e:
        data = e.read()
        return e.code, json.loads(data) if data else None


def expect(label, cond):
    assert cond, label
    print('PASS', label, flush=True)


def main():
    suffix = uuid.uuid4().hex[:10]
    password = uuid.uuid4().hex
    def register(name):
        return request('/api/auth/register/owner', {'username': name + suffix, 'shopName': name, 'password': password})[1]
    a = register('fixture1')
    b = register('fixture2')
    staff = request('/api/auth/register/staff', {'username': 'staff' + suffix, 'code': a['shopCode'], 'password': password})[1]['token']
    owner = a['token']
    other = b['token']
    p = '/api/lab/consoles'
    expect('staff cannot enroll a simulator', request(p, {'name': 'Test'}, staff)[0] == 403)
    status, enrollment = request(p, {'name': 'Fixture Console'}, owner)
    expect('owner enrolls and receives per-console bearer', status == 200 and len(enrollment['token']) == 64)
    base = p + '/' + enrollment['id']
    key = enrollment['token']
    poll = base + '/poll'
    expect('bad and unrelated user credentials fail', request(poll, {}, 'f' * 64)[0] == 401 and request(poll, {}, other)[0] == 401)
    second = request(p, {'name': 'Second'}, owner)[1]
    expect('one console token cannot poll another', request(p + '/' + second['id'] + '/poll', {}, key)[0] == 401)
    command = {'id': str(uuid.uuid4()), 'kind':'start', 'minutes':30}
    post = base + '/commands'
    state = post + '/' + command['id']
    expect('scope is fixed to owning shop', request(post, command, other)[0] == 404 and request(state, token=other)[0] == 404)
    expect('staff cannot pause', request(post, {'id':str(uuid.uuid4()),'kind':'pause'}, staff)[0] == 403)
    expect('command is accepted once; retry is lookup not second operation', request(post, command, owner)[0] == 202 and request(post, command, owner)[0] == 200 and request(post, {**command, 'minutes':31}, owner)[0] == 409)
    with concurrent.futures.ThreadPoolExecutor(max_workers=6) as workers:
        results = list(workers.map(lambda _: request(poll, {}, key), range(6)))
    deliveries = [r['command'] for code, r in results if code == 200 and r['command']]
    expect('parallel polling claims at most once', len(deliveries) == 1 and deliveries[0]['id'] == command['id'])
    sim = Sim('Fixture Console', 34288, 'unused-local-token')
    applied, _, _ = sim.start(deliveries[0]['minutes'], 'session', 'session', 180, True)
    expect('simulator applies 30 minutes', applied and sim.status()['limitSeconds'] == 1800)
    ack = state + '/ack'
    expect('result acknowledgment is idempotent', request(ack, {'outcome':'applied'}, key)[0] == 200 and request(ack, {'outcome':'applied'}, key)[0] == 200 and request(state, token=owner)[1]['state'] == 'applied')
    lost = {'id':str(uuid.uuid4()),'kind':'extend','minutes':5}
    expect('lost reply does not cause blind replay', request(post,lost,owner)[0] == 202 and request(poll,{},key)[1]['command'] is not None and request(poll,{},key)[1]['command'] is None and request(post,{'id':str(uuid.uuid4()),'kind':'stop'},owner)[0] == 409)
    time.sleep(31)
    expect('lost result becomes explicitly unknown and remains blocked', request(post+'/'+lost['id'],token=owner)[1]['state'] == 'unknown' and request(poll,{},key)[1]['command'] is None)
    expect('owner can revoke and further polling is denied', request(base+'/revoke',{},other)[0] == 404 and request(base+'/revoke',{},owner)[0] == 200 and request(poll,{},key)[0] == 401)

if __name__ == '__main__':
    main()
