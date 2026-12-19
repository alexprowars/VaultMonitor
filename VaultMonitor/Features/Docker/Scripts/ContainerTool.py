# Stateless worker for a standalone container on the server's own Docker socket.
# Only the image pull invokes the CLI with a user-supplied argument. Environment
# values travel over stdin and the Unix socket, never the command line.
def payload(old, data, defaults):
    cfg = copy.deepcopy(old['Config'])
    host = copy.deepcopy(old['HostConfig'])
    labels = cfg.get('Labels') or {}
    if (host.get('AutoRemove') or host.get('VolumesFrom') or host.get('NetworkMode','').startswith('container:')
        or any(k.startswith(('com.docker.compose.', 'com.docker.swarm.', 'io.kubernetes.')) for k in labels)
        or old['State']['Status'] not in ('running','exited','created')):
        raise Problem('Unsupported container state, orchestrator or ephemeral storage')
    if cfg.get('Hostname') == old['Id'][:12]:
        cfg.pop('Hostname')
    if data['pull']:
        for key in ('Cmd','Entrypoint','Healthcheck','WorkingDir','User','StopSignal','Shell'):
            if cfg.get(key) == defaults.get(key):
                cfg.pop(key, None)
        cfg['Env'] = [v for v in cfg.get('Env') or [] if v not in (defaults.get('Env') or [])]
        cfg['Labels'] = {k:v for k,v in labels.items() if (defaults.get('Labels') or {}).get(k) != v}
    else:
        env = data['env']
        if not isinstance(env,list) or any(not isinstance(s,str) or '\0' in s or '=' not in s for s in env):
            raise Problem('Invalid environment')
        keys = [v.split('=',1)[0] for v in env]
        if len(set(keys)) != len(keys) or '' in keys:
            raise Problem('Duplicate or empty environment variable')
        cfg['Env'] = env + [v.split('=',1)[0] for v in defaults.get('Env') or [] if v.split('=',1)[0] not in keys]
        # Pin the current image for environment-only changes even if the tag moved.
        cfg['Image'] = old['Image']
        cfg.setdefault('Labels', {})
        if cfg['Labels'] is None:
            cfg['Labels'] = {}
        cfg['Labels']['io.vaultmonitor.image'] = data['image']
    if data['pull']:
        cfg['Image'] = data['image']
        cfg['Labels'].pop('io.vaultmonitor.image', None)
    # Bind anonymous volumes to their existing names as well as named volumes.
    mounts = host.get('Mounts') or []
    specified = {m['Target']:m for m in mounts}
    binds = host.get('Binds') or []
    for m in old.get('Mounts') or []:
        dest = m['Destination']
        if m['Type'] not in ('volume','bind','tmpfs'):
            raise Problem('Unsupported Docker mount')
        if m['Type'] == 'volume':
            if not m.get('Name'):
                raise Problem('Unnamed volume')
            if dest in specified:
                specified[dest]['Source'] = m['Name']
            elif not any(len(b.split(':')) >= 2 and b.split(':')[1] == dest for b in binds):
                binds = [b for b in binds if b != dest]
                mounts.append({'Type':'volume','Source':m['Name'],'Target':dest,'ReadOnly':not m['RW']})
    host['Mounts'] = mounts
    host['Binds'] = binds
    networks = {}
    for net, endpoint in (old.get('NetworkSettings',{}).get('Networks') or {}).items():
        if net in ('host','bridge','none'):
            continue
        entry = {k:endpoint[k] for k in ('IPAMConfig','DriverOpts','GwPriority','Links') if endpoint.get(k)}
        aliases = [a for a in endpoint.get('Aliases') or [] if a not in (old['Id'],old['Id'][:12])]
        if aliases:
            entry['Aliases'] = aliases
        networks[net] = entry
    cfg['HostConfig'] = host
    if networks:
        cfg['NetworkingConfig'] = {'EndpointsConfig':networks}
    return cfg

def replace(engine, data):
    cid, image = data['id'], data['image']
    if not re.fullmatch('[0-9a-f]{12,64}',cid) or not re.fullmatch('[A-Za-z0-9][A-Za-z0-9._:@/-]{0,255}', image):
        raise Problem('Invalid Docker reference')
    old = engine.inspect(cid)
    cid = old['Id']
    name = old['Name'].lstrip('/')
    reference = (old['Config'].get('Labels') or {}).get('io.vaultmonitor.image') or old['Config']['Image']
    if name != data['name'] or image != reference:
        raise Problem('Container changed, refresh the list')
    defaults = engine.request('GET','/images/'+old['Image']+'/json').get('Config') or {}
    config = payload(old, data, defaults)
    if data['pull']:
        if '@' in image or image.startswith('sha256:'):
            raise Problem('A mutable tag is required')
        cli('image','pull','--',image)
        latest = engine.request('GET','/images/'+urllib.parse.quote(image, safe='')+'/json')
        if latest['Id'] == old['Image']:
            return 'Up to date'
    current = engine.inspect(cid)
    if (current['Name'] != old['Name'] or current['State']['Status'] != old['State']['Status']
        or current['HostConfig'] != old['HostConfig']):
        raise Problem('Container changed, refresh the list')
    running = old['State']['Running']
    backup = name + '-vm-old-' + uuid4().hex[:8]
    policy = old['HostConfig'].get('RestartPolicy') or {'Name':'no'}
    stopped = renamed = disabled = False
    replacement = None
    try:
        if running:
            engine.post(cid,'stop?t=30')
            stopped = True
        if policy.get('Name') not in ('no', '', None):
            engine.post(cid,'update',{'RestartPolicy':{'Name':'no','MaximumRetryCount':0}})
            disabled = True
        engine.post(cid,'rename?name='+urllib.parse.quote(backup))
        renamed = True
        replacement = engine.request('POST','/containers/create?name='+urllib.parse.quote(name),config)['Id']
        if running:
            engine.post(replacement,'start')
            engine.verify(replacement)
        return backup
    except BaseException as reason:
        try:
            if replacement:
                engine.request('DELETE','/containers/'+replacement+'?force=1&v=0')
            if renamed:
                engine.post(cid,'rename?name='+urllib.parse.quote(name))
            if disabled:
                engine.post(cid,'update',{'RestartPolicy':policy})
            if stopped:
                engine.post(cid,'start')
        except BaseException:
            raise Problem('Rollback incomplete. Check container ' + cid[:12] + ' and ' + backup)
        raise Problem('Update failed. Original container retained. ' + (str(reason) if isinstance(reason, Problem) else ''))

def interrupt(*args):
    raise InterruptedError()

if __name__ == '__main__':
    signal.signal(signal.SIGHUP, interrupt)
    signal.signal(signal.SIGTERM, interrupt)
    try:
        print(replace(Engine(), json.load(sys.stdin)))
    except Problem as error:
        sys.exit(str(error))
    except Exception:
        sys.exit('Docker operation failed. Check the Docker socket, permissions and container state.')
