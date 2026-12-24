# Run through the authenticated SSH session. No credentials in argv and no
# database contents in the SSH response. Only the server opens dump files.
import datetime, json, os, re, secrets, shutil, socket, stat, struct, subprocess, sys, tempfile
from pathlib import Path

class Problem(Exception):
    pass

formats = {'mysql':'.sql', 'postgres':'.dump', 'redis':'.vmredis'}

def location(create=True):
    folder = Path.home()/'.local'/'share'/'vaultmonitor'/'dumps'
    if create:
        folder.mkdir(mode=0o700,parents=True,exist_ok=True)
    elif not os.path.lexists(folder):
        return folder
    st = folder.lstat()
    if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.geteuid() or st.st_mode & 0o077:
        raise Problem('The dump directory must be private and owned by the SSH user (0700)')
    return folder

def info(path, st):
    if not stat.S_ISREG(st.st_mode) or st.st_uid != os.geteuid() or not st.st_size:
        return None
    return dict(name=path.name,size=st.st_size,modified=int(st.st_mtime),stamp='%d.%d.%d'%(st.st_ino,st.st_mtime_ns,st.st_ctime_ns))

def check(engine, target):
    if engine not in formats:
        raise Problem('Unknown database type')
    if engine=='redis':
        if not re.fullmatch('[0-9]{1,5}',target) or int(target)>65535:
            raise Problem('Invalid Redis database')
        return
    if not re.fullmatch('[A-Za-z0-9_][A-Za-z0-9_-]{0,63}', target):
        raise Problem('Invalid database name')
    if engine=='postgres' and (not re.fullmatch('[A-Za-z_][A-Za-z0-9_-]{0,62}',target)
        or target.lower().startswith('pg_') or target.lower() in ('postgres','template0','template1')):
        raise Problem('Protected PostgreSQL database')
    if engine=='mysql' and target.lower() in ('mysql','sys','information_schema','performance_schema'):
        raise Problem('Protected MySQL database')

def sql_args(engine, target, restore):
    if engine=='postgres':
        if restore:
            return ['pg_restore','-w','--exit-on-error','--single-transaction','--clean','--if-exists',
                    '--no-owner','--no-acl','--dbname',target]
        return ['pg_dump','-w','--format=custom','--dbname',target]
    if restore:
        return [shutil.which('mariadb') or 'mysql','--batch','--binary-mode','--local-infile=0','--database',target]
    return [shutil.which('mariadb-dump') or 'mysqldump','--single-transaction','--quick','--hex-blob',
            '--no-tablespaces','--routines','--events','--triggers',target]

# Minimal RESP2 client for binary DUMP/RESTORE over Redis' default local socket
# endpoint. Restrict operations to the chosen logical database. No FLUSHDB.
class RedisConnection:
    def __init__(self):
        self.socket = socket.create_connection(('127.0.0.1',6379),timeout=30)
        self.stream = self.socket.makefile('rb')
        if os.environ.get('REDISCLI_AUTH'):
            self.call('AUTH',os.environ['REDISCLI_AUTH'])

    def close(self):
        self.stream.close()
        self.socket.close()

    def reply(self):
        line = self.stream.readline()
        if not line.endswith(b'\r\n'):
            raise Problem('Redis connection lost')
        code,value = line[:1],line[1:-2]
        if code==b'+':
            return value
        if code==b':':
            return int(value)
        if code==b'-':
            raise Problem('Redis rejected the operation. Check permissions, keys and server version.')
        if value==b'-1':
            return None
        if code==b'*':
            return [self.reply() for _ in range(int(value))]
        if code==b'$':
            body = self.stream.read(int(value))
            if self.stream.read(2)==b'\r\n':
                return body
        raise Problem('Invalid Redis response')

    def call(self,*args):
        data = [v if isinstance(v,bytes) else str(v).encode() for v in args]
        self.socket.sendall(b'*%d\r\n'%len(data))
        for value in data:
            self.socket.sendall(b'$%d\r\n'%len(value))
            self.socket.sendall(value)
            self.socket.sendall(b'\r\n')
        return self.reply()

magic = b'VMREDIS\x01'
record = struct.Struct('>IIQ')

def write_redis(redis, stream):
    stream.write(magic)
    cursor = b'0'
    seen = set()
    while True:
        cursor,keys = redis.call('SCAN',cursor,'COUNT',250)
        for key in keys:
            if key in seen:
                continue
            seen.add(key)
            redis.call('MULTI')
            redis.call('DUMP',key)
            redis.call('PTTL',key)
            value,ttl = redis.call('EXEC')
            if value is None or ttl in (-2,0):
                continue
            stream.write(record.pack(len(key),len(value),max(0,ttl)))
            stream.write(key)
            stream.write(value)
        if cursor==b'0':
            break
    stream.write(record.pack(0,0,0))

def records(stream):
    stream.seek(0)
    if stream.read(len(magic))!=magic:
        raise Problem('Invalid Redis dump')
    while True:
        header = stream.read(record.size)
        if len(header)!=record.size:
            raise Problem('Truncated Redis dump')
        k,v,ttl = record.unpack(header)
        if not (k or v or ttl):
            if stream.read(1):
                raise Problem('Unexpected data after Redis dump')
            return
        if not v or max(k,v)>536870912:
            raise Problem('Invalid Redis record')
        key,value = stream.read(k),stream.read(v)
        if len(value)!=v:
            raise Problem('Truncated Redis dump')
        yield key,value,ttl

def restore_redis(redis, stream):
    if redis.call('DBSIZE')!=0:
        raise Problem('Choose an empty Redis database. No existing keys were replaced.')
    for _ in records(stream):
        pass
    for key,value,ttl in records(stream):
        redis.call('RESTORE',key,ttl,value)

def transfer(engine,target,stream,restore):
    if engine=='redis':
        redis = RedisConnection()
        try:
            redis.call('SELECT',target)
            (restore_redis if restore else write_redis)(redis,stream)
        finally:
            redis.close()
        return
    args = sql_args(engine,target,restore)
    result = subprocess.run(args,stdin=stream if restore else subprocess.DEVNULL,
                            stdout=subprocess.DEVNULL if restore else stream,
                            stderr=subprocess.DEVNULL,timeout=3000)
    if result.returncode:
        raise Problem('%s failed (exit %d). Check login, privileges and file format.'%(args[0],result.returncode))

def create(folder,engine,target):
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%d-%H%M%SZ')
    path = folder/(engine+'-'+target+'-'+stamp+'-'+secrets.token_hex(4)+formats[engine])
    with tempfile.NamedTemporaryFile(dir=folder) as temp:
        transfer(engine,target,temp,False)
        temp.flush()
        os.fsync(temp.fileno())
        if not os.fstat(temp.fileno()).st_size:
            raise Problem('Empty dump')
        os.link(temp.name,path)
    return path

def redis_acl(req):
    redis = RedisConnection()
    try:
        current = redis.call('ACL','WHOAMI')
        editable = [name for name in redis.call('ACL','USERS') if name not in (b'default',current)]
        if req['action']=='accounts':
            result = []
            for name in editable:
                fields = redis.call('ACL','GETUSER',name)
                if not fields:
                    continue
                # Never expose credentials or hashes from GETUSER in the response.
                user = dict(zip(fields[::2],fields[1::2]))
                result.append(dict(name=name.decode(),commands=user[b'commands'].decode(),
                                   enabled=b'on' in user[b'flags']))
            return json.dumps(result)
        name = req['account'].encode()
        rule = req['rule']
        if name not in editable or not re.fullmatch(r'[+-](get|set|del|expire|ttl|exists|scan|hget|hset|lrange|lpush|sadd|smembers)',rule):
            raise Problem('Invalid Redis account or permission')
        redis.call('ACL','SETUSER',name,rule)
        return ''
    finally:
        redis.close()

def redis_metadata(req):
    keys = req["keys"]
    if not isinstance(keys,list) or len(keys)>1024:
        raise Problem("Invalid key list")
    client = RedisConnection()
    try:
        client.call("SELECT",req["target"])
        rows = []
        memory = True
        for key in keys:
            if not isinstance(key,str) or "\ufffd" in key or len(key)>4096:
                continue
            kind = client.call("TYPE",key).decode()
            ttl = client.call("TTL",key)
            size = None
            if memory:
                try:
                    size = client.call("MEMORY","USAGE",key)
                except Problem:
                    memory = False
            rows.append(dict(name=key,kind=kind,ttl=ttl,bytes=size))
        return json.dumps(rows)
    finally:
        client.close()

def main(req):
    os.umask(0o077)
    engine,target,action = req['engine'],req['target'],req['action']
    check(engine,target)
    if engine=='redis' and action=='metadata':
        return redis_metadata(req)
    if engine=='redis' and action in ('accounts','rule'):
        return redis_acl(req)
    folder = location(create=action!='list')
    if action=='list':
        if not folder.exists():
            return json.dumps(dict(path=str(folder),files=[]))
        rows = [info(p,p.lstat()) for p in folder.iterdir() if p.name.endswith(formats[engine])]
        return json.dumps(dict(path=str(folder),files=sorted(filter(None,rows),key=lambda r:r['modified'],reverse=True)))
    if action=='dump':
        return str(create(folder,engine,target))
    if action!='restore':
        raise Problem('Invalid action')
    selected = req['file']
    name = selected['name']
    if '/' in name or not name.endswith(formats[engine]):
        raise Problem('Invalid dump file')
    path = folder/name
    with os.fdopen(os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK),'rb') as stream:
        def verify():
            if info(path,os.fstat(stream.fileno())) != selected:
                raise Problem('The dump changed. Refresh and retry.')
        verify()
        if engine=='postgres':
            if stream.read(5)!=b'PGDMP':
                raise Problem('Expected a PostgreSQL custom archive')
            stream.seek(0)
        recovery = create(folder,engine,target) if engine!='redis' else None
        verify()
        try:
            transfer(engine,target,stream,True)
        except Exception as error:
            if recovery:
                raise Problem('Restore failed. Recovery dump: '+str(recovery))
            raise
        return str(recovery) if recovery else ''

if __name__=='__main__':
    try:
        print(main(json.load(sys.stdin)))
    except FileNotFoundError as e:
        sys.exit('File or command not found: '+str(e.filename))
    except Problem as e:
        sys.exit(str(e))
    except Exception:
        sys.exit('Database operation failed. Check access, disk space and client utilities.')
