"""Verify Docker CLI argument/stream handling using a private mock Unix socket only."""
from http.server import BaseHTTPRequestHandler
import json
import os
from pathlib import Path
import shutil
import socketserver
import subprocess
import tempfile
import threading

requests = []
class Engine(BaseHTTPRequestHandler):
    def log_message(self,*args):
        pass
    def do_HEAD(self):
        self.send_response(200)
        self.send_header('API-Version','1.52')
        self.send_header('OSType','linux')
        self.end_headers()
    def do_POST(self):
        size=int(self.headers.get('Content-Length',0))
        data=self.rfile.read(size)
        requests.append((self.path,json.loads(data) if data else None))
        if '/containers/create?' in self.path:
            self.send_response(201)
            self.send_header('Content-Type','application/json')
            self.end_headers()
            self.wfile.write(json.dumps(dict(Id='a'*64,Warnings=[])).encode())
        elif self.path.endswith('/update'):
            self.send_response(200)
            self.send_header('Content-Type','application/json')
            self.end_headers()
            self.wfile.write(b'{"Warnings":[]}')
        elif self.path.endswith('/start'):
            self.send_response(204)
            self.end_headers()
        else:
            self.send_error(404)
    def do_GET(self):
        self.send_response(200)
        self.send_header('Content-Type','application/json')
        self.end_headers()
        self.wfile.write(b'{}')

binary = shutil.which('docker')
assert binary is not None
with tempfile.TemporaryDirectory(dir='/private/tmp',prefix='vm-cli-') as folder:
    sock = folder+'/engine.sock'
    with socketserver.UnixStreamServer(sock,Engine) as engine:
        threading.Thread(target=engine.serve_forever,daemon=True).start()
        def docker(*args,data=None):
            return subprocess.run([binary,'--config',folder,'--host','unix://'+sock,*args],
                    check=True,stdout=subprocess.PIPE,input=data,env={'HOME':folder,'PATH':'/usr/bin:/bin'},timeout=10).stdout
        try:
            cid = docker('container','create','--pull=missing','--name','web','--restart','no',
                   '--network','bridge','--publish','127.0.0.1:8080:80/tcp','--volume','www:/data:ro',
                   '--env-file','/dev/stdin','--','nginx:stable',data=b'EXAMPLE=test=1\n').decode().strip()
            assert cid=='a'*64
            docker('container','start','--',cid)
            assert len(requests)==2
            cfg=requests[0][1]
            assert cfg['Env']==['EXAMPLE=test=1'] and cfg['Image']=='nginx:stable'
            assert cfg['HostConfig']['PortBindings']['80/tcp'][0]['HostIp']=='127.0.0.1'
            assert cfg['HostConfig']['Binds']==['www:/data:ro']
            docker('container','update','--cpus','1.500000000','--memory','536870912','--memory-swap','1073741824',cid)
            assert requests[-1][0].endswith('/update')
            limits = requests[-1][1]
            assert limits['NanoCpus']==1500000000 and limits['Memory']==536870912 and limits['MemorySwap']==1073741824
            print('Docker CLI create, start, port, volume, environment and limits passed on mock socket')
        finally:
            engine.shutdown()
