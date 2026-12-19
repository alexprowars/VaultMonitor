import copy, http.client, json, os, re, signal, socket, subprocess, sys, time, urllib.parse
from uuid import uuid4

class Problem(Exception):
    pass

def cli(*args):
    result = subprocess.run(['docker', *args], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                            stdin=subprocess.DEVNULL, timeout=600, check=False)
    if result.returncode:
        raise Problem('Docker CLI failed: ' + args[0])
    return result.stdout.decode().strip()

class UnixHTTP(http.client.HTTPConnection):
    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(100)
        self.sock.connect(self.host)

class Engine:
    def __init__(self):
        target = os.environ.get('DOCKER_HOST') if not os.environ.get('DOCKER_CONTEXT') else None
        target = target or cli('context','inspect','--format','{{.Endpoints.docker.Host}}')
        if not target.startswith('unix:///'):
            raise Problem('Docker requires a local Unix socket')
        self.socket = target[7:]
        version = cli('version','--format','{{.Server.APIVersion}}')
        if not re.fullmatch(r'1\.[0-9]+', version):
            raise Problem('Invalid Docker API version')
        self.prefix = '/v' + version

    def request(self, method, path, body=None):
        conn = UnixHTTP(self.socket)
        try:
            conn.request(method, self.prefix + path, json.dumps(body).encode() if body is not None else None,
                         {'Host':'localhost','Content-Type':'application/json'})
            response = conn.getresponse()
            raw = response.read()
            if response.status not in (200, 201, 204, 304):
                raise Problem('Docker HTTP %d: %s %s' % (response.status,method,path.split('?')[0]))
            return json.loads(raw) if raw else {}
        finally:
            conn.close()

    def inspect(self, cid):
        return self.request('GET','/containers/'+cid+'/json')

    def post(self, cid, operation, data=None):
        return self.request('POST','/containers/'+cid+'/'+operation,data)

    def verify(self, cid):
        deadline = time.monotonic() + 120
        time.sleep(2)
        while True:
            state = self.inspect(cid)['State']
            health = (state.get('Health') or {}).get('Status')
            if not state['Running'] or state.get('Restarting') or health == 'unhealthy':
                raise Problem('New container failed to start')
            if not health or health == 'healthy':
                return
            if time.monotonic() >= deadline:
                raise Problem('New container did not become healthy')
            time.sleep(2)
