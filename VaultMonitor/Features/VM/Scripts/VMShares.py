"""Persistent libvirt directory exports. Guest mounts are explicit and temporary."""
import pwd

SHARE_ALIAS = "ua-vaultmonitor-share-"
SHARE_RAM = "{urn:vaultmonitor:shares}memory"
SHARE_TAG = r"[A-Za-z0-9][A-Za-z0-9_.-]{0,35}"


def share_support(conn):
    devices = b""
    with contextlib.suppress(OSError, ValueError, subprocess.SubprocessError):
        devices = run("/usr/bin/qemu-system-x86_64", "-device", "help", timeout=5)
    daemon = shutil.which("virtiofsd", path="/usr/libexec:/usr/lib/qemu:/usr/lib/virtiofsd:/usr/bin")
    version = ()
    if daemon:
        with contextlib.suppress(OSError, ValueError, subprocess.SubprocessError):
            match = re.search(rb"(\d+)\.(\d+)\.(\d+)", run(daemon, "--version", timeout=5))
            if match:
                version = tuple(map(int, match.groups()))
    virtio = bool(daemon and b"vhost-user-fs-pci" in devices and conn.getLibVersion() >= 6_002_000)
    return dict(virtiofs=virtio, nineP=b"virtio-9p-pci" in devices,
                virtioReadonly=virtio and conn.getLibVersion() >= 11_000_000 and version >= (1, 13, 0))


def share_row(node):
    def attr(element, key, fallback=""):
        child = node.find(element)
        return child.get(key, fallback) if child is not None else fallback

    tag, path = attr("target", "dir"), attr("source", "dir")
    driver, alias = attr("driver", "type", "path"), attr("alias", "name")
    method = {"virtiofs": "virtiofs", "path": "9p"}.get(driver, "other")
    managed = bool(node.get("type") == "mount" and path and method != "other"
                   and re.fullmatch(SHARE_TAG, tag) and re.fullmatch(SHARE_ALIAS + "[0-9a-f]{24}", alias))
    return dict(id=alias or digest(tag, path, driver), path=path, tag=tag, method=method,
                readonly=node.find("readonly") is not None, managed=managed)


def share_rows(tree, live=None):
    rows = [share_row(f) for f in tree.findall("devices/filesystem")]
    active = [share_row(f) for f in live.findall("devices/filesystem")] if live is not None else []
    return [dict(row, live=row in active) for row in rows]


def share_alias(base, path, tag):
    # Bind to the directory itself, including across a mount being replaced
    # at the same path. Linux device numbers can change across reboots.
    return SHARE_ALIAS + digest(str(base), str(path), tag, os.statvfs(path).f_fsid, path.stat().st_ino)[:24]


def overlaps(first, second):
    return first == second or first in second.parents or second in first.parents


def check_pool_shares(conn, target):
    for domain in conn.listAllDomains(0):
        definitions = [config(domain)]
        if domain.isActive() and domain.isPersistent():
            definitions.append(domain.XMLDesc(0))
        for definition in definitions:
            for entry in share_rows(ET.fromstring(definition)):
                if entry["path"]:
                    require(not overlaps(Path(os.path.realpath(entry["path"])), target), "VM_SHARE_STORAGE")


def share_path(conn, base, raw, creating=False):
    require(isinstance(raw, str) and raw.isprintable() and raw == str(Path(raw)), "VM_SHARE_PATH")
    path = Path(raw)
    require(path.is_absolute() and ".." not in path.parts and base in path.parents
            and (base != Path("/") or raw.startswith("/srv/"))
            and not any(p.startswith(".") for p in path.relative_to(base).parts)
            and path.resolve() == path, "VM_SHARE_PATH")
    if base != Path("/"):
        require(not overlaps(path, base / "VirtualMachines" / "backups"), "VM_SHARE_STORAGE")
    # Reject nested/bind mounts too, including those omitted from the writable pool list.
    for line in Path("/proc/self/mountinfo").read_text().splitlines():
        target = Path(re.sub(r"\\([0-7]{3})", lambda m: chr(int(m[1], 8)), line.split()[4]))
        if target == path or path in target.parents or (base in target.parents and target in path.parents):
            raise ValueError("VM_SHARE_MOUNT")
    for p in conn.listAllStoragePools(0):
        location = ET.fromstring(p.XMLDesc(0)).findtext("target/path")
        if location:
            pool = Path(os.path.realpath(location))
            require(not overlaps(pool, path), "VM_SHARE_STORAGE")
    for d in conn.listAllDomains(0):
        for source in ET.fromstring(config(d)).findall("devices/disk/source"):
            if source.get("file"):
                require(path not in Path(os.path.realpath(source.get("file"))).parents, "VM_SHARE_STORAGE")
    subject = path.parent if creating else path
    require(subject.is_dir() and subject.stat().st_dev == base.stat().st_dev, "VM_SHARE_PATH")
    return path


def validate_shared_paths(conn, tree):
    for row in share_rows(tree):
        if not row["managed"]:
            continue
        path = Path(row["path"])
        # If a data drive is missing, never export the directory underneath it.
        base = max((Path(m["id"]) for m in mounts() if Path(m["id"]) in path.parents),
                   key=lambda p: len(p.parts), default=None)
        require(base is not None, "VM_SHARE_MOUNT")
        share_path(conn, base, str(path))
        require(share_alias(base, path, row["tag"]) == row["id"], "VM_SHARE_MOUNT")


def share_memory(tree):
    # Mark only the two elements that VaultMonitor created. Preserve any
    # administrator-defined memory backing, NUMA policy or later customisation.
    virtio = tree.find("devices/filesystem/driver[@type='virtiofs']") is not None
    ram = tree.find("memoryBacking")
    meta = tree.find("metadata")
    marker = meta.find(SHARE_RAM) if meta is not None else None
    if virtio:
        require(tree.find("launchSecurity") is None and
                all(n.get("memAccess", "shared") == "shared" for n in tree.findall("cpu/numa/cell")),
                "VM_SHARE_MEMORY")
        if ram is not None:
            require(ram.find("access[@mode='shared']") is not None and
                    (ram.find("source[@type='memfd']") is not None or ram.find("hugepages") is not None or
                     ram.find("source[@type='file']") is not None), "VM_SHARE_MEMORY")
            return
        ram = ET.SubElement(tree, "memoryBacking")
        ET.SubElement(ram, "source", type="memfd")
        ET.SubElement(ram, "access", mode="shared")
        if meta is None:
            meta = ET.SubElement(tree, "metadata")
        if marker is None:
            ET.SubElement(meta, SHARE_RAM)
    elif marker is not None:
        if ram is not None and not ram.attrib and len(ram) == 2 and \
                [(n.tag, n.attrib) for n in ram] == [("source", {"type": "memfd"}), ("access", {"mode": "shared"})]:
            tree.remove(ram)
        meta.remove(marker)
        if not len(meta) and not meta.attrib:
            tree.remove(meta)


def find_share(tree, ref):
    for node in tree.findall("devices/filesystem"):
        row = share_row(node)
        if row["managed"] and row["id"] == ref:
            return node
    raise ValueError("VM_KVM_CHANGED")


def configure_share(conn, tree, r):
    devices = tree.find("devices")
    old = find_share(tree, r["ref"]) if r["ref"] else None
    if r["op"] == "detachShare":
        require(old is not None)
        devices.remove(old)
        share_memory(tree)
        return None
    method, tag, readonly = r["method"], r["tag"], r["readonly"]
    require(type(readonly) is bool and method in ("virtiofs", "9p"))
    require(re.fullmatch(SHARE_TAG, tag), "VM_SHARE_TAG")
    support = share_support(conn)
    require(support["virtiofs" if method == "virtiofs" else "nineP"], "VM_SHARE_DRIVER")
    require(method != "virtiofs" or not readonly or support["virtioReadonly"], "VM_SHARE_READONLY")
    base = mount_root(r)
    path = share_path(conn, base, r["path"])
    for node in devices.findall("filesystem"):
        if node is old:
            continue
        other = share_row(node)
        require(other["tag"] != tag, "VM_SHARE_DUPLICATE")
        if other["path"]:
            existing = Path(os.path.realpath(other["path"]))
            require(not overlaps(path, existing), "VM_SHARE_DUPLICATE")
    if old is not None:
        devices.remove(old)
    node = ET.SubElement(devices, "filesystem", type="mount",
                         accessmode="passthrough" if method == "virtiofs" else "mapped")
    ET.SubElement(node, "driver", type="virtiofs" if method == "virtiofs" else "path")
    ET.SubElement(node, "source", dir=str(path))
    ET.SubElement(node, "target", dir=tag)
    if readonly:
        ET.SubElement(node, "readonly")
    ET.SubElement(node, "alias", name=share_alias(base, path, tag))
    if old is not None and old.find("address") is not None:
        node.append(old.find("address"))
    share_memory(tree)
    info = path.stat()
    return digest(str(path), info.st_dev, info.st_ino, method, tag, readonly)


def check_share(conn, r):
    _, tree = current(conn, r, offline=True)
    return dict(token=configure_share(conn, tree, r))


# Fixed guest-side operations, never an arbitrary command from the client.
# Validate the actual live export and pass its tag as a positional argument.
GUEST_SHARE = r"""
set -eu
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH
action=$1
tag=$2
kind=$3
options=$4
dest=/mnt/$tag
test -r /proc/self/mounts && test -d /mnt && ! test -L /mnt && ! test -L "$dest" || exit 10
status=$(awk -v path="$dest" -v src="$tag" -v fs="$kind" '
    $2 == path { count++; if ($1 == src && $3 == fs) ok=1 }
    END { print count == 0 ? "empty" : count == 1 && ok ? "same" : "other" }' /proc/self/mounts)
if [ "$action" = unmountShare ]; then
    [ "$status" = same ] || exit 11
    exec umount -- "$dest"
fi
[ "$status" != same ] || exit 0
[ "$status" = empty ] || exit 12
if [ -e "$dest" ]; then
    test -d "$dest" && contents=$(ls -A -- "$dest") && test -z "$contents" || exit 12
else
    mkdir -- "$dest"
fi
exec mount -t "$kind" -o "$options" "$tag" "$dest"
"""


def mount_in_guest(d, tree, r):
    require(state(d) == "running", "VM_KVM_CHANGED")
    live = ET.fromstring(d.XMLDesc(0))
    require(guest_agent_connected(live), "VM_SHARE_AGENT")
    row = share_row(find_share(tree, r["ref"]))
    require(row == share_row(find_share(live, r["ref"])), "VM_KVM_CHANGED")
    opts = ("trans=virtio,version=9p2000.L," if row["method"] == "9p" else "") + "nodev,nosuid"
    opts += ",ro" if row["readonly"] else ",rw"

    def agent(command, args):
        import libvirt_qemu
        payload = json.dumps({"execute": command, "arguments": args})
        return json.loads(libvirt_qemu.qemuAgentCommand(d, payload, 10, 0))["return"]

    try:
        args = ["-c", GUEST_SHARE, "vaultmonitor", r["op"], row["tag"], row["method"], opts]
        pid = agent("guest-exec", {"path": "/bin/sh", "arg": args})["pid"]
        deadline = time.monotonic() + 20
        while True:
            status = agent("guest-exec-status", {"pid": pid})
            if status["exited"]:
                break
            require(time.monotonic() < deadline, "VM_SHARE_TIMEOUT")
            time.sleep(0.2)
    except (ImportError, KeyError, TypeError, lv.libvirtError):
        raise ValueError("VM_SHARE_AGENT")
    code = status.get("exitcode")
    require(code != 11, "VM_SHARE_NOT_MOUNTED")
    require(code not in (10, 12), "VM_SHARE_OCCUPIED")
    require(code == 0, "VM_SHARE_GUEST")


def change_share(conn, r):
    if r["op"] in ("mountShare", "unmountShare"):
        d, tree = current(conn, r)
        mount_in_guest(d, tree, r)
        return {}
    d, _ = current(conn, r, offline=True)
    if r["op"] == "shareFolder":
        base = mount_root(r)
        path = share_path(conn, base, r["path"], creating=True)
        gid = None
        if os.geteuid() == 0:
            with contextlib.suppress(KeyError):
                gid = pwd.getpwnam("libvirt-qemu").pw_gid
        create_pool_directory(base, path, exclusive=True, share_gid=gid)
        return dict(path=str(path))
    tree = ET.fromstring(d.XMLDesc(lv.VIR_DOMAIN_XML_INACTIVE | lv.VIR_DOMAIN_XML_SECURE))
    token = configure_share(conn, tree, r)
    if r["op"] == "saveShare":
        require(r["token"] == token, "VM_KVM_CHANGED")
    current(conn, r, offline=True)
    conn.defineXML(xml(tree))
    return {}
