# Loaded after DockerEngine.py. Never unpack archives on the host.
import posixpath, tarfile

def list_items(report, singular):
    plural = singular + 's'
    usage = report.get(singular+'Usage') or report.get(plural+'Usage')
    if usage is not None:
        return usage.get('Items') or []
    if plural not in report:
        raise Problem('Docker did not return detailed resource usage')
    return report.get(plural) or []

def managed(row):
    return any(k.startswith(('com.docker.compose.', 'com.docker.swarm.', 'io.kubernetes.'))
               for k in row.get('Labels') or {})

def candidates(engine):
    report = engine.request('GET', '/system/df?verbose=1&type=container&type=image&type=volume')
    items = []
    def add(kind, key, name, size, stamp):
        items.append(dict(kind=kind, key=key, name=name, bytes=size if size is not None and size >= 0 else None,
                          stamp=str(stamp)))
    containers = list_items(report,'Container')
    used = {c.get('ImageID') for c in containers}
    networks = {n for c in containers for n in ((c.get('NetworkSettings') or {}).get('Networks') or {})}
    for c in containers:
        name = (c.get('Names') or [c['Id'][:12]])[0].lstrip('/')
        if c.get('State') == 'exited' and '-vm-old-' not in name and not managed(c):
            add('container', c['Id'], name, c.get('SizeRw'), c.get('Created'))
    for i in list_items(report, 'Image'):
        tags = [t for t in (i.get('RepoTags') or []) if t != '<none>:<none>']
        if managed(i) or i.get('Containers') != 0 or i['Id'] in used or len(tags) > 1:
            continue
        shared, size = i.get('SharedSize',-1), i.get('Size',-1)
        add('image', i['Id'], tags[0] if tags else i['Id'][:19],
            size - shared if isinstance(shared,int) and shared >= 0 and size >= shared else None, i.get('Created'))
    for v in list_items(report, 'Volume'):
        info = v.get('UsageData') or {}
        if info.get('RefCount') == 0 and v.get('Driver') == 'local' and v.get('CreatedAt') and not managed(v):
            add('volume', v['Name'], v['Name'], info.get('Size'), v['CreatedAt'])
    for net in engine.request('GET','/networks'):
        if (net.get('Scope') != 'local' or net['Name'] in ('host','none','bridge') or
            net['Name'] in networks or net['Id'] in networks or managed(net)):
            continue
        if not engine.request('GET','/networks/'+net['Id']).get('Containers'):
            add('network', net['Id'], net['Name'], 0, net.get('Created'))
    return items

def clean(engine, requested):
    # Refuse the entire batch if any entry changed. Never use global prune or force.
    current = {(r['kind'],r['key']):r for r in candidates(engine)}
    paths = []
    for row in requested:
        kind, key = row['kind'], row['key']
        if current.pop((kind,key),None) != row:
            raise Problem('Docker resources changed. Refresh the preview.')
        resource, query = {'volume':('volumes',''), 'network':('networks',''),
                           'image':('images','?force=0&noprune=1'), 'container':('containers','?force=0&v=0')}[kind]
        paths.append('/'+resource+'/'+urllib.parse.quote(key, safe=':')+query)
    for count,path in enumerate(paths):
        try:
            engine.request('DELETE',path)
        except Exception:
            raise Problem('Docker stopped cleanup after %d deletions. Refresh the preview.' % count)

def entry(name, kind, mode, size):
    if not name or '/' in name or name in ('.','..'):
        raise Problem('Invalid file name')
    name.encode('utf-8')
    return dict(name=name,kind=kind,mode=mode,size=size)

def fast_list(cid,path):
    # Prefer a single-level listing. No command interpreter or interpolated script.
    result = subprocess.run(['docker','exec',cid,'find',path,'-mindepth','1','-maxdepth','1',
                            '-printf',r'%f\0%y\0%m\0%s\0'],stdout=subprocess.PIPE,timeout=35,
                            stdin=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    if result.returncode:
        return None
    parts = result.stdout.decode().split('\0')
    if len(parts) % 4 != 1 or parts[-1]:
        raise Problem('Invalid directory response')
    return [entry(n, {'d':'directory','f':'file','l':'link'}.get(t,'special'), m, int(s))
            for n,t,m,s in zip(*[iter(parts[:-1])]*4)]

def archive_view(stream, path, read):
    files = []
    with tarfile.open(fileobj=stream,mode='r|*') as tar:
        for index,member in enumerate(tar):
            if read:
                if index or not member.isfile() or member.size > 524288:
                    raise Problem('Select a regular text file up to 512 KB')
                data = tar.extractfile(member).read()
                if b'\0' in data:
                    raise Problem('Binary file')
                return data.decode('utf-8')
            name = member.name.strip('/')
            if name.startswith('./'):
                name = name[2:]
            if not name or name == '.':
                continue
            if path != '/':
                base = posixpath.basename(path)
                if name == base:
                    continue
                if not name.startswith(base+'/'):
                    continue
                name = name[len(base)+1:]
            if not name or '/' in name:
                continue
            kind = 'directory' if member.isdir() else 'file' if member.isfile() else 'link' if member.issym() else 'special'
            files.append(entry(name,kind,format(member.mode & 0o7777,'03o'),member.size))
            if len(files) > 50000:
                raise Problem('Directory too large')
    if read:
        raise Problem('Empty archive')
    return files

def view(cid, path, read):
    if not re.fullmatch('[a-f0-9]{12,64}',cid) or not path.startswith('/') or '..' in path.split('/') or '\0' in path:
        raise Problem('Invalid container path')
    if not read:
        contents = fast_list(cid,path)
        if contents is not None:
            return contents
    # Stopped or minimal containers may have no find executable. Read the tar
    # stream only on the server and send just the requested names/text over SSH.
    with subprocess.Popen(['docker','cp',cid+':'+path,'-'],stdin=subprocess.DEVNULL,
                          stdout=subprocess.PIPE,stderr=subprocess.DEVNULL) as proc:
        try:
            contents = archive_view(proc.stdout,path,read)
            if not read:
                while proc.stdout.read(65536):
                    pass
                if proc.wait():
                    raise Problem('Could not list container directory')
            return contents
        finally:
            if proc.poll() is None:
                proc.terminate()

def topology(engine):
    result = []
    for row in engine.request("GET","/containers/json?all=true"):
        networks = sorted(((row.get("NetworkSettings") or {}).get("Networks") or {}).keys())
        volumes = sorted(set(m["Name"] for m in row.get("Mounts",[]) if m.get("Type")=="volume" and m.get("Name")))
        result.append(dict(name=(row.get("Names") or [row["Id"][:12]])[0].lstrip("/"),
                           networks=networks, volumes=volumes, running=row.get("State")=="running"))
    return sorted(result,key=lambda r:r["name"])

def resources(engine,cid):
    if not re.fullmatch("[a-f0-9]{12,64}",cid):
        raise Problem("Invalid container ID")
    item = engine.inspect(cid)
    host = item["HostConfig"]
    health = item["State"].get("Health") or {}
    checks = [dict(time=x.get("End",""),exit=x["ExitCode"]) for x in health.get("Log",[])[-5:]]
    return dict(cpu=host.get("NanoCpus",0),memory=host.get("Memory",0),swap=host.get("MemorySwap",0),
                quota=host.get("CpuQuota",0),period=host.get("CpuPeriod",0),
                health=health.get("Status",""),failures=health.get("FailingStreak",0),checks=checks)

def set_limits(engine,data):
    cid = data["id"]
    current = resources(engine,cid)
    if any(current[k]!=data["before"][k] for k in ("cpu","memory","swap","quota","period")):
        raise Problem("VM_DOCKER_CHANGED")
    cpu, memory = data.get("cpu"),data.get("memory")
    args = []
    if cpu is not None:
        if type(cpu)!=int or not 10000000 <= cpu <= 4096*10**9:
            raise Problem("VM_DOCKER_LIMITS")
        if current["quota"]>0:
            args += ["--cpu-quota",str(int(cpu*(current["period"] or 100000)/1e9))]
        else:
            args += ["--cpus","%.9f"%(cpu/1e9)]
    if memory is not None:
        if type(memory)!=int or not 6*1024**2 <= memory <= 1024**5:
            raise Problem("VM_DOCKER_LIMITS")
        args += ["--memory",str(memory)]
        if 0 < current["swap"] < memory:
            args += ["--memory-swap",str(memory)]
    if not args:
        raise Problem("VM_DOCKER_LIMITS")
    result = subprocess.run(["docker","container","update",*args,cid],stdin=subprocess.DEVNULL,
                            capture_output=True,timeout=40)
    if result.returncode:
        raise Problem(result.stderr.decode(errors="replace")[:400] or "VM_DOCKER_LIMITS")
    after = resources(engine,cid)
    if memory and after["memory"]!=memory:
        raise Problem("VM_DOCKER_LIMITS")
    if cpu:
        limit = after["cpu"] or int(after["quota"]*1e9/(after["period"] or 100000))
        if abs(limit-cpu)>100000:
            raise Problem("VM_DOCKER_LIMITS")

if __name__ == '__main__':
    try:
        data = json.load(sys.stdin)
        action = data['action']
        if action == 'scan':
            print(json.dumps(candidates(Engine())))
        elif action == 'topology':
            print(json.dumps(topology(Engine())))
        elif action == 'resources':
            print(json.dumps(resources(Engine(),data["id"])))
        elif action == 'limits':
            set_limits(Engine(),data)
        elif action == 'cleanup':
            clean(Engine(),data['items'])
        elif action in ('list','read'):
            print(json.dumps(view(data['id'], data['path'], action=='read')))
        else:
            raise Problem('Unknown Docker action')
    except Problem as error:
        sys.exit(str(error))
    except UnicodeError:
        sys.exit('Only UTF-8 files are supported')
    except Exception:
        sys.exit('Could not read Docker data. Check the Docker context and permissions.')
