def image_format(path):
    # Never follow backing chains, external data files or embedded protocols.
    file_token(path)
    with path.open("rb") as f:
        header = f.read(104)
    if header[:4] != b"QFI\xfb":
        require(path.suffix.lower() in (".img", ".raw"), "VM_KVM_DISK")
        return "raw"
    require(len(header) == 104 and int.from_bytes(header[4:8], "big") in (2, 3) and
            not any(header[8:20]) and not any(header[32:36]), "VM_KVM_DISK")
    if header[7] == 3:
        require(not int.from_bytes(header[72:80], "big") & 4, "VM_KVM_DISK")
    return "qcow2"


def check_disks(tree, qcow=False):
    disks = []
    for disk in tree.findall("devices/disk"):
        if disk.get("device") == "cdrom":
            continue
        src = disk.find("source")
        require(disk.get("device") == "disk" and src is not None and src.get("file") and
                disk.find("shareable") is None and disk.find("readonly") is None and
                disk.find("backingStore/source") is None, "VM_KVM_DISK")
        path = Path(src.get("file"))
        require(path.is_absolute() and path.resolve() == path and disk.find("driver") is not None, "VM_KVM_PATH")
        fmt = image_format(path)
        require(fmt == disk.find("driver").get("type") and (not qcow or fmt == "qcow2"), "VM_KVM_DISK")
        disks.append((path, fmt, disk.find("target").get("dev"), disk.find("target").get("bus")))
    require(disks, "VM_KVM_DISK")
    return disks


def disk_paths(tree):
    return [str(d[0]) for d in check_disks(tree)]


@contextlib.contextmanager
def reserved(path):
    require(not path.exists() and not path.is_symlink(), "VM_KVM_EXISTS")
    with path.open("xb"):
        pass
    try:
        yield
    except Exception:
        path.unlink(missing_ok=True)
        raise


def create_disk(path, size):
    with reserved(path):
        run("qemu-img", "create", "-f", "qcow2", str(path), str(number(size, 1, 65536)) + "G")


def grow_disk(path, size):
    require(image_format(path) == "qcow2", "VM_KVM_DISK")
    info = json.loads(run("qemu-img", "info", "--output=json", "-f", "qcow2", str(path)))
    require(number(size, 1, 65536) * GIB > info["virtual-size"] and not info.get("snapshots"), "VM_KVM_DISK")
    run("qemu-img", "resize", "-f", "qcow2", str(path), str(size) + "G")


def copy_disk(src, fmt, dest):
    with reserved(dest):
        run("qemu-img", "convert", "-f", fmt, "-O", "qcow2", str(src), str(dest), timeout=7200)


def seed_iso(dest, r):
    account = r["user"]
    require(re.fullmatch(r"[a-z_][a-z0-9_-]{0,30}", account))
    fields = r["key"].strip().split()
    require(len(fields) >= 2 and fields[0] in ("ssh-ed25519", "ssh-rsa", "ecdsa-sha2-nistp256")
            and len(fields[1]) <= 8192 and "\n" not in r["key"].strip(), "VM_KVM_KEY")
    blob = base64.b64decode(fields[1], validate=True)
    require(len(blob) >= 48 and blob[4:4+len(fields[0])] == fields[0].encode(), "VM_KVM_KEY")
    user = {"name": account, "sudo": "ALL=(ALL) NOPASSWD:ALL", "lock_passwd": True,
            "shell": "/bin/bash", "ssh_authorized_keys": [" ".join(fields[:2])]}
    metadata = {"instance-id": str(uuid.uuid4()), "local-hostname": name(r["name"])}
    with tempfile.TemporaryDirectory() as tmp:
        data, meta = Path(tmp) / "user-data", Path(tmp) / "meta-data"
        cloud = {"users": [user], "ssh_pwauth": False}
        if r.get("installGuestAgent") is True:
            cloud.update(package_update=True, packages=["qemu-guest-agent"],
                         runcmd=[["systemctl", "start", "qemu-guest-agent.service"]])
        data.write_text("#cloud-config\n" + json.dumps(cloud))
        meta.write_text(json.dumps(metadata))
        out = Path(tmp) / "seed.iso"
        run("cloud-localds", str(out), str(data), str(meta))
        with dest.open("xb") as target, out.open("rb") as src:
            shutil.copyfileobj(src, target)


def resources(root, r, old_cpu=None, old_memory=None):
    cpu = number(r["cpu"], 1, 256)
    ram = number(r["memory"], 256, 4194304)
    for tag in ("memory", "currentMemory", "vcpu"):
        if (cpu == old_cpu if tag == "vcpu" else ram == old_memory):
            continue
        node = root.find(tag)
        if node is None:
            node = ET.SubElement(root, tag)
        if tag == "vcpu":
            node.attrib.pop("current", None)
            node.text = str(cpu)
        else:
            node.set("unit", "MiB")
            node.text = str(ram)


def add_drive(devices, path, target, bus, fmt="qcow2", optical=False):
    disk = ET.SubElement(devices, "disk", type="file", device="cdrom" if optical else "disk")
    driver = ET.SubElement(disk, "driver", name="qemu", type=fmt)
    if not optical:
        driver.set("discard", "unmap")
    if path:
        ET.SubElement(disk, "source", file=str(path))
    ET.SubElement(disk, "target", dev=target, bus=bus)
    if optical:
        ET.SubElement(disk, "readonly")
    return disk


def set_clipboard(tree, enabled):
    require(type(enabled) is bool and clipboard_state(tree) is not None, "VM_KVM_COMPLEX")
    channel = clipboard_channel(tree)
    alias = "ua-vaultmonitor-clipboard"
    if channel is None:
        require(enabled, "VM_KVM_CHANGED")
        channel = ET.SubElement(tree.find("devices"), "channel", type="qemu-vdagent")
        source = ET.SubElement(channel, "source")
        ET.SubElement(source, "mouse", mode="server")
        ET.SubElement(channel, "target", type="virtio", name="com.redhat.spice.0")
        ET.SubElement(channel, "alias", name=alias)
    elif not enabled and channel.find("alias[@name='" + alias + "']") is not None:
        # Undo only our device. Keep any existing user-configured channel.
        tree.find("devices").remove(channel)
        return
    else:
        source = channel.find("source")
        if source is None:
            source = ET.SubElement(channel, "source")
    clip = source.find("clipboard")
    if clip is None:
        clip = ET.SubElement(source, "clipboard")
    clip.set("copypaste", "yes" if enabled else "no")


def add_agent_channel(tree):
    require(guest_channel(tree) == "missing", "VM_KVM_CHANGED")
    channel = ET.SubElement(tree.find("devices"), "channel", type="unix")
    ET.SubElement(channel, "target", type="virtio", name=AGENT_PORT)


def require_video(conn, tree, kind):
    os_type = tree.find("os/type")
    try:
        caps = ET.fromstring(conn.getDomainCapabilities(
            None, os_type.get("arch"), os_type.get("machine"), tree.get("type"), 0))
    except lv.libvirtError:
        raise ValueError("VM_VIDEO_UNAVAILABLE")
    options = caps.findall("devices/video[@supported='yes']/enum[@name='modelType']/value")
    require(any(option.text == kind for option in options), "VM_VIDEO_UNAVAILABLE")


def domain_xml(r, drives, network, cd=None):
    root = ET.Element("domain", type="kvm")
    ET.SubElement(root, "name").text = name(r["name"])
    ET.SubElement(root, "uuid").text = str(uuid.uuid4())
    if r.get("op") == "create" and r.get("mode") == "cloud":
        # This is the account configured in the seed, never a credential.
        ET.SubElement(ET.SubElement(root, "metadata"), SSH_METADATA, user=r["user"])
    resources(root, r)
    windows = r["windows"]
    os_node = ET.SubElement(root, "os")
    if r["efi"] or (windows and r.get("op") != "import"):
        os_node.set("firmware", "efi")
    ET.SubElement(os_node, "type", arch="x86_64", machine="q35").text = "hvm"
    ET.SubElement(os_node, "boot", dev="hd")
    ET.SubElement(os_node, "boot", dev="cdrom")
    features = ET.SubElement(root, "features")
    ET.SubElement(features, "acpi")
    ET.SubElement(features, "apic")
    ET.SubElement(root, "cpu", mode="host-passthrough")
    ET.SubElement(root, "clock", offset="localtime" if windows else "utc")
    devices = ET.SubElement(root, "devices")
    used = set()
    for path, target, bus in drives:
        require(bus in ("virtio", "sata", "scsi") and re.fullmatch(r"(vd|sd)[a-z]", target))
        add_drive(devices, path, target, bus)
        used.add(target)
    add_drive(devices, cd, next("sd"+x for x in "abcdef" if "sd"+x not in used), "sata", "raw", True)
    if network:
        nic = ET.SubElement(devices, "interface", type="network")
        ET.SubElement(nic, "source", network=network)
        ET.SubElement(nic, "model", type="e1000e" if windows else "virtio")
    if windows and os_node.get("firmware") == "efi":
        tpm = ET.SubElement(devices, "tpm", model="tpm-crb")
        ET.SubElement(tpm, "backend", type="emulator", version="2.0")
    add_agent_channel(root)
    ET.SubElement(ET.SubElement(devices, "console", type="pty"), "target", type="serial", port="0")
    require(r["graphics"] in ("vnc", "spice"))
    ET.SubElement(devices, "graphics", type=r["graphics"], autoport="yes", listen="127.0.0.1")
    if r.get("vncClipboard"):
        set_clipboard(root, r["vncClipboard"])
    require(type(r.get("virtioVideo", False)) is bool)
    ET.SubElement(ET.SubElement(devices, "video"), "model", type="virtio" if r.get("virtioVideo") else "vga")
    ET.SubElement(devices, "controller", type="usb", model="qemu-xhci", ports="15")
    ET.SubElement(devices, "input", type="tablet", bus="usb")
    if "tuning" in r and r.get("op", "create") == "create":
        apply_tuning(root, r["tuning"], default_tuning())
    return xml(root)


def disk_spec(tree):
    # Disk-only copies never grant the new VM access to host folders.
    require(all(pci_key(n) and n.get("type") == "pci" for n in tree.findall("devices/hostdev")) and
            all(item["managed"] for item in share_rows(tree)), "VM_KVM_COMPLEX")
    return dict(cpu=int(tree.findtext("vcpu")), memory=int(tree.findtext("memory")) // 1024,
                virtioVideo=tree.find("devices/video/model[@type='virtio']") is not None,
                efi=tree.find("os/loader") is not None or tree.find("os").get("firmware") == "efi",
                windows=tree.find("clock") is not None and tree.find("clock").get("offset") == "localtime")


def selected_network(conn, r):
    if not r["network"]:
        return None
    network = conn.networkLookupByUUIDString(identifier(r["network"]))
    require(network.isActive(), "VM_KVM_CHANGED")
    return network.name()


def change_adapter(conn, tree, r):
    devices = tree.find("devices")
    interfaces = devices.findall("interface")
    network = selected_network(conn, r)
    if interfaces:
        nic = interfaces[0]
        src = nic.find("source")
        require(len(interfaces) == 1 and nic.get("type") == "network" and src is not None and
                set(src.attrib) == {"network"} and not len(src) and nic.find("virtualport") is None and
                nic.find("vlan") is None, "VM_KVM_COMPLEX")
        if network:
            src.set("network", network)
        else:
            devices.remove(nic)
    else:
        require(network)
        nic = ET.SubElement(devices, "interface", type="network")
        ET.SubElement(nic, "source", network=network)
        model = "e1000e" if tree.find("clock[@offset='localtime']") is not None else "virtio"
        ET.SubElement(nic, "model", type=model)
    conn.defineXML(xml(tree))


def provision(conn, r):
    # Define a fresh guest, never replay host XML, MACs or UUIDs from an image/backup.
    label = name(r["name"])
    if r.get("vncClipboard"):
        require(r["graphics"] == "vnc" and supports_clipboard(conn), "VM_KVM_COMPLEX")
    require(not any(d.name() == label for d in conn.listAllDomains(0)), "VM_KVM_EXISTS")
    pool, folder_path = get_pool(conn, r)
    net = selected_network(conn, r)
    if r.get("installGuestAgent"):
        require(r["installGuestAgent"] is True and r["op"] == "create" and r["mode"] == "cloud" and net,
                "VM_AGENT_NETWORK")
    sources, drives, created, cd = [], [], [], None
    if r.get("template") and r["mode"] != "template":
        saved, _, _, _ = selected_template(conn, r)
        require(saved["mode"] != "template", "VM_KVM_CHANGED")
    if r["op"] == "clone":
        domain, tree = current(conn, r, offline=True)
        r.update(disk_spec(tree))
        sources = check_disks(tree)
    elif r["op"] == "restore":
        spec, sources = backup_source(r)
        r.update(spec)
    elif r["mode"] == "template":
        sources = template_source(conn, r)
        needed = sum(p.stat().st_blocks * 512 for p, *_ in sources)
        require(shutil.disk_usage(folder_path).free > needed, "VM_TEMPLATE_SPACE")
    elif r["mode"] == "iso":
        cd = selected_file(conn, r)
        require(cd.suffix.lower() == ".iso")
    elif r["mode"] in ("cloud", "import"):
        path = selected_file(conn, r)
        require(path.suffix.lower() != ".iso" and not in_use(conn, path), "VM_KVM_ATTACHED")
        sources = [(path, image_format(path), "sda" if r["windows"] else "vda",
                    "sata" if r["windows"] else "virtio")]
    else:
        raise ValueError("VM_KVM_INVALID")
    if r["op"] == "create":
        prepare_tuning(conn, r, len(sources) or 1)
    try:
        if not sources:
            disk = folder_path / (label + ".qcow2")
            create_disk(disk, r["size"])
            created.append(disk)
            drives.append((disk, "sda" if r["windows"] else "vda", "sata" if r["windows"] else "virtio"))
        for i, (src, fmt, target, bus) in enumerate(sources):
            disk = folder_path / (label + (("-" + str(i)) if i else "") + ".qcow2")
            copy_disk(src, fmt, disk)
            created.append(disk)
            drives.append((disk, target, bus))
        if r["op"] == "create" and r["mode"] == "cloud":
            require(not r["windows"])
            cd = folder_path / (label + "-seed.iso")
            seed_iso(cd, r)
            created.append(cd)
        if r["op"] == "clone":
            current(conn, r, offline=True)
        if r.get("template"):
            selected_template(conn, r)
            get_pool(conn, r)
        pool.refresh(0)
        if r["op"] == "create":
            prepare_tuning(conn, r, len(drives))
        definition = domain_xml(r, drives, net, cd)
        if r.get("virtioVideo"):
            require_video(conn, ET.fromstring(definition), "virtio")
        # With an explicit fresh UUID, defineXML refuses a concurrent name collision.
        domain = conn.defineXML(definition)
    except Exception:
        for path in created:
            path.unlink(missing_ok=True)
        raise
    if r["start"]:
        # A failed boot leaves a complete, editable VM.
        domain.create()


def change_drive(conn, d, tree, r):
    disks = tree.findall("devices/disk")
    op = r["op"]
    require(not d.snapshotNum(0), "VM_KVM_SNAPSHOT")
    if op == "agentISO" and not r["device"]:
        require(not any(item.get("device") == "cdrom" for item in disks), "VM_KVM_CHANGED")
        require(tree.find("devices/controller[@type='sata']") is not None or
                "q35" in tree.find("os/type").get("machine", ""), "VM_KVM_COMPLEX")
        path = selected_file(conn, r)
        used = {item.find("target").get("dev") for item in disks}
        target = next(("sd" + x for x in "abcdef" if "sd" + x not in used), None)
        require(target and path.suffix.lower() == ".iso", "VM_KVM_COMPLEX")
        add_drive(tree.find("devices"), path, target, "sata", "raw", True)
    elif op == "attach":
        path = selected_file(conn, r)
        require(path.suffix.lower() != ".iso" and not in_use(conn, path), "VM_KVM_ATTACHED")
        used = {item.find("target").get("dev") for item in disks}
        available = ["vd"+x for x in "abcdefghijklmnopqrstuvwxyz" if "vd"+x not in used]
        require(available)
        add_drive(tree.find("devices"), path, available[0], "virtio", image_format(path))
    else:
        disk = next((item for item in disks if item.find("target").get("dev") == r["device"]), None)
        require(disk is not None, "VM_KVM_CHANGED")
        if op == "detach":
            require(disk.get("device") == "disk" and len([i for i in disks if i.get("device") == "disk"]) > 1)
            tree.find("devices").remove(disk)
        elif op == "resize":
            path = next((p for p, _, dev, _ in check_disks(tree, True) if dev == r["device"]), None)
            require(path and file_token(path) == r["imageStamp"], "VM_KVM_CHANGED")
            grow_disk(path, r["size"])
            return
        else:
            require(disk.get("device") == "cdrom")
            if op == "agentISO":
                require(r["image"] and disk.get("type") == "file" and disk.find("readonly") is not None,
                        "VM_KVM_COMPLEX")
            old = disk.find("source")
            if old is not None:
                disk.remove(old)
            if r["image"]:
                path = selected_file(conn, r)
                require(path.suffix.lower() == ".iso")
                ET.SubElement(disk, "source", file=str(path))
    conn.defineXML(xml(tree))


def domain_change(conn, r):
    op = r["op"]
    d, tree = current(conn, r, offline=op not in ("start", "shutdown", "reboot", "pause", "resume",
                                                   "forceOff", "auto", "migrate"))
    if op in ("edit", "adapter", "attach", "detach", "media", "clipboard", "video", "addAgentChannel", "agentISO"):
        # The public XML omits passwords. Preserve them on redefinition and
        # never return this private XML in a response.
        tree = ET.fromstring(d.XMLDesc(lv.VIR_DOMAIN_XML_INACTIVE | lv.VIR_DOMAIN_XML_SECURE))
    if op in ("start", "shutdown", "reboot", "pause", "resume", "forceOff"):
        actions = {"start": ("off", d.create), "shutdown": ("running", d.shutdown), "reboot": ("running", d.reboot),
                   "pause": ("running", d.suspend), "resume": ("paused", d.resume), "forceOff": (state(d), d.destroy)}
        expected, action = actions[op]
        require(d.isPersistent() and state(d) == expected and (op != "forceOff" or d.isActive()), "VM_KVM_CHANGED")
        if op == "start":
            validate_shared_paths(conn, tree)
            pci_validate(conn, d, tree)
        action()
        if op == "start" and usb_rules(tree):
            return usb_start(conn, d, tree)
    elif op == "auto":
        require(d.autostart() or not pci_assignments(tree), "VM_PCI_AUTO")
        d.setAutostart(not d.autostart())
    elif op == "edit":
        edit_resources(conn, tree, r)
        current(conn, r, offline=True)
        conn.defineXML(xml(tree))
    elif op == "addAgentChannel":
        add_agent_channel(tree)
        current(conn, r, offline=True)
        conn.defineXML(xml(tree))
    elif op == "video":
        require(type(r.get("virtioVideo")) is bool)
        original = changeable_video(tree)
        require(original is not None, "VM_KVM_COMPLEX")
        kind = "virtio" if r["virtioVideo"] else "vga"
        require(original != kind, "VM_KVM_CHANGED")
        require_video(conn, tree, kind)
        model = tree.find("devices/video/model")
        model.attrib.pop("vram", None)
        model.set("type", kind)
        current(conn, r, offline=True)
        conn.defineXML(xml(tree))
    elif op == "clipboard":
        require(supports_clipboard(conn), "VM_KVM_COMPLEX")
        set_clipboard(tree, r["vncClipboard"])
        conn.defineXML(xml(tree))
    elif op == "adapter":
        change_adapter(conn, tree, r)
    elif op == "undefine":
        require(not d.snapshotNum(0) and not job_file(r["id"]).exists(), "VM_KVM_COMPLEX")
        keep = lv.VIR_DOMAIN_UNDEFINE_KEEP_NVRAM if tree.find("os/nvram") is not None else 0
        if tree.find("devices/tpm/backend[@type='emulator']") is not None:
            require(hasattr(lv, "VIR_DOMAIN_UNDEFINE_KEEP_TPM"), "VM_KVM_COMPLEX")
            keep |= lv.VIR_DOMAIN_UNDEFINE_KEEP_TPM
        d.undefineFlags(keep)
    elif op in ("snapshot", "revert", "deleteSnapshot"):
        require(op == "deleteSnapshot" or not pci_nodes(tree), "VM_PCI_SNAPSHOT")
        snapshot_change(conn, d, tree, r)
    elif op in ("attach", "detach", "media", "resize", "agentISO"):
        change_drive(conn, d, tree, r)
    elif op == "migrate":
        require(not pci_nodes(tree) and not pci_nodes(ET.fromstring(d.XMLDesc(0))), "VM_PCI_MIGRATE")
        require(not usb_hosts(tree) and not usb_rules(tree) and
                not usb_hosts(ET.fromstring(d.XMLDesc(0))), "VM_USB_MIGRATE")
        require(tree.find("devices/filesystem") is None and
                ET.fromstring(d.XMLDesc(0)).find("devices/filesystem") is None, "VM_SHARE_MIGRATE")
        # Shared-storage migration. Authentication uses the source host's SSH profile.
        require(re.fullmatch(r"(?:[a-z_][a-z0-9_-]{0,31}@)?[a-zA-Z0-9][a-zA-Z0-9.-]{0,252}", r["address"]))
        require(d.isPersistent() and state(d) == "running" and not d.snapshotNum(0) and not d.autostart()
                and not job_file(r["id"]).exists(), "VM_KVM_COMPLEX")
        uri = "qemu+ssh://" + r["address"] + "/system?no_tty=1"
        target = lv.open(uri)
        try:
            require(all(other.name() != d.name() and other.UUIDString() != d.UUIDString()
                        for other in target.listAllDomains(0)), "VM_KVM_EXISTS")
            d.migrateToURI3(uri, {}, lv.VIR_MIGRATE_LIVE | lv.VIR_MIGRATE_PERSIST_DEST |
                            lv.VIR_MIGRATE_TUNNELLED | lv.VIR_MIGRATE_PEER2PEER | lv.VIR_MIGRATE_UNDEFINE_SOURCE)
        finally:
            target.close()
    else:
        raise ValueError("VM_KVM_INVALID")
