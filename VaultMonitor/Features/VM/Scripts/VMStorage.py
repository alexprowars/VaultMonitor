def mounts():
    result = []
    for line in Path("/proc/self/mountinfo").read_text().splitlines():
        bits = line.split()
        path = bits[4].replace(r"\040", " ")
        if path != "/" and not path.startswith(("/mnt/", "/media/", "/srv/")):
            continue
        if "rw" not in bits[5].split(",") or os.path.realpath(path) != path:
            continue
        if not re.fullmatch(r"/[A-Za-z0-9_./ -]*", path):
            continue
        try:
            result.append(dict(id=path, available=shutil.disk_usage(path).free, device=bits[2]))
        except OSError:
            pass
    return result


def mount_root(r):
    m = next((v for v in mounts() if v["id"] == r["mount"] and v["device"] == r["mountDevice"]), None)
    require(m, "VM_KVM_MOUNT")
    return Path(m["id"])


def folder(path, create=False, mode=0o711):
    path = Path(path)
    require(path.is_absolute() and ".." not in path.parts and path.resolve() == path, "VM_KVM_PATH")
    if create:
        try:
            path.mkdir(mode=mode)
        except FileExistsError:
            pass
        else:
            # Give QEMU search permission, without granting directory listings.
            path.chmod(mode)
    require(path.is_dir() and not path.is_symlink(), "VM_KVM_PATH")
    return path


def pool_target(base, raw):
    require(isinstance(raw, str) and raw.isprintable(), "VM_KVM_PATH")
    target = Path(raw)
    require(str(target) == raw and ".." not in target.parts and base in target.parents, "VM_KVM_PATH")
    if base == Path("/"):
        require(raw.startswith(("/var/lib/libvirt/", "/srv/")), "VM_KVM_PATH")
    return target


def create_pool_directory(base, target, exclusive=False, share_gid=None):
    # Resolve one component at a time without following links. Linux mount IDs
    # also distinguish a nested bind mount from its parent on the same device.
    def mount_id(fd):
        info = Path(f"/proc/self/fdinfo/{fd}").read_text().splitlines()
        return next(line for line in info if line.startswith("mnt_id:"))

    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    fd = os.open(base, flags)
    try:
        expected = mount_id(fd)
        parts = target.relative_to(base).parts
        for index, part in enumerate(parts):
            created = False
            if not exclusive or index == len(parts) - 1:
                try:
                    os.mkdir(part, 0o711, dir_fd=fd)
                    created = True
                except FileExistsError:
                    require(not exclusive, "VM_KVM_EXISTS")
            try:
                child = os.open(part, flags, dir_fd=fd)
            except (NotADirectoryError, FileNotFoundError):
                raise ValueError("VM_KVM_PATH")
            os.close(fd)
            fd = child
            require(mount_id(fd) == expected, "VM_KVM_MOUNT")
            if created:
                if share_gid is not None:
                    os.fchown(fd, -1, share_gid)
                    os.fchmod(fd, 0o770)
                else:
                    os.fchmod(fd, 0o711)
        require(target.resolve() == target and os.path.samestat(target.stat(), os.fstat(fd)), "VM_KVM_CHANGED")
    finally:
        os.close(fd)


def file_token(path):
    st = path.lstat()
    require(stat.S_ISREG(st.st_mode) and st.st_nlink == 1, "VM_KVM_PATH")
    return digest(str(path), st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns, st.st_ctime_ns)


def pool_row(p):
    definition = p.XMLDesc(0)
    root = ET.fromstring(definition)
    target = root.findtext("target/path", "")
    active = bool(p.isActive())
    allowed = (root.get("type") == "dir" and target.startswith(("/var/lib/libvirt/", "/mnt/", "/media/", "/srv/"))
               and os.path.realpath(target) == target and os.path.isdir(target))
    if target.startswith(("/mnt/", "/media/")) or target.startswith("/srv/") and target.endswith("/VirtualMachines/images"):
        allowed = allowed and any(Path(m["id"]) in Path(target).parents or m["id"] == target
                                  for m in mounts() if m["id"] != "/")
    location = None
    if allowed:
        info = os.stat(target)
        location = (info.st_dev, info.st_ino)
    storage = p.info() if active else None
    return dict(id=p.UUIDString(), name=p.name(), path=target, active=active,
                auto=bool(p.isPersistent() and p.autostart()), usable=allowed and active,
                capacity=storage[1] if storage else 0, available=storage[3] if storage else 0,
                stamp=digest(p.UUIDString(), target, location, active, bool(p.isPersistent() and p.autostart())))


def volumes(row):
    if not row["usable"]:
        return []
    result = []
    try:
        for path in folder(row["path"]).iterdir():
            if path.name.startswith(".") or path.suffix.lower() not in MEDIA or path.is_symlink():
                continue
            try:
                token = file_token(path)
                info = path.stat()
                result.append(dict(id=str(path), pool=row["id"], stamp=token, bytes=info.st_size, allocated=info.st_blocks * 512,
                                   iso=path.suffix.lower() == ".iso"))
            except (OSError, ValueError):
                continue
    except PermissionError:
        pass
    return sorted(result, key=lambda x: x["id"])


def get_pool(conn, r):
    p = conn.storagePoolLookupByUUIDString(identifier(r["pool"]))
    row = pool_row(p)
    require(row["usable"] and r["poolPath"] == row["path"] and r["poolStamp"] == row["stamp"], "VM_KVM_MOUNT")
    return p, folder(row["path"])


def selected_file(conn, r):
    p = conn.storagePoolLookupByUUIDString(identifier(r["sourcePool"]))
    row = pool_row(p)
    path = Path(r["image"])
    require(row["usable"] and str(path.parent) == row["path"] and path.suffix.lower() in MEDIA and
            file_token(path) == r["imageStamp"], "VM_KVM_CHANGED")
    return path


def in_use(conn, path, owner=None, device=None):
    for d in conn.listAllDomains(0):
        definitions = [config(d)]
        if d.isActive():
            definitions.append(d.XMLDesc(0))
        definitions.extend(s.getXMLDesc(0) for s in d.listAllSnapshots(0))
        for i, raw in enumerate(definitions):
            tree = ET.fromstring(raw)
            allowed = None
            if i == 0 and owner is not None and d.UUIDString() == owner and not d.isActive():
                for disk in tree.findall("devices/disk"):
                    target = disk.find("target")
                    if target is not None and target.get("dev") == device:
                        allowed = disk.find("source")
            for src in tree.iter("source"):
                if src is allowed:
                    continue
                if src.get("file") and os.path.realpath(src.get("file")) == str(path):
                    return True
                if src.get("volume") == path.name:
                    return True
    return False


def pool_change(conn, r):
    op = r["op"]
    if op == "newFolder":
        base = mount_root(r)
        target = pool_target(base, r["poolPath"])
        create_pool_directory(base, target, exclusive=True)
        return dict(path=str(target))
    if op == "newPool":
        base = mount_root(r)
        label = name(r["name"])
        target = pool_target(base, r["poolPath"])
        check_pool_shares(conn, target)
        require(not any(pool_row(p)["path"] == str(target) or p.name() == r["name"]
                        for p in conn.listAllStoragePools(0)), "VM_KVM_EXISTS")
        create_pool_directory(base, target)
        require(mount_root(r) == base, "VM_KVM_MOUNT")
        root = ET.Element("pool", type="dir")
        ET.SubElement(root, "name").text = label
        ET.SubElement(ET.SubElement(root, "target"), "path").text = str(target)
        obj = conn.storagePoolDefineXML(xml(root), 0)
        activate(obj)
        return dict(pool=obj.UUIDString())
    elif op in ("newDisk", "grow", "removeFile", "refreshPool"):
        p, dest = get_pool(conn, r)
        if op == "newDisk":
            create_disk(dest / (name(r["name"]) + ".qcow2"), r["size"])
        elif op in ("grow", "removeFile"):
            path = selected_file(conn, r)
            require(path.parent == dest and not in_use(conn, path), "VM_KVM_ATTACHED")
            if op == "grow":
                require(path.suffix.lower() == ".qcow2")
                grow_disk(path, r["size"])
            else:
                # Quarantine instead of unlinking a possible base image.
                trash = folder(dest / ".vaultmonitor-trash", True, 0o700)
                path.rename(trash / (str(uuid.uuid4()) + "-" + path.name))
        p.refresh(0)
    else:
        p = conn.storagePoolLookupByUUIDString(identifier(r["id"]))
        require(pool_row(p)["stamp"] == r["stamp"], "VM_KVM_CHANGED")
        if op == "poolStop":
            require(p.isPersistent())
            p.destroy(0)
        elif op == "poolStart":
            p.create(0)
        elif op == "poolAuto":
            p.setAutostart(not p.autostart())
        else:
            require(not p.isActive())
            p.undefine()


def activate(obj):
    try:
        obj.create(0) if isinstance(obj, lv.virStoragePool) else obj.create()
        obj.setAutostart(True)
    except Exception:
        if not obj.isActive():
            obj.undefine()
        raise


def network_row(n):
    tree = ET.fromstring(n.XMLDesc(0))
    mode = tree.find("forward")
    bridge = tree.find("bridge")
    ip = tree.find("ip")
    active = bool(n.isActive())
    auto = bool(n.isPersistent() and n.autostart())
    dhcp = tree.find("ip/dhcp/range")
    return dict(id=n.UUIDString(), name=n.name(), active=active, auto=auto,
                mode=mode.get("mode", "") if mode is not None else "isolated",
                bridge=bridge.get("name", "") if bridge is not None else "",
                address=ip.get("address", "") if ip is not None else "",
                dhcp=(dhcp.get("start", "") + " – " + dhcp.get("end", "")) if dhcp is not None else "",
                stamp=digest(n.UUIDString(), xml(tree), active, auto))


def bridges():
    return sorted(p.name for p in Path("/sys/class/net").iterdir() if (p / "bridge").is_dir())


def network_xml(r):
    root = ET.Element("network")
    ET.SubElement(root, "name").text = name(r["name"])
    mode = r["mode"]
    require(mode in ("bridge", "nat", "isolated"))
    if mode == "bridge":
        require(r["address"] in bridges(), "VM_KVM_CHANGED")
        ET.SubElement(root, "forward", mode="bridge")
        ET.SubElement(root, "bridge", name=r["address"])
    else:
        net = ipaddress.IPv4Network(r["address"])
        require(16 <= net.prefixlen <= 29 and any(net.subnet_of(ipaddress.IPv4Network(cidr))
                for cidr in ("192.168.0.0/16", "172.16.0.0/12", "10.0.0.0/8")))
        if mode == "nat":
            ET.SubElement(root, "forward", mode="nat")
        ip = ET.SubElement(root, "ip", address=str(net[1]), netmask=str(net.netmask))
        if r["dhcp"]:
            ET.SubElement(ET.SubElement(ip, "dhcp"), "range", start=str(net[2]), end=str(net[-2]))
    return xml(root)


def network_change(conn, r):
    op = r["op"]
    if op == "newNetwork":
        require(all(n.name() != r["name"] for n in conn.listAllNetworks(0)), "VM_KVM_EXISTS")
        activate(conn.networkDefineXML(network_xml(r)))
        return
    net = conn.networkLookupByUUIDString(identifier(r["id"]))
    require(network_row(net)["stamp"] == r["stamp"], "VM_KVM_CHANGED")
    if op == "netStart":
        net.create()
    elif op == "netAuto":
        net.setAutostart(not net.autostart())
    else:
        require(net.isPersistent())
        for d in conn.listAllDomains(0):
            for definition in (config(d), d.XMLDesc(0)):
                require(not any(s.get("network") == net.name() for s in
                                ET.fromstring(definition).findall("devices/interface/source")), "VM_KVM_ATTACHED")
        if op == "netStop":
            net.destroy()
        else:
            require(not net.isActive())
            net.undefine()
