# Backups are full disk copies plus a restricted hardware manifest. Never execute
# or define arbitrary XML from a backup, even when the SSH account is root.
def backup_root(mount, create=False):
    base = Path("/var/lib/vaultmonitor") if mount == Path("/") else mount / "VirtualMachines"
    path = folder(folder(base, create) / "backups", create, 0o711)
    st = path.stat()
    require(st.st_uid == os.geteuid() and st.st_mode & 0o066 == 0, "VM_KVM_PATH")
    return path


def manifest(path):
    data = path / "manifest.json"
    token = file_token(data)
    require(data.stat().st_size <= 65536)
    info = json.loads(data.read_bytes())
    require(info["version"] == 1 and len(info["drives"]) in range(1, 27))
    files = [path / (str(i) + ".qcow2") for i in range(len(info["drives"]))]
    return info, files, digest(token, *[file_token(p) for p in files])


def backups(locations):
    result = []
    for location in locations:
        try:
            root = backup_root(Path(location["id"]))
            for path in root.iterdir():
                if not re.fullmatch(r"[a-f0-9]{32}", path.name) or path.is_symlink():
                    continue
                try:
                    info, files, token = manifest(path)
                    result.append(dict(id=path.name, stamp=token, name=str(info["name"]),
                                       guestID=str(info.get("uuid", "")),
                                       date=int(info["date"]), mount=location["id"], device=location["device"],
                                       bytes=sum(p.stat().st_blocks * 512 for p in files)))
                except (KeyError, OSError, ValueError, TypeError):
                    continue
        except (ValueError, OSError):
            continue
    return sorted(result, key=lambda x: -x["date"])


def backup_source(r):
    require(re.fullmatch(r"[a-f0-9]{32}", r["id"]))
    path = folder(backup_root(mount_root(r)) / r["id"])
    info, files, token = manifest(path)
    require(token == r["stamp"], "VM_KVM_CHANGED")
    if r["op"] == "deleteBackup":
        require(set(path.iterdir()) == set(files + [path / "manifest.json"]), "VM_KVM_CHANGED")
        for p in files + [path / "manifest.json"]:
            p.unlink()
        path.rmdir()
        return
    spec = {key: info[key] for key in ("cpu", "memory", "efi", "windows")}
    spec["virtioVideo"] = info.get("virtioVideo", False)
    return spec, [(p, image_format(p), drive["target"], drive["bus"]) for p, drive in zip(files, info["drives"])]


def live_backup(d, drives, output):
    root = ET.Element("domainbackup", mode="push")
    disks = ET.SubElement(root, "disks")
    for i, (_, _, device, _) in enumerate(drives):
        disk = ET.SubElement(disks, "disk", name=device, type="file", backup="yes")
        ET.SubElement(disk, "driver", type="qcow2")
        ET.SubElement(disk, "target", file=str(output / (str(i) + ".qcow2")))
    d.backupBegin(xml(root), None, 0)
    deadline = time.monotonic() + 7200
    while d.jobInfo()[0] in (lv.VIR_DOMAIN_JOB_BOUNDED, lv.VIR_DOMAIN_JOB_UNBOUNDED):
        require(time.monotonic() < deadline, "VM_KVM_JOB")
        time.sleep(1)
    result = d.jobStats(lv.VIR_DOMAIN_JOB_STATS_COMPLETED | lv.VIR_DOMAIN_JOB_STATS_KEEP_COMPLETED)
    require(result.get("type") == lv.VIR_DOMAIN_JOB_COMPLETED and
            result.get("operation") == lv.VIR_DOMAIN_JOB_OPERATION_BACKUP, "VM_KVM_JOB")


def backup(conn, r, scheduled=False):
    if scheduled:
        d = conn.lookupByUUIDString(identifier(r["id"]))
        require(d.name() == r["label"], "VM_KVM_CHANGED")
        tree = ET.fromstring(config(d))
    else:
        d, tree = current(conn, r)
    require(d.isPersistent() and state(d) in ("running", "off") and not d.hasManagedSaveImage(0), "VM_KVM_OFFLINE")
    info = disk_spec(tree)
    drives = check_disks(tree)
    active = bool(d.isActive())
    if active:
        require(drives == check_disks(ET.fromstring(d.XMLDesc(0))), "VM_KVM_CHANGED")
    dest = backup_root(mount_root(r), True)
    needed = sum(p.stat().st_blocks * 512 for p, _, _, _ in drives)
    require(shutil.disk_usage(dest).free > needed + GIB, "VM_KVM_SPACE")
    task = uuid.uuid4().hex
    tmp = dest / (".partial-" + task)
    tmp.mkdir(mode=0o700)
    info.update(version=1, name=d.name(), uuid=d.UUIDString(), date=int(time.time()),
                drives=[dict(target=t, bus=b) for _, _, t, b in drives])
    if active:
        # Never publish an unfinished job or remove files that QEMU might still have open.
        tmp.chmod(0o711)
        try:
            live_backup(d, drives, tmp)
        finally:
            tmp.chmod(0o700)
    else:
        for i, (path, fmt, _, _) in enumerate(drives):
            copy_disk(path, fmt, tmp / (str(i) + ".qcow2"))
        require(state(d) == "off" and drives == check_disks(ET.fromstring(config(d))), "VM_KVM_CHANGED")
    for i in range(len(drives)):
        disk = tmp / (str(i) + ".qcow2")
        require(image_format(disk) == "qcow2", "VM_KVM_JOB")
        run("qemu-img", "check", "-f", "qcow2", str(disk), timeout=3600)
    (tmp / "manifest.json").write_text(json.dumps(info))
    tmp.rename(dest / task)


MARK = "# VaultMonitor KVM v1\n"


def job_file(uid):
    return JOB_DIR / (identifier(uid) + ".py")


def job_paths(uid):
    stem = "vaultmonitor-vm-" + identifier(uid)
    return job_file(uid), UNITS / (stem + ".service"), UNITS / (stem + ".timer")


def job_status(uid):
    try:
        job = job_file(uid)
        with job.open() as stream:
            require(stream.readline() == MARK)
            meta = json.loads(stream.readline().removeprefix("# "))
        return dict(id=uid, name=meta["label"], mount=meta["mount"], hour=meta["hour"], stamp=file_token(job))
    except (OSError, KeyError, ValueError):
        return None


def schedule(conn, r):
    require(os.geteuid() == 0 and SYSTEMD.is_dir(), "VM_KVM_ROOT")
    uid = identifier(r["id"])
    folder(JOB_DIR.parent, True)
    private = folder(JOB_DIR, True, 0o700)
    for path in (private, private.parent):
        require(path.stat().st_uid == 0 and not path.stat().st_mode & 0o022, "VM_KVM_PATH")
    job, service, timer = job_paths(uid)
    paths = [job, service, timer]
    if r["op"] == "unschedule":
        found = job_status(uid)
        require(found and found["stamp"] == r["stamp"], "VM_KVM_CHANGED")
        for path in paths:
            require(not path.is_symlink() and path.read_bytes().startswith(MARK.encode()), "VM_KVM_CHANGED")
        run("systemctl", "disable", "--now", timer.name)
        for path in paths:
            path.unlink()
        run("systemctl", "daemon-reload")
        return
    d, tree = current(conn, r)
    require(d.isPersistent())
    disk_spec(tree)
    check_disks(tree)
    backup_root(mount_root(r), True)
    hour = number(r["hour"], 0, 23)
    spec = dict(op="backup", mount=r["mount"], mountDevice=r["mountDevice"], id=uid, label=d.name(), hour=hour)
    require(not any(p.exists() or p.is_symlink() for p in paths), "VM_KVM_EXISTS")
    # 'source' is the exact trusted bundle program read by RemoteTool's loader.
    worker = MARK + "# " + json.dumps(spec) + "\n" + source.decode()
    unit = MARK + ("[Unit]\nDescription=VaultMonitor VM disk backup\nAfter=local-fs.target\n"
                   "[Service]\nType=oneshot\nUMask=0077\nExecStart=/usr/bin/python3 -I " + str(job) + " --scheduled\n")
    clock = MARK + ("[Unit]\nDescription=VaultMonitor daily VM backup\n[Timer]\n"
                    f"OnCalendar=*-*-* {hour:02}:00:00\nPersistent=true\n[Install]\nWantedBy=timers.target\n")
    created = []
    try:
        for path, body in zip(paths, [worker, unit, clock]):
            with path.open("x") as stream:
                created.append(path)
                stream.write(body)
        run("systemctl", "daemon-reload")
        run("systemctl", "enable", "--now", timer.name)
    except Exception:
        if timer in created:
            with contextlib.suppress(Exception):
                run("systemctl", "disable", "--now", timer.name)
        for path in created:
            path.unlink(missing_ok=True)
        with contextlib.suppress(Exception):
            run("systemctl", "daemon-reload")
        raise
