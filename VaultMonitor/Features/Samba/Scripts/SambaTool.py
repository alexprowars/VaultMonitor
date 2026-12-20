"""Debian Samba worker. Only fixed operations are accepted on stdin."""
import contextlib, fcntl, grp, json, os, pwd, re, shutil, stat, subprocess, sys, tempfile
from pathlib import Path

CONF = Path("/etc/samba/smb.conf")
CRON = Path("/etc/cron.d")
BACKUPS = Path("/var/backups")
ENV = dict(PATH="/usr/sbin:/usr/bin:/sbin:/bin", LC_ALL="C.UTF-8")
DIR = os.O_DIRECTORY | os.O_NOFOLLOW | os.O_RDONLY
SPECIAL = {"global", "globals", "homes", "printers", "print$", "ipc$", "admin$"}
IDENT = re.compile(r"[a-zA-Z_][a-zA-Z0-9._-]{0,62}\$?")
HEADING = re.compile(r"^[ \t]*\[([^\]\r\n]+)\][ \t]*(?:[#;].*)?$")
ALIASES = {"directory":"path", "browsable":"browseable", "public":"guest ok",
           "min protocol":"server min protocol", "max protocol":"server max protocol",
           "smb encrypt":"server smb encrypt", "group":"force group",
           "only guest":"guest only", "vfs object":"vfs objects", "vfs":"vfs objects",
           "writeable":"read only", "writable":"read only", "write ok":"read only"}
FLAGS = {"available", "browseable", "guest ok", "read only", "guest only", "printable",
         "fruit:time machine", "recycle:keeptree", "recycle:versions", "recycle:touch_mtime"}
LISTS = {"valid users", "invalid users", "read list", "write list"}
FORCED = {"force user", "force group"}
INHERITABLE = FORCED | {"valid users"}
GLOBAL_FLAGS = {"ea support", "fruit:aapl", "fruit:veto_appledouble", "delete veto files"}
SETTINGS = GLOBAL_FLAGS | {"server smb encrypt", "veto files", "valid users"}
LIMITS = {"server min protocol", "server max protocol"}
CONFIG_OPS = {"create", "machine", "update", "remove", "protocols", "settings"}
FIELDS = FLAGS | LISTS | {"path", "vfs objects", "force user", "force group", "admin users",
         "hosts allow", "hosts deny", "fruit:metadata", "fruit:time machine max size",
         "recycle:repository", "acl_xattr:ignore system acls", "username map"}

def require(ok, code="INVALID"):
    if not ok:
        raise SystemExit("VM_SMB_" + code)

def run(*cmd, optional=False, data=None, timeout=16):
    if not shutil.which(cmd[0], path=ENV["PATH"]):
        if optional:
            return None
        require(False, "MISSING")
    result = subprocess.run(cmd, input=data or b"", env=ENV, capture_output=True, timeout=timeout)
    if result.returncode:
        if optional:
            return None
        if data is not None:
            require(False, "PASSWORD")
        if cmd[0] == "testparm":
            require(False, "CONFIG")
        raise SystemExit(result.stderr.decode(errors="replace").strip()[-500:] or "VM_SMB_PERMISSION")
    return result.stdout.decode(errors="replace")

def stamp(st):
    return "%s:%s:%s:%s" % (st.st_dev, st.st_ino, st.st_ctime_ns, st.st_size)

def key(s):
    return " ".join(s.lower().strip().split())

def yes(value):
    return value.lower() in ("yes", "on", "true", "1")

def tokens(s):
    return s.replace(",", " ").split()

def effective(path):
    # Read Samba's own interpretation, including global defaults and included files.
    output = run("testparm", "-s", "-v", str(path))
    groups = {}
    section = None
    for line in output.splitlines():
        heading = HEADING.match(line)
        if heading:
            section = groups.setdefault(heading[1].strip(), {})
        elif section is not None and "=" in line:
            name, value = line.split("=", 1)
            label = key(name)
            section[ALIASES.get(label, label)] = value.strip()
    require("global" in groups, "CONFIG")
    defaults = groups.pop("global")
    for k in GLOBAL_FLAGS:
        defaults[k] = "yes" if yes(defaults.get(k, "no" if k == "delete veto files" else "yes")) else "no"
    encryption = defaults.get("server smb encrypt","default").lower()
    defaults["server smb encrypt"] = {"no":"off", "disabled":"off", "mandatory":"required"}.get(encryption,encryption)
    shares = {}
    for name, options in groups.items():
        merged = {k: options.get(k, defaults.get(k, "")) for k in FIELDS | (SETTINGS - {"fruit:aapl"}) | {"fruit:resource"}}
        for k in FLAGS:
            merged[k] = "yes" if yes(merged[k] or ("yes" if k in ("available","browseable","read only") else "no")) else "no"
        shares[name] = merged
    return defaults, shares

def blocks(text):
    lines = text.splitlines(keepends=True)
    offsets = [(i, m[1].strip().casefold()) for i, line in enumerate(lines) if (m := HEADING.match(line.rstrip("\r\n")))]
    entries = {}
    for n, (start, name) in enumerate(offsets):
        end = offsets[n+1][0] if n+1 < len(offsets) else len(lines)
        entries.setdefault(name, []).append((start, end))
    return lines, entries

def plain(text, name, options):
    lines, entries = blocks(text)
    found = entries.get(name.casefold(), [])
    if len(found) != 1 or name.casefold() in SPECIAL or yes(options["printable"]):
        return False
    start, end = found[0]
    for line in lines[start+1:end]:
        if line.strip().startswith(("#",";")):
            continue
        if line.rstrip().endswith("\\") or key(line.partition("=")[0]) in ("include", "copy", "config backend"):
            return False
    return True

def render(text, name, changes, remove=False):
    lines, entries = blocks(text)
    if name.casefold() not in entries:
        require(not remove)
        return text.rstrip("\r\n") + "\n\n[" + name + "]\n" + "".join("\t%s = %s\n" % item for item in changes.items() if item[1] is not None)
    start, end = entries[name.casefold()][0]
    if remove:
        # Keep comments and spacing outside the removed parameters.
        kept = [l for l in lines[start+1:end] if not l.strip() or l.lstrip().startswith(("#",";"))]
        return "".join(lines[:start] + kept + lines[end:])
    body = []
    pending = dict(changes)
    for line in lines[start+1:end]:
        field = key(line.partition("=")[0])
        field = ALIASES.get(field, field)
        if field not in changes:
            body.append(line)
        elif field in pending:
            value = pending.pop(field)
            if value is not None:
                body.append("\t%s = %s\n" % (field, value))
    insert = ["\t%s = %s\n" % item for item in pending.items() if item[1] is not None]
    header = lines[start].rstrip("\r\n") + "\n"
    return "".join(lines[:start] + [header] + insert + body + lines[end:])

def valid_path(path):
    return (path.startswith("/") and path != "/" and not path.startswith("//") and path == os.path.normpath(path)
            and path == path.strip() and not re.search(r'[\x00-\x1f%\\"]', path))

def valid_name(name):
    return (re.fullmatch(r"[\w .@$-]{1,80}", name) and name == name.strip() and name not in (".","..")
            and name.casefold() not in SPECIAL)

def account(name):
    require(IDENT.fullmatch(name))
    try:
        return pwd.getpwnam(name)
    except KeyError:
        require(False, "USER")

def group(name):
    require(IDENT.fullmatch(name))
    try:
        return grp.getgrnam(name)
    except KeyError:
        require(False, "USER")

def system_users():
    return sorted(p.pw_name for p in pwd.getpwall() if p.pw_uid > 0 and p.pw_uid != 65534 and IDENT.fullmatch(p.pw_name))

def memberships(name):
    try:
        p = pwd.getpwnam(name)
    except KeyError:
        return []
    result = []
    for gid in os.getgrouplist(name,p.pw_gid):
        with contextlib.suppress(KeyError):
            result.append(grp.getgrgid(gid).gr_name)
    return sorted(result)

def accounts():
    # Parse account flags only. Never collect the passdb hash export.
    output = run("pdbedit", "-L", "-v", optional=True)
    if output is None:
        return None
    result = []
    for block in re.split(r"(?m)^\s*Unix username:\s*", output)[1:]:
        name = block.splitlines()[0].strip()
        match = re.search(r"Account Flags:\s*\[([^\]]*)\]", block)
        if not match or not IDENT.fullmatch(name):
            continue
        groups = []
        uid = -1
        try:
            p = pwd.getpwnam(name)
            uid = p.pw_uid
            groups = memberships(name)
        except KeyError:
            pass
        result.append(dict(name=name, uid=uid, groups=groups, locked="D" in match[1] or "L" in match[1]))
    return sorted(result, key=lambda a:a["name"])

def samba_user(req):
    name = req["user"]
    user = account(name)
    require(user.pw_uid > 0 and user.pw_uid != 65534, "USER")
    known = accounts()
    require(known is not None, "PERMISSION")
    exists = any(u["name"] == name for u in known)
    op = req["action"]
    require(exists == (op != "add"), "CHANGED")
    if op in ("add","password"):
        password = req["password"]
        require(password and len(password.encode()) <= 255 and not re.search(r"[\x00\r\n]", password), "PASSWORD")
        run("smbpasswd", "-s", *(["-a"] if op == "add" else []), name, data=(password + "\n").encode() * 2)
    else:
        run("smbpasswd", "-d" if op == "lock" else "-e", name)

def active(service):
    if run("systemctl", "is-active", service, optional=True) is not None:
        return True
    if service == "smbd":
        return run("smbcontrol", "smbd", "ping", optional=True) is not None
    return run("service", service, "status", optional=True) is not None

def samba_inventory(text, rev, defaults, shares):
    users = accounts()
    build = run("smbd", "-b", optional=True) or ""
    mdns = (any(flag in build for flag in ("WITH_AVAHI", "HAVE_AVAHI","HAVE_DNSSD","WITH_DNSSD"))
            and yes(defaults.get("multicast dns register","yes"))
            and active("avahi-daemon"))
    root = os.geteuid() == 0
    lines, sections = blocks(text)
    def overrides(name):
        explicit = []
        for start, end in sections.get(name.casefold(), []):
            for line in lines[start+1:end]:
                field = key(line.partition("=")[0])
                field = ALIASES.get(field,field)
                if field in INHERITABLE:
                    explicit.append(field)
        return explicit
    server = {k:defaults.get(k,"") for k in SETTINGS | FORCED | {"vfs objects","fruit:resource"}}
    return dict(revision=rev, minimum=dialect(defaults.get("server min protocol","SMB2_02")), maximum=dialect(defaults.get("server max protocol","SMB3")), admin=root, mdns=mdns, guest=defaults.get("guest account") or "nobody",
                users=users, guestGroups=memberships(defaults.get("guest account") or "nobody"), system=system_users(), groups=sorted(g.gr_name for g in grp.getgrall() if IDENT.fullmatch(g.gr_name)),
                running=active("smbd"),
                serverOptions=server, settingsEditable=plain_global(text),
                shares=[dict(name=name, options=opt, overrides=overrides(name), editable=plain(text, name, opt) and valid_name(name),
                             days=retention(name) if valid_name(name) else 0)
                        for name,opt in shares.items()])

def module_names(opt):
    return tokens(opt.get("vfs objects", ""))

def principals(value):
    require(len(value.encode()) <= 4096 and not re.search(r"[\x00-\x1f]", value))
    names = tokens(value)
    require(not value or names)
    for token in names:
        if token.startswith(("@","+")):
            group(token[1:])
        else:
            account(token)
    return " ".join(names)

def parameters(req, old):
    changes = {}
    for k in req.get("inherit", []):
        require(req["action"] == "update" and k in INHERITABLE and k not in req.get("fields",{}))
        changes[k] = None
    for k,v in req.get("fields", {}).items():
        require(isinstance(v,str))
        if k == "path":
            require(valid_path(v), "PATH")
        elif k in FORCED:
            require(req["action"] in ("update","create"))
            if v and k == "force user":
                require(account(v).pw_uid != 0, "USER")
            elif v:
                require(group(v.removeprefix("+")).gr_gid != 0, "USER")
        elif k in LISTS:
            v = principals(v)
        elif k in ("available", "browseable", "read only", "guest ok"):
            require(v in ("yes","no"))
        elif k == "fruit:metadata":
            require(v in ("stream","netatalk"))
        elif k == "fruit:time machine max size":
            require(re.fullmatch(r"[1-9][0-9]{0,7}[KMGT]|0", v))
        else:
            require(False)
        changes[k] = v
    modules = module_names(old)
    if "fruit" in req or "recycle" in req:
        require(all(re.fullmatch(r"[\w-]+", m) for m in modules), "COMPLEX")
        if "fruit" in req:
            require(req["fruit"] or not yes(old.get("fruit:time machine","no")))
            if not req["fruit"]:
                modules = [m for m in modules if m != "fruit"]
            else:
                if "streams_xattr" not in modules:
                    modules.append("streams_xattr")
                if "fruit" not in modules:
                    modules.insert(modules.index("streams_xattr"), "fruit")
        if "recycle" in req:
            modules = [m for m in modules if m != "recycle"]
            if req["recycle"]:
                modules.append("recycle")
                changes.update({"recycle:repository":".recycle/%U", "recycle:keeptree":"yes",
                                "recycle:versions":"yes", "recycle:touch_mtime":"yes"})
        if modules != module_names(old):
            changes["vfs objects"] = " ".join(modules)
    if req["action"] == "machine":
        require(req.get("fruit") and "fruit:time machine max size" in changes and valid_path(changes.get("path","")))
        who = account(req["user"])
        require(who.pw_uid > 0 and any(u["name"] == who.pw_name and not u["locked"] for u in (accounts() or [])), "USER")
        changes.update({"fruit:time machine":"yes","valid users":who.pw_name,"read only":"no",
                        "guest ok":"no","guest only":"no","available":"yes","browseable":"yes"})
    return changes


# Each enabled policy gets a root-owned job. No paths or share names enter
# the cron command. A job becomes inert if the path or its identity changes.
CLEANER = r'''
import os, stat, subprocess, time
def param(key):
    return subprocess.check_output(["/usr/bin/testparm","-s","--section-name="+name,"--parameter-name="+key],
                                   stderr=subprocess.DEVNULL, text=True).strip()
if (param("path") != path or "recycle" not in param("vfs objects").split()
        or param("recycle:repository") != ".recycle/%U" or param("recycle:touch_mtime").lower() != "yes"):
    raise SystemExit(0)
flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
fd = os.open("/",flags)
for part in path.split("/")[1:]:
    child = os.open(part,flags,dir_fd=fd)
    os.close(fd)
    fd = child
info = os.fstat(fd)
if (info.st_dev, info.st_ino) != identity:
    raise SystemExit(0)
try:
    trash = os.open(".recycle",flags,dir_fd=fd)
except FileNotFoundError:
    raise SystemExit(0)
if (os.fstat(trash).st_dev, os.fstat(trash).st_ino) != trash_identity:
    raise SystemExit(0)
cutoff = time.time() - days*86400
for root, dirs, files, parent in os.fwalk(".",dir_fd=trash,follow_symlinks=False):
    dirs[:] = [d for d in dirs if os.stat(d,dir_fd=parent,follow_symlinks=False).st_dev == info.st_dev]
    if root == "." or os.fstat(parent).st_dev != info.st_dev:
        continue
    for f in files:
        try:
            s = os.stat(f,dir_fd=parent,follow_symlinks=False)
            if stat.S_ISREG(s.st_mode) and s.st_dev == info.st_dev and max(s.st_mtime,s.st_ctime) < cutoff:
                os.unlink(f,dir_fd=parent)
        except FileNotFoundError:
            pass
'''
MARK = "# VaultMonitor SMB v1\n"

def job_paths(name):
    import hashlib
    job = "vaultmonitor-smb-" + hashlib.sha256(name.casefold().encode()).hexdigest()[:20]
    return CONF.parent / (job+".py"), CRON / job

def retention(name):
    script, _ = job_paths(name)
    try:
        if script.is_symlink() or not script.is_file():
            return 0
        with script.open() as f:
            if f.readline() == MARK:
                return int(f.readline().split("=")[1])
    except (OSError,ValueError,IndexError):
        pass
    return 0

def atomic(path, content, mode, owner=None, copy=None):
    if content is None:
        path.unlink(missing_ok=True)
        return
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        temp = Path(f.name)
        try:
            f.write(content)
            f.flush()
            if owner:
                os.fchown(f.fileno(), *owner)
            os.fchmod(f.fileno(), mode)
            if copy and hasattr(os, "listxattr"):
                for attr in os.listxattr(copy):
                    os.setxattr(temp, attr, os.getxattr(copy,attr))
            os.fsync(f.fileno())
            os.replace(temp,path)
        finally:
            temp.unlink(missing_ok=True)

def job_plan(name, days, opt):
    require(type(days) is int and 0 <= days <= 3650)
    script, cron = job_paths(name)
    before = []
    for path in (script, cron):
        require(not path.is_symlink(), "COMPLEX")
        current = path.read_bytes() if path.exists() else None
        require(current is None or current.startswith(MARK.encode()), "COMPLEX")
        before.append(current)
    after = [None,None]
    if days:
        require(CRON.is_dir() and active("cron"), "CRON")
        require(managed_bin(opt) and yes(opt["recycle:touch_mtime"]), "BIN")
        with directory(opt["path"]) as fd:
            s = os.fstat(fd)
            with directory(".recycle",fd) as bucket:
                t = os.fstat(bucket)
                require(t.st_dev == s.st_dev and t.st_uid == 0, "REPOSITORY")
        settings = "days = %d\nname = %r\npath = %r\nidentity = %r\n" % (days, name, opt["path"], (s.st_dev,s.st_ino))
        settings += "trash_identity = %r\n" % ((t.st_dev,t.st_ino),)
        after = [(MARK + settings + CLEANER).encode(), (MARK + "17 3 * * * root /usr/bin/python3 -I " + str(script) + "\n").encode()]
    return [(path, old, new) for path, old, new in zip((script,cron), before, after) if old != new]

@contextlib.contextmanager
def directory(path, start=None, owner=None):
    if start is None:
        require(valid_path(path), "PATH")
        fd, parts = os.open("/", DIR), path[1:].split("/")
    else:
        fd, parts = os.dup(start), path.split("/") if path else []
    try:
        for part in parts:
            require(part not in ("",".","..") and "\x00" not in part, "PATH")
            made = False
            if owner:
                try:
                    os.mkdir(part, mode=0o700, dir_fd=fd)
                    made = True
                except FileExistsError:
                    pass
            child = os.open(part, DIR, dir_fd=fd)
            os.close(fd)
            fd = child
            if made:
                os.fchown(fd, *owner)
        yield fd
    finally:
        os.close(fd)

def ensure_modules(changes):
    required = set(tokens(changes.get("vfs objects",""))) & {"fruit","streams_xattr","recycle"}
    if required:
        build = run("smbd","-b")
        folder = re.search(r"(?m)^\s*MODULESDIR:\s*(.+)$",build)
        require(folder and all((Path(folder[1])/"vfs"/(module+".so")).is_file() for module in required), "MODULES")

@contextlib.contextmanager
def prepare_bucket(path):
    # Otherwise vfs_recycle creates the common parent as 0700, owned by
    # the first person to delete a file. User directories remain private.
    with directory(path) as parent:
        made = False
        try:
            try:
                os.mkdir(".recycle",0o700,dir_fd=parent)
                made = True
            except FileExistsError:
                pass
            with directory(".recycle",parent) as fd:
                s = os.fstat(fd)
                require(s.st_uid == 0 and s.st_dev == os.fstat(parent).st_dev,"REPOSITORY")
                if made:
                    os.fchmod(fd,0o1733)
                else:
                    require(s.st_mode & 0o1003 == 0o1003,"REPOSITORY")
            yield
        except BaseException:
            if made:
                with contextlib.suppress(OSError):
                    os.rmdir(".recycle",dir_fd=parent)
            raise

PROTOCOLS = ["SMB2_02","SMB2_10","SMB3_00","SMB3_02","SMB3_11"]

def dialect(value):
    return {"SMB3":"SMB3_11","SMB2":"SMB2_10"}.get(value,value)

def plain_global(text):
    lines, entries = blocks(text)
    if len(entries.get("global",[])) != 1 or entries.get("globals"):
        return False
    a,b = entries["global"][0]
    return not any(l.rstrip().endswith("\\") or key(l.partition("=")[0]) in ("include","config backend","copy")
                   for l in lines[a+1:b] if not l.strip().startswith(("#",";")))

def global_changes(req, defaults):
    fields = req["fields"]
    require(isinstance(fields,dict) and fields and fields.keys() <= SETTINGS | LIMITS)
    if req["action"] == "protocols":
        require(fields.keys() == LIMITS)
    for k,v in fields.items():
        require(isinstance(v,str))
        if k in GLOBAL_FLAGS:
            require(v in ("yes","no"))
        elif k == "valid users":
            fields[k] = principals(v)
        elif k == "server smb encrypt":
            require(v in ("default","off","if_required","desired","required"))
        elif k == "veto files":
            require(len(v.encode()) <= 4096 and not re.search(r'[\x00-\x1f\x7f%\\"#;]',v))
            if v:
                require(v.startswith("/") and v.endswith("/") and len(v) > 2)
                for pattern in v[1:-1].split("/"):
                    require(pattern.strip() == pattern and pattern not in ("",".","..") and len(pattern.encode()) <= 255)
        else:
            require(v in PROTOCOLS)
    if fields.keys() & (LIMITS | {"server smb encrypt"}):
        opts = {**defaults, **fields}
        low = dialect(opts.get("server min protocol","SMB2_02"))
        high = dialect(opts.get("server max protocol","SMB3"))
        require(low in PROTOCOLS and high in PROTOCOLS and PROTOCOLS.index(low) <= PROTOCOLS.index(high))
        require(opts.get("server smb encrypt") != "required" or high.startswith("SMB3"), "CONFIG")
    return fields

def save_config(req, original, defaults, shares):
    action = req["action"]
    server = action in ("protocols","settings")
    name = "global" if server else req["name"]
    require(server or valid_name(name))
    new = action in ("create","machine")
    remove = action == "remove"
    if server:
        require(plain_global(original),"COMPLEX")
        changes = global_changes(req, defaults)
    elif new:
        require(name.casefold() not in {n.casefold() for n in shares} | set(blocks(original)[1]), "EXISTS")
        require("path" in req["fields"], "PATH")
    else:
        require(name in shares and plain(original,name,shares[name]), "COMPLEX")
    old = shares.get(name, defaults)
    if not server:
        changes = {} if remove else parameters(req, old)
    require(remove or changes or "days" in req)
    if req.get("fruit") and "vfs objects" not in changes:
        ensure_modules({"vfs objects":old.get("vfs objects","")})
    else:
        ensure_modules(changes)
    if "path" in changes and action != "machine":
        with directory(changes["path"]):
            pass
    edited = render(original,name,changes,remove)
    st = CONF.lstat()
    require(stat.S_ISREG(st.st_mode) and st.st_nlink == 1 and stamp(st) == req["revision"], "CHANGED")
    with tempfile.NamedTemporaryFile(dir=CONF.parent) as staged:
        staged.write(edited.encode())
        staged.flush()
        global_after, after = effective(staged.name)
    if server:
        require(shares.keys() == after.keys(), "CONFIG")
        for k,v in changes.items():
            actual = global_after.get(k,"")
            require((dialect(actual) if k in LIMITS else actual) == v, "CONFIG")
        for share,options in shares.items():
            require(all(after[share].get(k) == v for k,v in options.items() if k not in changes), "CONFIG")
    else:
        require(set(after) - {name} == set(shares) - {name} and (name in after) != remove, "CONFIG")
    if not remove and not server:
        for k,v in changes.items():
            value = after[name].get(k,"")
            if v is None:
                v = global_after.get(k,"")
            if k in LISTS or k == "vfs objects":
                require(tokens(value) == tokens(v), "CONFIG")
            else:
                require(v == value, "CONFIG")
    days = 0 if remove or server else req.get("days",retention(name))
    # Keep one unique private backup per commit. Restore the original and the
    # previous cleanup policy if publication or the daemon reload fails.
    require(stamp(CONF.lstat()) == req["revision"] and CONF.read_bytes() == original.encode(), "CHANGED")
    with tempfile.NamedTemporaryFile(prefix="vaultmonitor-smb-",suffix=".bak",dir=BACKUPS,delete=False) as backup:
        backup.write(original.encode())
        backup.flush()
        os.fsync(backup.fileno())
    metadata = (stat.S_IMODE(st.st_mode),(st.st_uid, st.st_gid), CONF)
    installed = False
    jobs = []
    with configuration_backup(CONF, "samba", original.encode(), st), contextlib.ExitStack() as stack:
        leaf = None
        try:
            if action == "machine":
                parent, basename = os.path.split(changes["path"])
                parentfd = stack.enter_context(directory(parent))
                os.mkdir(basename, 0o700, dir_fd=parentfd)
                leaf = basename
                fd = stack.enter_context(directory(leaf, parentfd))
                p = account(req["user"])
                os.fchown(fd,p.pw_uid,p.pw_gid)
                os.fchmod(fd,0o700)
            if not server and not remove and managed_bin(after[name]) and (req.get("recycle") or "path" in changes):
                stack.enter_context(prepare_bucket(after[name]["path"]))
            schedule = job_plan(name,days,after.get(name,{})) if not server and (remove or "days" in req or days) else []
            require(stamp(CONF.lstat()) == req["revision"], "CHANGED")
            atomic(CONF,edited.encode(),*metadata)
            installed = True
            for path, prev, value in schedule:
                atomic(path,value,0o644)
                jobs.append((path,prev))
            run("smbcontrol","smbd","reload-config")
        except BaseException:
            for path,prev in reversed(jobs):
                atomic(path,prev,0o644)
            if installed:
                require(CONF.read_bytes() == edited.encode(), "CHANGED")
                atomic(CONF,original.encode(),*metadata)
                run("smbcontrol","smbd","reload-config",optional=True)
            if leaf:
                with contextlib.suppress(OSError):
                    os.rmdir(leaf,dir_fd=parentfd)
            raise
    return backup.name


def check_access(req, opt, defaults):
    # Drop privileges in a disposable process before asking the kernel. access(2)
    # respects POSIX ACLs and traversal on every component. No probe file is created.
    path = opt["path"]
    require(valid_path(path), "PATH")
    name = req["user"]
    known = accounts()
    if not name or yes(opt["guest only"]):
        name = defaults.get("guest account") or "nobody"
    p = account(opt.get("force user") or name)
    gids = os.getgrouplist(p.pw_name, p.pw_gid)
    gid = p.pw_gid
    force = opt.get("force group","")
    if force:
        target = group(force.lstrip("+")).gr_gid
        if not force.startswith("+") or target in gids:
            gid = target
    require(os.geteuid() == 0 or (os.getuid() == p.pw_uid and os.getgid() == gid), "PERMISSION")
    pid = os.fork()
    if pid == 0:
        try:
            if os.geteuid() == 0:
                os.setgroups(gids)
                os.setgid(gid)
                os.setuid(p.pw_uid)
            bits = sum(mask for mask in (os.X_OK,os.W_OK,os.R_OK) if os.access(path,mask))
            os._exit(bits)
        except BaseException:
            os._exit(64)
    status = os.waitpid(pid,0)[1]
    require(os.WIFEXITED(status) and os.WEXITSTATUS(status) <= 7, "PERMISSION")
    try:
        primary = grp.getgrgid(gid).gr_name
    except KeyError:
        primary = str(gid)
    return dict(identity=p.pw_name, primaryGroup=primary, modes=os.WEXITSTATUS(status), directory=os.path.isdir(path),
                user=next((u for u in known or [] if u["name"] == name),None),
                groups=memberships(name))

def acl(req,opt):
    with directory(opt["path"]) as fd:
        revision = stamp(os.fstat(fd))
        target = "/proc/%s/fd/%s/" % (os.getpid(), fd)
        if req["action"] == "acl":
            return dict(text=run("getfacl","-c","-p","--",target),revision=revision)
        require(revision == req["stamp"], "CHANGED")
        principal = req["user"]
        if principal.startswith("@"):
            ref = "g:" + str(group(principal[1:]).gr_gid)
        else:
            ref = "u:" + str(account(principal).pw_uid)
        mode = req["mode"]
        require(mode in ("rwx","r-x","---","remove"))
        if mode == "remove":
            run("setfacl","-x",ref,"--",target)
        else:
            run("setfacl","-m",ref+":"+mode,"--",target)

def managed_bin(opt):
    return ("recycle" in module_names(opt) and opt.get("recycle:repository") == ".recycle/%U"
            and yes(opt["recycle:keeptree"]))

def original_path(relative):
    parts = relative.split("/")
    require(len(parts) >= 2 and not any(p in ("",".","..") or "\x00" in p for p in parts), "PATH")
    base = re.sub(r"^Copy #[1-9][0-9]* of ","",parts[-1])
    require(base not in ("",".","..") and parts[1] != ".recycle" and base != ".recycle", "PATH")
    return "/".join(parts[1:-1]+[base])

def list_bin(opt):
    require(managed_bin(opt), "BIN")
    rows = []
    with directory(opt["path"]) as root:
        try:
            trash = os.open(".recycle", DIR, dir_fd=root)
        except FileNotFoundError:
            return []
        try:
            device = os.fstat(root).st_dev
            require(os.fstat(trash).st_dev == device, "BIN")
            for folder, dirs, names, fd in os.fwalk(".",dir_fd=trash,follow_symlinks=False):
                dirs[:] = [d for d in dirs if os.stat(d,dir_fd=fd,follow_symlinks=False).st_dev == device]
                if folder == "." or os.fstat(fd).st_dev != device:
                    continue
                for name in names:
                    try:
                        s = os.stat(name,dir_fd=fd,follow_symlinks=False)
                        relative = os.path.join(folder[2:],name)
                        relative.encode()
                        dest = original_path(relative)
                    except (FileNotFoundError, UnicodeEncodeError, SystemExit):
                        continue
                    if stat.S_ISREG(s.st_mode) and s.st_dev == device:
                        rows.append(dict(file=relative, original=dest, stamp=stamp(s), size=s.st_size, modified=s.st_mtime))
                        require(len(rows) <= 12000, "LARGE")
        finally:
            os.close(trash)
    return sorted(rows,key=lambda a:-a["modified"])

def restore(req,opt):
    require(managed_bin(opt), "BIN")
    relative = req["file"]
    dest = original_path(relative)
    with directory(opt["path"]) as root, directory(".recycle/"+os.path.dirname(relative),root) as src:
        name = os.path.basename(relative)
        s = os.stat(name,dir_fd=src,follow_symlinks=False)
        require(stat.S_ISREG(s.st_mode) and s.st_dev == os.fstat(root).st_dev and stamp(s) == req["stamp"],"CHANGED")
        with directory(os.path.dirname(dest),root,owner=(s.st_uid,s.st_gid)) as dst:
            # Hard link first: never overwrite a file created after the preview.
            os.link(name,os.path.basename(dest),src_dir_fd=src,dst_dir_fd=dst,follow_symlinks=False)
            os.unlink(name,dir_fd=src)

def time_machine_files(opt):
    require(yes(opt["fruit:time machine"]), "INVALID")
    result = []
    with directory(opt["path"]) as root:
        device = os.fstat(root).st_dev
        for name in sorted(os.listdir(root)):
            if not name.lower().endswith((".sparsebundle",".backupbundle")):
                continue
            s = os.stat(name,dir_fd=root,follow_symlinks=False)
            if not stat.S_ISDIR(s.st_mode) or s.st_dev != device:
                continue
            latest, size = s.st_mtime, s.st_blocks*512
            def reject(error):
                raise error
            for _,dirs,files,fd in os.fwalk(name,dir_fd=root,follow_symlinks=False,onerror=reject):
                for f in dirs + files:
                    try:
                        child = os.stat(f,dir_fd=fd,follow_symlinks=False)
                    except FileNotFoundError:
                        continue
                    if stat.S_ISLNK(child.st_mode) or child.st_dev != device:
                        if f in dirs:
                            dirs.remove(f)
                        continue
                    latest = max(latest,child.st_mtime)
                    size += child.st_blocks*512
            result.append(dict(name=name,bytes=size,modified=latest))
    return result

def main(req):
    op = req["action"]
    if op in ("add","lock","unlock","password"):
        return samba_user(req)
    require(CONF.is_file(), "MISSING")
    with contextlib.ExitStack() as stack:
        if op in CONFIG_OPS:
            lock = os.open(CONF.parent, DIR)
            stack.callback(os.close,lock)
            fcntl.flock(lock, fcntl.LOCK_EX)
        revision = stamp(CONF.lstat())
        source = CONF.read_bytes().decode()
        defaults, shares = effective(CONF)
        if op == "inventory":
            return samba_inventory(source,revision,defaults,shares)
        require(req.get("revision") == revision, "CHANGED")
        if op in CONFIG_OPS:
            return save_config(req,source,defaults,shares)
        require(req["name"] in shares, "CHANGED")
        opt = shares[req["name"]]
        require(valid_path(opt["path"]), "PATH")
        if op == "check":
            return check_access(req,opt,defaults)
        if op in ("acl","setacl"):
            return acl(req,opt)
        if op == "backups":
            return time_machine_files(opt)
        if op == "usage":
            return int(run("du","-skx","--",opt["path"],timeout=90).split()[0])*1024
        if op == "bin":
            return list_bin(opt)
        if op == "restore":
            return restore(req,opt)
        require(False)

if __name__ == "__main__":
    try:
        result = main(json.load(sys.stdin))
        if result is not None:
            print(json.dumps(result) if not isinstance(result,str) else result)
    except FileExistsError:
        require(False,"EXISTS")
    except PermissionError:
        require(False,"PERMISSION")
    except (NotADirectoryError,FileNotFoundError):
        require(False,"PATH")
    except subprocess.TimeoutExpired:
        require(False,"TIMEOUT")
    except (ValueError, KeyError, TypeError, UnicodeError):
        require(False)
    except OSError as error:
        raise SystemExit(error.strerror)
