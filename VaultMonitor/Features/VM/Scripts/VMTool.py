def inventory(c, r, writable):
    section = r.get("section", "machines")
    guests = machines(c)
    places = mounts()
    pools = [pool_row(p) for p in c.listAllStoragePools(0)]
    networks = [network_row(n) for n in c.listAllNetworks(0)]
    files, snaps, copies, jobs = [], [], [], []
    if section in ("storage", "images", "wizard", "provision"):
        files = [item for p in pools for item in volumes(p)]
    if section == "agent":
        files = [item for p in pools for item in volumes(p) if item["iso"]]
    if section == "snapshots" and any(v["id"] == r.get("id") for v in guests):
        snaps = snapshots(c.lookupByUUIDString(r["id"]))
    if section == "backups":
        copies = backups(places)
        if os.geteuid() == 0 and JOB_DIR.is_dir():
            for path in JOB_DIR.glob("*.py"):
                info = job_status(path.stem)
                if info:
                    jobs.append(info)
    templates = list_templates(pools) if section in ("templates", "wizard", "provision") else []
    report = resource_report(c, r) if section in ("provision", "resources") else None
    return dict(machines=guests, mounts=places, pools=pools, networks=networks, files=files, templates=templates,
                shareSupport=share_support(c) if section == "shares" else None,
                usb=usb_inventory(c) if section == "usb" else None,
                pci=pci_inventory(c, writable) if section == "pci" else None,
                snapshots=snaps, snapshotOwner=r.get("id") if section == "snapshots" else None,
                backups=copies, jobs=jobs, bridges=bridges(), writable=writable,
                root=os.geteuid() == 0, timestamp=time.monotonic(), supportsClipboard=supports_clipboard(c), resourceInfo=report,
                kvm=os.path.exists("/dev/kvm") and
                ET.fromstring(c.getCapabilities()).find(".//domain[@type='kvm']") is not None)


def dispatch(c, r, writable, scheduled=False):
    op = r["op"]
    if op == "inventory":
        return inventory(c, r, writable)
    if op == "diskInfo":
        return disk_info(c, r)
    if op == "sshInfo":
        return ssh_info(c, r)
    if op == "agentInfo":
        require(writable, "VM_KVM_PERMISSION")
        d, _ = current(c, r)
        return agent_info(d)
    if op == "checkShare":
        return check_share(c, r)
    if op in ("addresses", "display", "guestInfo", "screen"):
        d, _ = current(c, r)
        require(d.isActive(), "VM_KVM_CHANGED")
        if op == "addresses":
            return addresses(d)
        if op == "guestInfo":
            return guest_info(d)
        if op == "screen":
            return screen(c, d)
        info = display_info(ET.fromstring(d.XMLDesc(0)))
        require(info, "VM_KVM_DISPLAY")
        return info
    require(writable, "VM_KVM_PERMISSION")
    if op in ("attachPCI", "detachPCI", "loadVFIO"):
        pci_change(c, r)
        return {}
    if op in ("attachUSB", "detachUSB", "rememberUSB", "forgetUSB", "enableUSB"):
        usb_change(c, r)
        return {}
    if op in ("saveShare", "detachShare", "mountShare", "unmountShare", "shareFolder"):
        return change_share(c, r)
    if op == "diskRun":
        progress = DiskProgress()
        with contextlib.ExitStack() as cleanup:
            for sig in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM):
                cleanup.callback(signal.signal, sig, signal.signal(sig, progress.interrupt))
            return process_image(c, r, progress)
    if op in ("trim", "discard"):
        disk_discard(c, r)
    elif op in ("create", "clone", "restore"):
        provision(c, r)
    elif op in ("newTemplate", "captureTemplate", "editTemplate", "deleteTemplate"):
        save_template(c, r)
    elif op in ("newFolder", "newPool", "poolStart", "poolStop", "poolAuto", "poolRemove", "refreshPool",
                "newDisk", "grow", "removeFile"):
        return pool_change(c, r) or {}
    elif op in ("newNetwork", "netStart", "netAuto", "netStop", "netRemove"):
        network_change(c, r)
    elif op in ("schedule", "unschedule"):
        schedule(c, r)
    elif op == "backup":
        backup(c, r, scheduled)
    elif op == "deleteBackup":
        backup_source(r)
    else:
        return domain_change(c, r) or {}
    return {}


def main():
    os.umask(0o077)
    lv.registerErrorHandler(lambda *_: None, None)
    scheduled = sys.argv[1:] == ["--scheduled"]
    if scheduled:
        with Path(sys.argv[0]).open() as job:
            require(job.readline() == MARK)
            request = json.loads(job.readline().removeprefix("# "))
        require(request["op"] == "backup" and Path(sys.argv[0]) == job_file(request["id"]))
    else:
        # Disk conversion keeps stdin open after its single JSON line. EOF
        # during the operation signals a cancelled or interrupted SSH channel.
        request = json.loads(sys.stdin.buffer.readline())
    write = request["op"] not in READS
    try:
        if request.get("readOnly"):
            require(not write, "VM_KVM_PERMISSION")
            conn, writable = lv.openReadOnly(URI), False
        else:
            conn, writable = connected(write)
        if writable and (request["op"] in ("screen", "guestInfo", "agentInfo") or
                         request["op"] == "inventory" and request.get("section") in ("resources", "provision", "pci")):
            conn.close()
            conn = lv.open(URI)
    except lv.libvirtError:
        raise ValueError("VM_KVM_CONNECT")
    try:
        # Serialize mutations from other VaultMonitor sessions and daily timers.
        if write and os.geteuid() == 0:
            with open("/run/vaultmonitor-kvm.lock", "a") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                result = dispatch(conn, request, writable, scheduled)
        else:
            result = dispatch(conn, request, writable, scheduled)
        print(json.dumps(result, allow_nan=False))
    finally:
        conn.close()


if __name__ == "__main__":
    try:
        main()
    except PermissionError:
        sys.exit("VM_KVM_PERMISSION")
    except FileExistsError:
        sys.exit("VM_KVM_EXISTS")
    except BlockingIOError:
        sys.exit("VM_KVM_BUSY")
    except (ValueError, KeyError, TypeError, OSError, StopIteration, lv.libvirtError, subprocess.SubprocessError) as e:
        sys.exit(str(e)[:1024] or "VM_KVM_INVALID")
