import json, os, re, stat, subprocess, sys
from pathlib import Path

def check(ok):
    if not ok:
        sys.exit("VM_PARTITION")

UNIT_DIR = Path("/etc/systemd/system")
PROTECTED = {"boot","sys","opt","usr","proc","root","bin","etc","dev","sbin","lib","lib64"}
def allowed(path):
    folder = Path(path)
    return (path.startswith("/") and path == os.path.normpath(path) and not path.startswith("//")
            and not re.search(r"[\x00-\x1f]",path) and len(folder.parts)>=2 and folder.parts[1] not in PROTECTED
            and path not in ("/var","/home","/srv","/run","/tmp","/media","/mnt","/var/lib","/var/log","/var/tmp","/var/cache","/run/user"))

def output(*args):
    return subprocess.check_output(args, text=True, stdin=subprocess.DEVNULL, env={"PATH":"/usr/sbin:/usr/bin:/sbin:/bin","LC_ALL":"C.UTF-8"}).strip()

def escape(path, suffix):
    return output("systemd-escape","--path","--suffix="+suffix,"--",path)

def unit_rows(names):
    result = []
    for i in range(0,len(names),64):
        records = output("systemctl","show","--no-pager","--property=Id,ActiveState,Where,What,UnitFileState,FragmentPath,LoadState",
                         "--",*names[i:i+64])
        for record in records.split("\n\n"):
            fields = dict(line.split("=",1) for line in record.splitlines() if "=" in line)
            name = fields.get("Id","")
            if not name.endswith((".mount",".automount")) or not fields.get("Where"):
                continue
            what = fields.get("What","")
            source = re.sub(r"^//[^/]*@","//",what)
            dev = os.path.realpath(what) if what.startswith("/dev/") else ""
            result.append(dict(name=name,where=fields["Where"],what=source,device=dev,
                file=fields.get("FragmentPath",""),boot=fields.get("UnitFileState",""),
                status=fields.get("ActiveState",""),loaded=fields.get("LoadState")=="loaded"))
    return result

def mount_units():
    if not Path("/run/systemd/system").is_dir():
        sys.exit("VM_SYSTEMD")
    names = set()
    for op in ("list-units","list-unit-files"):
        listing = output("systemctl",op,"--type=mount,automount","--all","--plain","--no-pager","--no-legend")
        for line in listing.splitlines():
            tokens = line.split()
            if tokens and tokens[0].endswith((".mount",".automount")):
                names.add(tokens[0])
    return unit_rows(sorted(names))

def unit_action(req):
    item = req["unit"]
    path,name = item["where"],item["name"]
    check(allowed(path) and name in (escape(path,"mount"),escape(path,"automount")))
    check(unit_rows([name])==[item] and item["loaded"])
    op = req["operation"]
    check(op in ("start","stop","enable","disable"))
    if op in ("enable","disable"):
        check(item["boot"]==("disabled" if op=="enable" else "enabled"))
    else:
        check(bool(item["file"]) and (item["status"]=="active" if op=="stop" else item["status"] in ("inactive","failed")))
    subprocess.run(["systemctl","--no-ask-password",op,"--",name],check=True)

def unit_files(req,flags):
    path = req["path"]
    check(allowed(path) and not re.search(r'[%\\"]',path) and path == path.strip())
    check(re.fullmatch(r"[a-zA-Z0-9-]+",req["uuid"]) and re.fullmatch(r"[a-zA-Z0-9._-]+",req["filesystem"]))
    mount = escape(path,"mount")
    auto = escape(path,"automount")
    files = {mount:"[Unit]\nDescription=VaultMonitor volume\n\n[Mount]\nWhat=/dev/disk/by-uuid/"+req["uuid"]+
        "\nWhere="+path+"\nType="+req["filesystem"]+"\nOptions="+flags+"\n\n[Install]\nWantedBy=local-fs.target\n"}
    if req["method"]=="automount":
        files[auto]="[Unit]\nDescription=VaultMonitor on-demand volume\n\n[Automount]\nWhere="+path+"\n\n[Install]\nWantedBy=local-fs.target\n"
    return files

def install_units(req,flags):
    import tempfile
    files = unit_files(req,flags)
    check(Path("/run/systemd/system").is_dir())
    for suffix in ("mount","automount"):
        name = escape(req["path"],suffix)
        load = subprocess.run(["systemctl","show","-p","LoadState","--value","--",name],text=True,capture_output=True)
        check(load.stdout.strip()=="not-found" and not os.path.lexists(UNIT_DIR/name))
    created = []
    with tempfile.TemporaryDirectory() as work:
        paths = []
        for name,text in files.items():
            path = Path(work)/name
            path.write_text(text)
            paths.append(str(path))
        subprocess.run(["systemd-analyze","verify",*paths],check=True)
    try:
        for name,text in files.items():
            dest = UNIT_DIR/name
            with dest.open("x") as stream:
                created.append((dest,text))
                stream.write(text)
                stream.flush()
                os.fchmod(stream.fileno(),0o644)
        subprocess.run(["systemctl","daemon-reload"],check=True)
    except BaseException:
        for dest,text in created:
            if dest.read_text() == text:
                dest.unlink()
        subprocess.run(["systemctl","daemon-reload"])
        raise
    # Keep verified files if start fails so the cause can be inspected.
    subprocess.run(["systemctl","--no-ask-password","start","--",next(reversed(files))],check=True)

def partition_info(dev):
    rows = json.loads(output("lsblk", "-dnJ", "-o", "KNAME,TYPE,UUID,FSTYPE,MOUNTPOINTS", dev))["blockdevices"]
    check(len(rows) == 1 and rows[0]["kname"] == dev[5:] and rows[0]["type"] == "part")
    return rows[0]

def unmount_partition(req, dev):
    path = req["path"]
    # Never fall back to umount if a unit appeared, disappeared or changed
    # since the user confirmed the list of affected units.
    units = mount_units() if Path("/run/systemd/system").is_dir() else []
    current = [u for u in units if u["where"] == path and u["file"] and
               (u["name"].endswith(".mount") or u["status"] == "active")]
    current.sort(key=lambda u: u["name"])
    if current != sorted(req.get("units", []), key=lambda u: u["name"]):
        sys.exit("VM_MOUNT_CHANGED")
    if current:
        names = [u["name"] for u in current]
        mount = escape(path, "mount")
        check(names == [mount] or names == [escape(path, "automount"), mount])
        check(all(u["loaded"] and u["status"] == "active" and u["device"] in ("", dev) for u in current))
        # Stop both in a single systemd transaction. No disable or unit-file edit.
        args = ["systemctl", "--no-ask-password", "stop", "--", *names]
    else:
        args = ["umount", "--", path]

    # An autofs trigger may be stacked under the actual filesystem. Look up
    # the mounted device without accessing the directory and firing the trigger.
    mounts = output("findmnt", "-rn", "--nocanonicalize", "-o", "MAJ:MIN,FSTYPE", "--mountpoint", path)
    sources = [line.split()[0] for line in mounts.splitlines() if not line.endswith(" autofs")]
    num = os.stat(dev).st_rdev
    check(sources == ["%d:%d" % (os.major(num), os.minor(num))])
    subprocess.run(args, stdin=subprocess.DEVNULL, check=True)
    if path in (partition_info(dev)["mountpoints"] or []):
        sys.exit("VM_STILL_MOUNTED")

def mount_partition(req):
    device = req["device"]
    path = req["path"]
    check(re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_.-]{0,80}",device))
    folder = Path(path)
    check(allowed(path))
    dev = "/dev/"+device
    check(stat.S_ISBLK(os.stat(dev).st_mode))
    item = partition_info(dev)
    check(item["uuid"] and item["uuid"] == req["uuid"] and item["fstype"] == req["filesystem"])
    mounted = list(filter(None,item["mountpoints"] or []))
    if req["unmount"]:
        check(path in mounted)
        return unmount_partition(req, dev)
    check(not mounted and folder.resolve() == folder and folder.parent.is_dir() and not folder.is_symlink())
    if not folder.exists():
        folder.mkdir(mode=0o755)
    check(folder.is_dir() and not os.path.ismount(path) and not any(folder.iterdir()))
    flags = "nosuid,nodev," + ("ro" if req["readOnly"] else "rw")
    if req.get("method") in ("mount","automount"):
        return install_units(req,flags)
    args = ["mount","-o",flags,"--",dev,path]
    sys.exit(subprocess.run(args,stdin=subprocess.DEVNULL).returncode)

if __name__ == "__main__":
    try:
        req = json.load(sys.stdin)
        if req.get("action")=="units":
            print(json.dumps(mount_units()))
        elif req.get("action")=="unit":
            unit_action(req)
        else:
            mount_partition(req)
    except (OSError,ValueError,KeyError,subprocess.CalledProcessError) as error:
        sys.exit(str(error))
