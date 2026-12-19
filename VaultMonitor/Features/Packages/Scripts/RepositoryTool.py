"""Manage individual Debian lines or deb822 stanzas. Never run apt update here."""
import fcntl, hashlib, json, os, re, stat, subprocess, sys, tempfile
from pathlib import Path

ROOT = Path("/etc/apt")
BACKUPS = Path("/var/backups")
NAME = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_.-]*\.(list|sources)")
LINE = re.compile(r"^[ \t]*(#\s*)?deb(?:-src)?\s+.+")
def require(value):
    if not value:
        raise SystemExit("VM_APT_INVALID")

def records(source,modern):
    lines = source.splitlines(keepends=True)
    if modern:
        start = 0
        for i,line in enumerate(lines+[""]):
            if line.strip():
                continue
            while start < i and lines[start].lstrip().startswith("#"):
                start += 1
            if start < i:
                body = "".join(lines[start:i]).strip()
                enabled = not re.search(r"(?im)^Enabled:\s*(no|false|0|off)\s*$",body)
                yield start,i,body,enabled
            start = i+1
    else:
        for i,line in enumerate(lines):
            match = LINE.fullmatch(line.rstrip("\n\r"))
            if match:
                yield i,i+1,line.strip(),not match[1]

def read(path):
    s = path.lstat()
    require(stat.S_ISREG(s.st_mode) and s.st_nlink==1 and s.st_size<=1024*1024)
    content = path.read_bytes()
    return content.decode(),hashlib.sha256(content).hexdigest(),s

def repositories():
    for path in [ROOT/"sources.list"] + sorted((ROOT/"sources.list.d").glob("*")):
        if not (NAME.fullmatch(path.name) and not path.is_symlink() and path.is_file()):
            continue
        source,rev,_ = read(path)
        for start,end,body,enabled in records(source,path.suffix==".sources"):
            # Keep credentials in existing private source URLs on the server.
            redacted = re.sub(r"://[^/\s]+@","://***@",body)
            yield dict(path=str(path),revision=rev,line=start,text=redacted,enabled=enabled,locked=redacted!=body)

def toggle(body,modern,enabled):
    if modern:
        value = "Enabled: " + ("no" if enabled else "yes")
        if re.search(r"(?im)^Enabled:",body):
            return re.sub(r"(?im)^Enabled:[^\n]*",value,body)
        return body+"\n"+value
    return "# " + body if enabled else re.sub(r"^#\s*","",body)

def validate(body,modern):
    require(body and "\x00" not in body and len(body)<65536)
    require(not re.search(r"(?i)\b(?:trusted|allow-insecure|allow-weak|allow-downgrade-to-insecure)\s*[:=]\s*(?:true|yes|1|on)\b",body))
    require(not re.search(r"(?i)\b(?:check-valid-until|check-date)\s*[:=]\s*(?:false|no|0|off)\b",body))
    require(not re.search(r"://[^/\s]+@",body))
    if modern:
        require(all(re.search(r"(?im)^"+key+r":\s*\S+",body) for key in ["Types","URIs","Suites"]))
    else:
        require(len(body.splitlines())==1 and LINE.fullmatch(body))
    require(len(list(records(body,modern)))==1)

def verify(path,temp):
    # Parse the complete candidate set so a new Signed-By conflict with
    # another file cannot leave the system APT configuration unusable.
    with tempfile.TemporaryDirectory() as work:
        main = ROOT/"sources.list"
        parts = ROOT/"sources.list.d"
        for other in parts.iterdir():
            if NAME.fullmatch(other.name) and other!=path and other.is_file():
                (Path(work)/other.name).symlink_to(other)
        if path==main:
            main = temp
        else:
            (Path(work)/path.name).symlink_to(temp)
        args = ["apt-cache","-o","Dir::Etc::sourcelist="+str(main),"-o","Dir::Etc::sourceparts="+work,
                "-o","Dir::Cache::pkgcache=","-o","Dir::Cache::srcpkgcache=","policy"]
        p = subprocess.run(args,capture_output=True,timeout=20,stdin=subprocess.DEVNULL)
        if p.returncode:
            raise SystemExit("VM_APT_INVALID")

def apply(req):
    op = req["action"]
    require(op in ("create","toggle","edit","delete"))
    if op=="create":
        name = req["path"]
        require(NAME.fullmatch(name) and len(name)<=128)
        path = ROOT/"sources.list.d"/name
        if os.path.lexists(path):
            raise SystemExit("VM_APT_STALE")
        original,st,start,end = "",None,0,0
    else:
        path = Path(req["path"])
        require(path==ROOT/"sources.list" or (path.parent==ROOT/"sources.list.d" and NAME.fullmatch(path.name)))
        original,revision,st = read(path)
        if revision != req["revision"]:
            raise SystemExit("VM_APT_STALE")
        matches = [r for r in records(original,path.suffix==".sources") if r[0]==req["line"]]
        require(len(matches)==1)
        start,end,before,enabled = matches[0]
        require(not re.search(r"://[^/\s]+@",before))
    modern = path.suffix==".sources"
    body = "" if op=="delete" else toggle(before,modern,enabled) if op=="toggle" else req["text"].strip()
    if op!="delete":
        validate(body,modern)
    lines = original.splitlines(keepends=True)
    lines[start:end] = [body+"\n"] if body else []
    content = "".join(lines).encode()
    with tempfile.NamedTemporaryFile(dir=path.parent,suffix=path.suffix, prefix=".vm-",delete=False) as f:
        temp = Path(f.name)
        try:
            f.write(content)
            f.flush()
            os.fsync(f.fileno())
            verify(path,temp)
            if st:
                if read(path)[1] != revision:
                    raise SystemExit("VM_APT_STALE")
                with tempfile.NamedTemporaryFile(dir=BACKUPS,prefix="vaultmonitor-apt-",suffix=".bak",delete=False) as backup:
                    backup.write(original.encode())
                    backup.flush()
                    os.fsync(backup.fileno())
                os.fchown(f.fileno(),st.st_uid,st.st_gid)
                os.fchmod(f.fileno(),stat.S_IMODE(st.st_mode))
                if hasattr(os,"listxattr"):
                    for attr in os.listxattr(path):
                        os.setxattr(temp,attr,os.getxattr(path,attr))
                os.replace(temp,path)
                print(backup.name)
            else:
                os.fchmod(f.fileno(),0o644)
                os.link(temp,path)
        finally:
            temp.unlink(missing_ok=True)

if __name__=="__main__":
    try:
        req = json.load(sys.stdin)
        if req["action"]=="repositories":
            print(json.dumps(list(repositories())))
        else:
            lock = os.open(ROOT,os.O_RDONLY|os.O_DIRECTORY)
            fcntl.flock(lock,fcntl.LOCK_EX)
            apply(req)
    except (OSError,ValueError,KeyError,subprocess.TimeoutExpired) as e:
        sys.exit(str(e))
