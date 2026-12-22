import select
import signal


def offline_drive(conn, r, secure=False):
    d, tree = current(conn, r, offline=True)
    require(not d.snapshotNum(0), "VM_KVM_SNAPSHOT")
    try:
        require(not d.listAllCheckpoints(0), "VM_DISK_HISTORY")
    except lv.libvirtError as e:
        if e.get_error_code() != lv.VIR_ERR_NO_SUPPORT:
            raise
    if secure:
        tree = ET.fromstring(d.XMLDesc(lv.VIR_DOMAIN_XML_INACTIVE | lv.VIR_DOMAIN_XML_SECURE))
    for disk in tree.findall("devices/disk"):
        src, target, driver = disk.find("source"), disk.find("target"), disk.find("driver")
        if target is None or target.get("dev") != r["device"]:
            continue
        require(src is not None and src.get("file") == r["image"], "VM_KVM_CHANGED")
        require(disk.get("device") == "disk" and disk.get("type") == "file" and
                driver is not None and driver.get("type") in ("raw", "qcow2") and
                all(disk.find(tag) is None for tag in ("readonly", "shareable", "transient", "encryption",
                    "source/slices", "source/encryption", "backingStore/source", "dataStore", "mirror")),
                "VM_KVM_DISK")
        return tree, src, driver
    raise ValueError("VM_KVM_CHANGED")


def disk_discard(conn, r):
    if r["op"] == "discard":
        tree, _, driver = offline_drive(conn, r, secure=True)
        require(r["mode"] in ("unmap", "ignore"))
        if r["mode"] == "ignore" and driver.get("detect_zeroes") == "unmap":
            driver.set("detect_zeroes", "on")
        driver.set("discard", r["mode"])
        conn.defineXML(xml(tree))
        return
    d, _ = current(conn, r)
    require(state(d) == "running", "VM_KVM_CHANGED")
    live = ET.fromstring(d.XMLDesc(0))
    require(any(disk.get("device") == "disk" and disk.find("driver[@discard='unmap']") is not None
                for disk in live.findall("devices/disk")), "VM_TRIM_DISCARD")
    require(guest_agent_connected(live), "VM_TRIM_AGENT")
    try:
        run("virsh", "-c", URI, "domfstrim", d.UUIDString(), timeout=120)
    except (OSError, ValueError, subprocess.SubprocessError):
        raise ValueError("VM_TRIM_FAILED")


def disk_source(conn, r, secure=False):
    pool, directory = get_pool(conn, r)
    path = Path(r["image"])
    require(path.parent == directory and path.resolve() == path and str(path) == r["image"]
            and not path.name.startswith(".") and path.suffix.lower() in (".img", ".raw", ".qcow2"),
            "VM_KVM_PATH")
    token = file_token(path)
    require((r["op"] == "diskInfo" and not r.get("imageStamp")) or token == r["imageStamp"], "VM_KVM_CHANGED")
    guest = offline_drive(conn, r, secure) if r.get("id") else None
    require(not in_use(conn, path, r.get("id"), r.get("device")), "VM_DISK_BUSY")
    fmt = image_format(path)
    require(not guest or guest[2].get("type") == fmt, "VM_KVM_DISK")
    return pool, path, token, fmt, guest


def inspect_image(path, fmt):
    info = json.loads(run("qemu-img", "info", "--output=json", "-f", fmt, str(path)))
    data = info.get("format-specific", {}).get("data", {})
    require(not info.get("snapshots") and not data.get("bitmaps"), "VM_DISK_HISTORY")
    require(not any(info.get(k) for k in ("encrypted", "backing-filename", "dirty-flag")) and
            not any(data.get(k) for k in ("corrupt", "data-file", "encrypt")) and
            info["format"] == fmt and info["virtual-size"] > 0, "VM_KVM_DISK")
    if fmt == "raw":
        require(info["virtual-size"] == path.stat().st_size, "VM_KVM_DISK")
    return info["virtual-size"]


def disk_info(conn, r):
    _, path, token, fmt, _ = disk_source(conn, r)
    size = inspect_image(path, fmt)
    measured = json.loads(run("qemu-img", "measure", "--output=json", "-f", fmt, "-O", "qcow2", str(path)))
    extension = ".raw" if fmt == "qcow2" else ".qcow2"
    suggestion = path.with_suffix(extension)
    if len(os.fsencode(suggestion.name)) > 255:
        suggestion = path.parent / ("disk" + extension)
    if suggestion.exists() or suggestion.is_symlink():
        base = suggestion.stem if len(os.fsencode(suggestion.name)) < 240 else "disk"
        for i in range(2, 1002):
            suggestion = path.parent / (base + "-" + str(i) + extension)
            if not suggestion.exists() and not suggestion.is_symlink():
                break
    require(token == file_token(path), "VM_KVM_CHANGED")
    return dict(stamp=token, format=fmt, virtual=size, allocated=path.stat().st_blocks * 512,
                available=shutil.disk_usage(path.parent).free, estimate=measured["required"], suggestion=suggestion.name)


def disk_destination(conn, r, path, fmt, attached):
    mode = r["mode"]
    require(mode in ("compact", "convert", "compress") and (mode != "compress" or fmt == "qcow2"))
    require(type(r["switchGuest"]) is bool and type(r["compressed"]) is bool)
    require(not r["switchGuest"] or (attached and mode == "convert"))
    require(not r["compressed"] or (mode == "convert" and fmt == "raw"))
    if mode != "convert":
        require(not r["output"])
        pools = [pool_row(p) for p in conn.listAllStoragePools(0)]
        require(not any(t.get("image") == str(path) for t in list_templates(pools)), "VM_DISK_TEMPLATE")
        return path, fmt
    name = r["output"]
    out = "raw" if fmt == "qcow2" else "qcow2"
    require(isinstance(name, str) and name.isprintable() and name == name.strip() and
            not name.startswith(".") and "/" not in name and "\\" not in name and
            len(name.encode()) <= 255 and Path(name).suffix.lower() == "." + out, "VM_KVM_PATH")
    dest = path.parent / name
    require(not dest.exists() and not dest.is_symlink(), "VM_KVM_EXISTS")
    require(not in_use(conn, dest), "VM_DISK_BUSY")
    return dest, out


class DiskProgress:
    def __init__(self, streaming=True):
        self.streaming = streaming
        self.last = None
        self.cancelled = False

    def interrupt(self, *_):
        self.cancelled = True

    def send(self, stage, percent=0):
        if not self.streaming:
            return
        if self.cancelled or select.select([sys.stdin.buffer], [], [], 0)[0]:
            raise ValueError("VM_DISK_CANCELLED")
        if (stage, percent) != self.last:
            print(json.dumps(dict(stage=stage, percent=percent)), flush=True)
            self.last = (stage, percent)

    def run(self, stage, *args, directory=None):
        self.send(stage)
        proc = subprocess.Popen(["qemu-img", *args], stdin=subprocess.DEVNULL,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                env={"PATH": "/usr/sbin:/usr/bin:/sbin:/bin", "LC_ALL": "C"})
        percent, tail = 0, b""
        with proc:
            try:
                while True:
                    if directory:
                        require(shutil.disk_usage(directory).free > 16 * 1024**2, "VM_DISK_SPACE")
                    self.send(stage, percent)
                    if not select.select([proc.stdout], [], [], 0.25)[0]:
                        continue
                    chunk = os.read(proc.stdout.fileno(), 8192)
                    if not chunk:
                        break
                    tail = (tail + chunk)[-1024:]
                    for value in re.findall(rb"(\d+(?:\.\d+)?)/100%", tail):
                        percent = max(percent, min(int(float(value)), 100))
                if proc.wait():
                    if b"No space left" in tail:
                        raise ValueError("VM_DISK_SPACE")
                    raise ValueError("VM_DISK_VERIFY" if stage != "writing" else "VM_DISK_WRITE")
            finally:
                if proc.poll() is None:
                    proc.kill()
        self.send(stage, 100)


def process_image(conn, r, progress):
    require(r["op"] == "diskRun" and r["imageStamp"])
    progress.send("checking")
    _, source, token, fmt, guest = disk_source(conn, r)
    dest, out = disk_destination(conn, r, source, fmt, bool(guest))
    directory = source.parent
    require(shutil.disk_usage(directory).free > 16 * 1024**2, "VM_DISK_SPACE")
    with source.open("r+b") as original, tempfile.TemporaryDirectory(
            prefix=".vaultmonitor-disk-", dir=directory) as work:
        fcntl.flock(original, fcntl.LOCK_EX | fcntl.LOCK_NB)
        meta = os.fstat(original.fileno())
        require(os.path.samestat(meta, source.stat()) and file_token(source) == token, "VM_KVM_CHANGED")
        before = meta.st_blocks * 512
        size = inspect_image(source, fmt)
        if fmt == "qcow2":
            progress.run("checking", "check", "-q", "-f", fmt, str(source))
        temp = Path(work) / ("image." + out)
        flags = ["-c"] if r["mode"] == "compress" or r["compressed"] else []
        progress.run("writing", "convert", "-p", "-f", fmt, "-O", out, "-S", "4096",
                     *flags, str(source), str(temp), directory=directory)
        require(inspect_image(temp, out) == size, "VM_DISK_VERIFY")
        if out == "qcow2":
            progress.run("validating", "check", "-q", "-f", out, str(temp))
        progress.run("comparing", "compare", "-p", "-f", fmt, "-F", out, str(source), str(temp))

        with temp.open("rb") as new:
            if os.geteuid() == 0:
                os.fchown(new.fileno(), meta.st_uid, meta.st_gid)
            else:
                require(os.geteuid() == meta.st_uid, "VM_KVM_PERMISSION")
                os.fchown(new.fileno(), -1, meta.st_gid)
            os.fchmod(new.fileno(), meta.st_mode & 0o777)
            os.fsync(new.fileno())
            after = os.fstat(new.fileno()).st_blocks * 512

        # A long conversion may outlive the selected mount, VM definition or
        # source file. Resolve them again before publishing the verified image.
        pool, _, _, _, guest = disk_source(conn, r, secure=r["switchGuest"])
        disk_destination(conn, r, source, fmt, bool(guest))
        fcntl.lockf(original, fcntl.LOCK_EX | fcntl.LOCK_NB)
        require(file_token(source) == token, "VM_KVM_CHANGED")
        progress.send("publishing")
        result = dict(stage="complete", path=str(dest), switched=False, changed=True, before=before, after=after)
        if source == dest:
            if after >= before:
                return dict(result, changed=False, after=before)
            os.replace(temp, source)
        else:
            # link(2) fails if another writer claimed the name in the meantime.
            os.link(temp, dest)
            temp.unlink()
        fd = os.open(directory, os.O_DIRECTORY | os.O_RDONLY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)
        if r["switchGuest"]:
            try:
                tree, src, driver = guest
                current(conn, r, offline=True)
                src.set("file", str(dest))
                driver.set("type", out)
                conn.defineXML(xml(tree))
                result["switched"] = True
            except (lv.libvirtError, ValueError):
                # Both images are intact. Report the failed switch separately.
                pass
    with contextlib.suppress(lv.libvirtError):
        pool.refresh(0)
    return result
