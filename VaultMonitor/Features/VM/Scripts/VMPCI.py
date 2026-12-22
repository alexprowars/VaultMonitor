"""Whole IOMMU groups on the selected hypervisor. Libvirt owns the driver handoff."""
PCI_BUS = Path("/sys/bus/pci")
PCI_GROUPS = Path("/sys/kernel/iommu_groups")
PCI_VIRT = "kvm"
PCI_SLOT = r"[0-9a-f]{4}:[0-9a-f]{2}:[01][0-9a-f]\.[0-7]"
PCI_ALIAS = "ua-vault-pci-"


def pci_text(path):
    try:
        return path.read_text().strip()
    except OSError:
        return ""


def pci_status(conn):
    if not PCI_GROUPS.is_dir() or not any(PCI_GROUPS.glob("[0-9]*")):
        return "iommu"
    if ("pcie_acs_override=" in pci_text(Path("/proc/cmdline")) or
            any(pci_text(Path("/sys/module") / param).lower() in ("y", "1")
                for param in ("vfio/parameters/enable_unsafe_noiommu_mode",
                              "vfio_iommu_type1/parameters/allow_unsafe_interrupts"))):
        return "unsafe"
    if not (PCI_BUS / "drivers/vfio-pci").is_dir():
        if shutil.which("modprobe", path="/usr/sbin:/sbin"):
            with contextlib.suppress(ValueError, OSError, subprocess.SubprocessError):
                run("modprobe", "-n", "-q", "vfio-pci", timeout=5)
                return "load"
        return "vfio"
    if not Path("/dev/vfio/vfio").is_char_device():
        return "vfio"
    if PCI_VIRT == "kvm" and not Path("/dev/kvm").is_char_device():
        return "kvm"
    try:
        caps = ET.fromstring(conn.getDomainCapabilities(None, "x86_64", "q35", PCI_VIRT, 0))
        dev = caps.find("devices/hostdev[@supported='yes']")
        if (dev is not None and dev.find("enum[@name='subsysType']/value[.='pci']") is not None and
                dev.find("enum[@name='pciBackend']/value[.='vfio']") is not None):
            return ""
    except lv.libvirtError:
        pass
    return "backend"


def pci_names():
    # Optional pciutils names. Hardware IDs and policy always come from sysfs.
    result = {}
    if Path("/usr/bin/lspci").is_file():
        with contextlib.suppress(ValueError, OSError, subprocess.SubprocessError):
            records = run("/usr/bin/lspci", "-D", "-vmm", timeout=5).decode(errors="replace").split("\n\n")
            for record in records:
                fields = dict(line.split(":\t", 1) for line in record.splitlines() if ":\t" in line)
                if fields.get("Slot"):
                    label = " ".join(fields.get(k, "") for k in ("Vendor", "Device")).strip()
                    result[fields["Slot"]] = label[:160] if label.isprintable() else ""
    return result


def pci_kind(code):
    if code.startswith("0c03"):
        return "usb"
    return {"01": "storage", "02": "network", "03": "gpu", "04": "media",
            "06": "bridge", "07": "serial", "12": "accelerator"}.get(code[:2], "system")


def pci_host_resources():
    resources = {}
    for kind in ("block", "net", "graphics", "drm", "sound", "video4linux", "tty", "nvme"):
        for dev in Path("/sys/class", kind).glob("*"):
            slot = next((p.name for p in dev.resolve().parents if re.fullmatch(PCI_SLOT, p.name)), None)
            if slot:
                resources.setdefault(slot, []).append((kind, dev))
    for node in Path("/sys/bus/usb/devices").glob("[0-9]*-*"):
        slot = next((p.name for p in node.resolve().parents if re.fullmatch(PCI_SLOT, p.name)), None)
        if slot:
            resources.setdefault(slot, []).append(("usb", node))
    return resources


def pci_open_paths():
    # Inspect device links only. Never return process names, PIDs or paths.
    if not os.access("/proc/1/fd", os.R_OK | os.X_OK):
        return None
    used = set()
    for proc in Path("/proc").glob("[0-9]*/fd"):
        with contextlib.suppress(OSError):
            for entry in proc.iterdir():
                with contextlib.suppress(OSError):
                    target = os.readlink(entry)
                    if target.startswith("/dev/"):
                        used.add(target)
    return used


def pci_blocker(node, kind, resources, opened, group):
    if kind in ("bridge", "system"):
        return "system"
    if pci_text(node / "boot_vga") == "1":
        return "boot"
    if opened is None:
        return "visibility"
    if pci_text(node / "sriov_numvfs") not in ("", "0") or any(node.glob("virtfn*")) or any(node.glob("*/mdev_type")):
        return "virtual"
    if "/dev/vfio/" + group in opened or any("/dev/vfio/devices/" + p.name in opened
                                              for p in (node / "vfio-dev").glob("vfio*")):
        return "busy"
    if kind == "gpu" and any(p.startswith(("/dev/nvidia", "/dev/kfd")) for p in opened):
        return "busy"
    for resource, path in resources:
        if resource in ("block", "nvme"):
            return "storage"
        if resource == "usb":
            return "usb"
        if resource == "net":
            flags = pci_text(path / "flags")
            if not re.fullmatch("0x[0-9a-fA-F]+", flags) or int(flags, 16) & 1 or (path / "master").exists():
                return "network"
        if resource == "graphics" or (resource == "drm" and pci_text(path / "enabled") == "enabled"):
            return "display"
        for line in pci_text(path / "uevent").splitlines():
            if line.startswith("DEVNAME=") and "/dev/" + line[8:] in opened:
                return "busy"
    return ""


def pci_groups():
    groups = []
    names = pci_names()
    resources, opened = (pci_host_resources(), pci_open_paths()) if PCI_GROUPS.is_dir() else ({}, None)
    grouped = set()
    for group in sorted(PCI_GROUPS.glob("[0-9]*")):
        if not group.name.isdigit():
            continue
        members, identity = [], []
        reason = ""
        for dev in sorted((group / "devices").glob("*")):
            slot = dev.name
            node = PCI_BUS / "devices" / slot
            grouped.add(slot)
            if (not re.fullmatch(PCI_SLOT, slot) or not node.is_dir() or dev.resolve() != node.resolve()
                    or (node / "iommu_group").resolve() != group.resolve()):
                reason = "changed"
                continue
            fields = [pci_text(node / field).removeprefix("0x").lower()
                      for field in ("vendor", "device", "subsystem_vendor", "subsystem_device", "class")]
            if (not all(re.fullmatch("[0-9a-f]{4}", s) for s in fields[:4]) or
                    not re.fullmatch("[0-9a-f]{6}", fields[4])):
                reason = "changed"
                continue
            driver = (node / "driver").resolve().name if (node / "driver").is_symlink() else ""
            kind = pci_kind(fields[4])
            block = pci_blocker(node, kind, resources.get(slot, []), opened, group.name)
            code = ":".join(fields[:2])
            members.append(dict(slot=slot, code=code, kind=kind, driver=driver, name=names.get(slot) or code, reason=block))
            identity.append((slot, str(node.resolve()), fields))
            reason = reason or block
        if members:
            key = digest(identity)[:24]
            groups.append(dict(id=key, number=int(group.name), members=members, reason=reason,
                               owner="", ownerName="", managed=False, live=False))
    # Keep devices without isolation visible so the user can diagnose missing IOMMU support.
    for node in sorted((PCI_BUS / "devices").glob("*")):
        if node.name in grouped or not re.fullmatch(PCI_SLOT, node.name):
            continue
        code = ":".join(pci_text(node / attr).removeprefix("0x") for attr in ("vendor", "device"))
        kind = pci_kind(pci_text(node / "class").removeprefix("0x"))
        driver = (node / "driver").resolve().name if (node / "driver").is_symlink() else ""
        item = dict(slot=node.name, name=names.get(node.name) or code, code=code, driver=driver, kind=kind, reason="iommu")
        groups.append(dict(id="slot-" + node.name, number=-1, members=[item], reason="iommu",
                           owner="", ownerName="", managed=False, live=False))
    return groups


def pci_nodes(tree):
    return tree.findall("devices/hostdev[@type='pci']")


def pci_slot(node):
    address = node.find("source/address")
    if address is None:
        return ""
    try:
        values = tuple(int(address.get(attr, "0"), 0) for attr in ("domain", "bus", "slot", "function"))
        return "%04x:%02x:%02x.%x" % values
    except ValueError:
        return ""


def pci_key(node):
    alias = node.find("alias")
    label = alias.get("name", "") if alias is not None else ""
    match = re.fullmatch(PCI_ALIAS + r"([0-9a-f]{24})-\d+", label)
    return match[1] if match else ""


def pci_assignments(tree):
    result = {}
    for node in pci_nodes(tree):
        key = pci_key(node)
        if key:
            result.setdefault(key, []).append(node)
    return result


def pci_inventory(conn, writable=True):
    status = pci_status(conn) if writable else "permission"
    groups = pci_groups()
    by_slot = {member["slot"]: group for group in groups for member in group["members"]}
    by_key = {group["id"]: group for group in groups}
    for domain in conn.listAllDomains(0):
        uid, label = domain.UUIDString(), domain.name()
        definitions = []
        if domain.isPersistent():
            definitions.append((False, ET.fromstring(config(domain))))
        if domain.isActive():
            definitions.append((True, ET.fromstring(domain.XMLDesc(0))))
        for active, tree in definitions:
            for node in pci_nodes(tree) + tree.findall("devices/interface[@type='hostdev']"):
                group = by_slot.get(pci_slot(node))
                if not group:
                    continue
                if group["owner"] and group["owner"] != uid:
                    group["reason"] = "conflict"
                elif not pci_key(node) or pci_key(node) != group["id"]:
                    group["reason"] = "external"
                group.update(owner=uid, ownerName=label, live=group["live"] or active)
            if active:
                continue
            for key, nodes in pci_assignments(tree).items():
                group = by_key.get(key)
                if group is None:
                    # Even if the card was removed or the IOMMU layout changed,
                    # the original definition must remain removable.
                    members = [dict(slot=pci_slot(n), kind="missing", name=pci_slot(n), code="", driver="",
                                    reason="changed") for n in nodes]
                    group = dict(id=key, number=-1, members=members, reason="changed", live=False)
                    groups.append(group)
                group.update(managed=True, owner=uid, ownerName=label)
                if {pci_slot(n) for n in nodes} != {m["slot"] for m in group["members"]}:
                    group["reason"] = "changed"
    for group in groups:
        group["token"] = digest(group)
    return dict(status=status, groups=groups)


def pci_validate(conn, d, tree):
    saved = pci_assignments(tree)
    if not saved:
        return
    info = pci_inventory(conn)
    require(not info["status"], "VM_PCI_SUPPORT")
    require(tree.get("type") == PCI_VIRT and not d.autostart(), "VM_PCI_AUTO")
    for key, nodes in saved.items():
        group = next((g for g in info["groups"] if g["id"] == key), None)
        require(group and group["managed"] and group["owner"] == d.UUIDString() and
                not group["reason"] and not group["live"], "VM_PCI_BUSY")
        actual = {pci_slot(n): n.get("managed", "no") for n in nodes}
        expected = {m["slot"]: pci_mode(m) for m in group["members"]}
        require(actual == expected and len(nodes) == len(expected), "VM_PCI_CHANGED")


def pci_mode(member):
    # A card deliberately pre-bound to vfio-pci must remain so after shutdown.
    return "no" if member["driver"] == "vfio-pci" else "yes"


def pci_append(tree, group):
    for index, member in enumerate(group["members"]):
        slot = member["slot"]
        require(re.fullmatch(PCI_SLOT, slot), "VM_PCI_CHANGED")
        parts = re.split(r"[:.]", slot)
        address = dict(zip(("domain", "bus", "slot", "function"), ("0x" + part for part in parts)))
        dev = ET.SubElement(tree.find("devices"), "hostdev", mode="subsystem", type="pci", managed=pci_mode(member))
        ET.SubElement(dev, "driver", name="vfio")
        ET.SubElement(ET.SubElement(dev, "source"), "address", **address)
        ET.SubElement(dev, "alias", name=PCI_ALIAS + group["id"] + "-" + str(index))


def pci_change(conn, r):
    if r["op"] == "loadVFIO":
        require(os.geteuid() == 0, "VM_KVM_PERMISSION")
        require(pci_status(conn) == "load", "VM_PCI_CHANGED")
        try:
            run("modprobe", "vfio-pci", timeout=15)
        except (ValueError, OSError, subprocess.SubprocessError):
            raise ValueError("VM_PCI_MODULE")
        require((PCI_BUS / "drivers/vfio-pci").is_dir(), "VM_PCI_MODULE")
        return
    d, _ = current(conn, r, offline=True)
    tree = ET.fromstring(d.XMLDesc(lv.VIR_DOMAIN_XML_INACTIVE | lv.VIR_DOMAIN_XML_SECURE))
    key = r["ref"]
    require(re.fullmatch("[0-9a-f]{24}", key), "VM_PCI_CHANGED")
    if r["op"] == "detachPCI":
        nodes = pci_assignments(tree).get(key)
        require(nodes, "VM_PCI_CHANGED")
        for dev in nodes:
            tree.find("devices").remove(dev)
    else:
        require(r["op"] == "attachPCI" and tree.get("type") == PCI_VIRT, "VM_PCI_SUPPORT")
        require(not d.autostart(), "VM_PCI_AUTO")
        info = pci_inventory(conn)
        require(not info["status"], "VM_PCI_SUPPORT")
        group = next((g for g in info["groups"] if g["id"] == key), None)
        require(group and group["token"] == r["token"], "VM_PCI_CHANGED")
        require(not group["reason"] and not group["owner"] and group["number"] >= 0, "VM_PCI_BUSY")
        pci_append(tree, group)
    current(conn, r, offline=True)
    conn.defineXML(xml(tree))
