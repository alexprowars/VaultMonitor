"""USB devices on the hypervisor. Only live hostdevs carry a bus/device address."""
USB_NS = "urn:vaultmonitor:usb"
USB_ALIAS = "ua-vault-usb-"
USB_ID = r"[0-9a-f]{32}"
USB_SYS = Path("/sys/bus/usb/devices")
USB_BLOCK = Path("/sys/class/block")


def usb_text(path):
    try:
        raw = path.read_text(errors="replace").strip()
        return "".join(c for c in raw if c.isprintable())[:120]
    except OSError:
        return ""


def usb_blocks(node):
    parent = node.resolve()
    return [b for b in USB_BLOCK.iterdir() if parent in b.resolve().parents]


def usb_check_users(node, row):
    # Check only on hand-off. A serial adapter or raw disk can still have
    # users even when it has no host mounts. Never signal those processes.
    paths = {"/dev/bus/usb/%03d/%03d" % (row["bus"], row["number"])}
    paths.update("/dev/" + b.name for b in usb_blocks(node))
    for kind in ("tty", "video4linux", "hidraw", "sound", "usbmisc"):
        for dev in Path("/sys/class", kind).glob("*"):
            if node not in dev.resolve().parents:
                continue
            with contextlib.suppress(OSError):
                for line in (dev / "uevent").read_text().splitlines():
                    if line.startswith("DEVNAME="):
                        paths.add("/dev/" + line[8:])
    for proc in Path("/proc").glob("[0-9]*/fd"):
        with contextlib.suppress(OSError):
            for entry in proc.iterdir():
                with contextlib.suppress(OSError):
                    require(os.readlink(entry) not in paths, "VM_USB_OPEN")


def usb_block_busy(blocks, check_open):
    mounted = {line.split()[2] for line in Path("/proc/self/mountinfo").read_text().splitlines()}
    swaps = {line.split()[0] for line in Path("/proc/swaps").read_text().splitlines()[1:]}
    for block in blocks:
        dev = usb_text(block / "dev")
        path = "/dev/" + block.name
        if not dev or dev in mounted or path in swaps or any((block / "holders").iterdir()):
            return True
        if check_open:
            # Read-only exclusive open checks other mount namespaces, swap,
            # RAID and device mapper. Never unmount or stop a host service.
            try:
                fd = os.open(path, os.O_RDONLY | os.O_EXCL | os.O_NONBLOCK | os.O_NOFOLLOW)
                try:
                    if not stat.S_ISBLK(os.fstat(fd).st_mode):
                        return True
                finally:
                    os.close(fd)
            except OSError:
                return True
    return False


def usb_identity(node):
    # The kernel allocates a different devnum on each enumeration. Include the
    # controller, port chain and serial (if available) in the persistent key.
    port = node.name
    vendor, product = (usb_text(node / attr).lower() for attr in ("idVendor", "idProduct"))
    code = vendor + ":" + product
    if not re.fullmatch(r"[0-9a-f]{4}:[0-9a-f]{4}", code):
        return None
    bus, number = int(usb_text(node / "busnum")), int(usb_text(node / "devnum"))
    if not (1 <= bus <= 999 and 1 <= number <= 127):
        return None
    serial = usb_text(node / "serial")
    key = digest(str(node.resolve()), code, serial)[:32]
    label = usb_text(node / "product") or usb_text(node / "manufacturer") or "USB " + code
    return dict(id=key, port=port, code=code, name=label, bus=bus, number=number, hasSerial=bool(serial))


def usb_physical(check_key=None):
    devices = {}
    if not USB_SYS.is_dir():
        return devices
    for node in USB_SYS.iterdir():
        if not re.fullmatch(r"\d+-\d+(\.\d+)*", node.name):
            continue
        try:
            row = usb_identity(node)
            if not row:
                continue
            interfaces = list(node.glob(node.name + ":*"))
            classes = {usb_text(p / "bInterfaceClass") for p in interfaces}
            classes.add(usb_text(node / "bDeviceClass"))
            if "09" in classes:
                continue
            blocks = usb_blocks(node)
            nets = [n for i in interfaces for n in i.glob("net/*")]
            family = ("storage" if blocks or "08" in classes else "network" if nets else
                      "input" if "03" in classes else "audio" if "01" in classes else
                      "video" if "0e" in classes else "other")
            reason = ""
            dev = Path("/dev/bus/usb/%03d/%03d" % (row["bus"], row["number"]))
            if not dev.is_char_device() or usb_text(node / "authorized") == "0":
                reason = "unavailable"
            elif any(int(usb_text(n / "flags") or "1", 0) & 1 for n in nets):
                reason = "network"
            elif blocks and usb_block_busy(blocks, check_key == row["id"]):
                reason = "storage"
            row.update(family=family, speed=usb_text(node / "speed"), reason=reason,
                       generation=node.stat().st_ctime_ns, input="03" in classes)
            devices[row["id"]] = row
        except (ValueError, OSError):
            # A device may have disappeared halfway through enumeration.
            continue
    return devices


def usb_controller(tree):
    return any(c.get("model") != "none" for c in tree.findall("devices/controller[@type='usb']"))


def usb_rules(tree):
    saved = tree.find("metadata/{" + USB_NS + "}devices")
    if saved is None:
        return {}
    return {entry.get("id"): dict(entry.attrib) for entry in saved
            if entry.tag in ("device", "{" + USB_NS + "}device") and re.fullmatch(USB_ID, entry.get("id", ""))}


def usb_save(d, rules):
    root = ET.Element("devices")
    for key in sorted(rules):
        ET.SubElement(root, "device", rules[key])
    d.setMetadata(lv.VIR_DOMAIN_METADATA_ELEMENT, xml(root) if rules else None,
                  "vmusb", USB_NS, lv.VIR_DOMAIN_AFFECT_CONFIG)
    require(usb_rules(ET.fromstring(config(d))) == rules, "VM_USB_CONFIG")


def usb_hosts(tree):
    return tree.findall("devices/hostdev[@type='usb']")


def usb_alias(node):
    alias = node.find("alias")
    return alias.get("name", "") if alias is not None else ""


def usb_address(node):
    addr = node.find("source/address")
    if addr is not None:
        with contextlib.suppress(ValueError):
            return int(addr.get("bus", "")), int(addr.get("device", ""))
    return None


def usb_matches(node, row):
    address = usb_address(node)
    if address is not None and address == (row["bus"], row["number"]):
        return True
    vendor, product = node.find("source/vendor"), node.find("source/product")
    if vendor is not None and product is not None:
        with contextlib.suppress(ValueError):
            return row["code"] == "%04x:%04x" % (int(vendor.get("id", ""), 0), int(product.get("id", ""), 0))
    return False


def usb_inventory(conn, check_key=None):
    devices = usb_physical(check_key)
    for row in devices.values():
        row.update(owner="", ownerName="", live=False, saved=False, managed=True)

    def bind(d, key, info, live=False):
        row = devices.get(key)
        if row is None:
            row = dict(id=key, code=info.get("code", ""), port=info.get("port", ""), name=info.get("name", "USB"),
                       family=info.get("family", "other"), input=False, bus=0, number=0, hasSerial=False,
                       reason="missing", speed="", live=False, saved=False, managed=True, owner="")
            devices[key] = row
        if row["owner"] and row["owner"] != d.UUIDString():
            row.update(reason="conflict", managed=False)
        row.update(owner=d.UUIDString(), ownerName=d.name())
        row["live" if live else "saved"] = True
        return row

    external = []
    for d in conn.listAllDomains(0):
        tree = ET.fromstring(config(d))
        if d.isPersistent():
            for key, info in usb_rules(tree).items():
                bind(d, key, info)
            external.extend((d, f) for f in usb_hosts(tree))
        if d.isActive():
            for dev in usb_hosts(ET.fromstring(d.XMLDesc(0))):
                alias = usb_alias(dev)
                if not re.fullmatch(USB_ALIAS + USB_ID, alias):
                    external.append((d, dev))
                    continue
                key = alias[len(USB_ALIAS):]
                address = usb_address(dev)
                info = {"name": "USB %03d/%03d" % address} if address else {}
                row = bind(d, key, info, live=True)
                row["liveToken"] = digest(xml(dev))
                if usb_address(dev) != (row["bus"], row["number"]):
                    if row["reason"] != "missing":
                        row["reason"] = "replug"
                    external.append((d, dev))
    # Respect existing assignments, including vendor/product-only definitions
    # created by another libvirt client. Never detach them from this panel.
    for d, dev in external:
        for row in devices.values():
            if row["bus"] and usb_matches(dev, row):
                if not row["owner"]:
                    row.update(owner=d.UUIDString(), ownerName=d.name(), managed=False)
                row["reason"] = "external"

    for row in devices.values():
        row["token"] = digest(row)
        row.pop("generation", None)
        row.pop("liveToken", None)
    return sorted(devices.values(), key=lambda row: (row["name"].casefold(), row["port"], row["id"]))


def usb_available(row, owner):
    require(row is not None, "VM_USB_CHANGED")
    require(row["reason"] != "storage", "VM_USB_STORAGE")
    require(row["reason"] != "network", "VM_USB_NETWORK")
    require(row["reason"] not in ("missing", "unavailable", "replug"), "VM_USB_CHANGED")
    require(row["managed"] and not row["reason"] and row["owner"] in ("", owner), "VM_USB_BUSY")


def usb_live_device(d, key):
    return next((h for h in usb_hosts(ET.fromstring(d.XMLDesc(0)))
                 if usb_alias(h) == USB_ALIAS + key), None)


def usb_attach(d, row):
    # Address only. A vendor/product fallback could select a different unit.
    node = USB_SYS / row["port"]
    usb_check_users(node.resolve(), row)
    current_device = usb_identity(node)
    require(current_device and current_device["id"] == row["id"] and
            current_device["number"] == row["number"] and current_device["bus"] == row["bus"], "VM_USB_CHANGED")
    dev = ET.Element("hostdev", mode="subsystem", type="usb")
    src = ET.SubElement(dev, "source")
    ET.SubElement(src, "address", bus=str(row["bus"]), device=str(row["number"]))
    ET.SubElement(dev, "alias", name=USB_ALIAS + row["id"])
    try:
        d.attachDeviceFlags(xml(dev), lv.VIR_DOMAIN_AFFECT_LIVE)
        actual = usb_live_device(d, row["id"])
        require(actual is not None and usb_address(actual) == (row["bus"], row["number"]), "VM_USB_ATTACH")
    except lv.libvirtError:
        raise ValueError("VM_USB_ATTACH")


def usb_detach(d, key):
    dev = usb_live_device(d, key)
    require(dev is not None, "VM_USB_CHANGED")
    try:
        d.detachDeviceFlags(xml(dev), lv.VIR_DOMAIN_AFFECT_LIVE)
        deadline = time.monotonic() + 8
        while usb_live_device(d, key) is not None:
            require(time.monotonic() < deadline, "VM_USB_DETACH")
            time.sleep(0.2)
    except lv.libvirtError:
        raise ValueError("VM_USB_DETACH")


def usb_start(conn, d, tree):
    # Persist only preferences. A bus address is valid for one enumeration.
    # An absent or busy device must never keep the guest from starting.
    rules = usb_rules(tree)
    skipped = 0
    for key in rules:
        try:
            require(state(d) == "running" and usb_controller(ET.fromstring(d.XMLDesc(0))))
            row = next((r for r in usb_inventory(conn, key) if r["id"] == key), None)
            usb_available(row, d.UUIDString())
            require(row["saved"] and not row["live"])
            usb_attach(d, row)
        except (lv.libvirtError, OSError, ValueError):
            skipped += 1
    return dict(usbSkipped=skipped) if skipped else {}


def usb_change(conn, r):
    op = r["op"]
    d, tree = current(conn, r, offline=op == "enableUSB")
    require(d.isPersistent() and state(d) in ("running", "off"), "VM_KVM_CHANGED")
    if op == "enableUSB":
        require(not usb_controller(tree), "VM_KVM_CHANGED")
        tree = ET.fromstring(d.XMLDesc(lv.VIR_DOMAIN_XML_INACTIVE | lv.VIR_DOMAIN_XML_SECURE))
        devices = tree.find("devices")
        for old in devices.findall("controller[@type='usb'][@model='none']"):
            devices.remove(old)
        ET.SubElement(devices, "controller", type="usb", model="qemu-xhci", ports="15")
        current(conn, r, offline=True)
        conn.defineXML(xml(tree))
        return
    key = r["ref"]
    require(re.fullmatch(USB_ID, key), "VM_USB_CHANGED")
    adding = op in ("attachUSB", "rememberUSB")
    row = next((x for x in usb_inventory(conn, key if adding else None) if x["id"] == key), None)
    if adding:
        usb_available(row, d.UUIDString())
    require(row and row["token"] == r["token"], "VM_USB_CHANGED")
    require(row["managed"] and row["owner"] in ("", d.UUIDString()), "VM_USB_BUSY")
    current(conn, r)
    if op in ("attachUSB", "detachUSB"):
        require(state(d) == "running", "VM_KVM_CHANGED")
        if op == "attachUSB":
            require(usb_controller(ET.fromstring(d.XMLDesc(0))), "VM_USB_CONTROLLER")
            require(not row["live"], "VM_USB_BUSY")
            usb_attach(d, row)
        else:
            require(row["live"], "VM_USB_CHANGED")
            usb_detach(d, key)
    else:
        rules = usb_rules(tree)
        if op == "rememberUSB":
            require(usb_controller(tree), "VM_USB_CONTROLLER")
            require(key not in rules, "VM_USB_CHANGED")
            rules[key] = {field: row[field] for field in ("id", "code", "port", "family", "name")}
        else:
            require(op == "forgetUSB" and key in rules, "VM_USB_CHANGED")
            del rules[key]
        usb_save(d, rules)
