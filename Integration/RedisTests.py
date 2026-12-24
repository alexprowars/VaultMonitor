"""Pass the absolute path to redis-server. Isolated, private Unix socket only."""
import io
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time

root = Path(__file__).resolve().parents[1]
worker = {'__name__':'offline'}
exec(compile((root/'VaultMonitor/Features/Databases/Scripts/DatabaseTool.py').read_text(),'DatabaseTool.py','exec'),worker)
binary = Path(sys.argv[1]).absolute()

with tempfile.TemporaryDirectory(prefix='vm-redis-',dir='/private/tmp') as folder:
    sock = folder + '/test.sock'
    class TestRedis(worker['RedisConnection']):
        def __init__(self):
            self.socket = socket.socket(socket.AF_UNIX)
            self.socket.settimeout(5)
            self.socket.connect(sock)
            self.stream = self.socket.makefile('rb')
    worker['RedisConnection'] = TestRedis
    worker['location'] = lambda create=True: Path(folder)
    env = {'PATH':'/usr/bin:/bin','HOME':folder}
    with subprocess.Popen([binary,'--port','0','--unixsocket',sock,'--unixsocketperm','700',
                           '--save','','--appendonly','no','--dir',folder],env=env,cwd=folder,stdout=subprocess.DEVNULL) as proc:
        try:
            for i in range(150):
                if os.path.exists(sock) or proc.poll() is not None:
                    break
                time.sleep(.02)
            assert os.path.exists(sock)
            client = TestRedis()
            client.call('SELECT',1)
            key = 'тестовый ключ'
            data = bytes(range(256))*8
            client.call('SET',key,data,'PX',60000)
            client.call('HSET','hash','k','v')
            request = {'target':'1','engine':'redis'}
            def run(action,**extra):
                return worker['main'](dict(request,action=action,**extra))
            meta = json.loads(run("metadata", keys=[key,"hash","absent"]))
            assert meta[0]["kind"] == "string" and 0 < meta[0]["ttl"] <= 60 and meta[0]["bytes"] >= len(data)
            assert meta[1]["kind"] == "hash" and meta[1]["ttl"] == -1 and meta[1]["bytes"] > 0
            assert meta[2]["ttl"] == -2 and meta[2]["bytes"] is None
            run('dump')
            item = json.loads(run('list'))['files'][0]
            try:
                run('restore',file=item)
                raise AssertionError('nonempty database')
            except worker['Problem']:
                assert client.call('GET',key)==data
            request['target']='2'
            run('restore',file=item)
            client.call('SELECT',2)
            assert client.call('GET',key)==data and 0<client.call('PTTL',key)<=60000
            assert client.call('HGET','hash','k')==b'v'
            client.call('ACL','SETUSER','reader','off','~allowed:*','-@all')
            accounts = json.loads(run('accounts'))
            assert [r['name'] for r in accounts]==['reader'] and 'passwords' not in accounts[0]
            run('rule',account='reader',rule='+get')
            assert '+get' in json.loads(run('accounts'))[0]['commands']
            run('rule',account='reader',rule='-get')
            assert '+get' not in json.loads(run('accounts'))[0]['commands']
            client.close()
            print('Redis snapshot, TTL, binary data, hash, non-empty DB and ACL tests passed')
        finally:
            proc.terminate()
            proc.wait(timeout=5)
