"""Read and update the supported subset of persistent libvirt resource settings."""

DISK_LIMITS = {"read": ("read_bytes_sec", 1024**2), "write": ("write_bytes_sec", 1024**2),
               "readIOPS": ("read_iops_sec", 1), "writeIOPS": ("write_iops_sec", 1)}
NET_LIMITS = {"receive": "inbound", "send": "outbound"}


def cpu_list(raw):
    result = set()
    for part in raw.split(","):
        match = re.fullmatch(r"(\^?)([0-9]+)(?:-([0-9]+))?", part)
        require(match, "VM_CPU_PIN")
        start = int(match[2])
        end = int(match[3] or match[2])
        require(0 <= start <= end < 65536, "VM_CPU_PIN")
        values = range(start, end + 1)
        if match[1]:
            result.difference_update(values)
        else:
            result.update(values)
    require(result, "VM_CPU_PIN")
    return sorted(result)


def physical_cores(conn):
    # siblings describes the kernel's actual thread grouping, even when CPU
    # numbers are sparse or two sockets reuse the same physical core IDs.
    caps = ET.fromstring(conn.getCapabilities())
    try:
        _, online, _ = conn.getCPUMap(0)
        allowed = {i for i, enabled in enumerate(online) if enabled}
    except (lv.libvirtError, ValueError, TypeError):
        allowed = None
    groups = {}
    for entry in caps.findall("host/topology/cells/cell/cpus/cpu"):
        cpu = int(entry.get("id"))
        if allowed is not None and cpu not in allowed:
            continue
        if entry.get("core_id") is None or entry.get("socket_id") is None:
            continue
        socket, core = int(entry.get("socket_id")), int(entry.get("core_id"))
        group = (socket, core, entry.get("die_id"), entry.get("siblings"))
        groups.setdefault(group, dict(socket=socket, core=core, threads=[]))["threads"].append(cpu)
    result = list(groups.values())
    for item in result:
        item["threads"].sort()
    return sorted(result, key=lambda x: (x["socket"], x["core"], x["threads"]))


def host_resources(conn, tree=None):
    domain_type = tree.find("os/type") if tree is not None else None
    machine = domain_type.get("machine") if domain_type is not None else "q35"
    arch = domain_type.get("arch") if domain_type is not None else "x86_64"
    virt = tree.get("type") if tree is not None else "kvm"
    models, host_model, maximum = [], "", 256
    try:
        caps = ET.fromstring(conn.getDomainCapabilities(None, arch, machine, virt, 0))
        vcpu = caps.find("vcpu")
        if vcpu is not None and vcpu.get("max"):
            maximum = min(maximum, int(vcpu.get("max")))
        for mode in caps.findall("cpu/mode[@supported='yes']"):
            kind = mode.get("name")
            if kind in ("host-passthrough", "host-model"):
                models.append(kind)
                if kind == "host-model":
                    host_model = mode.findtext("model", "")
            if kind == "custom":
                models.extend(sorted(m.text for m in mode.findall("model[@usable='yes']")
                                     if m.text and m.get("deprecated") != "yes"))
    except lv.libvirtError:
        # Keep the app's normal KVM default available when the driver cannot
        # report named CPU models. Never guess which named models are usable.
        if virt == "kvm":
            models = ["host-passthrough"]
    models.append("default")
    base = Path("/sys/fs/cgroup")
    unified = (base / "cgroup.controllers").is_file()
    if unified:
        controllers = (base / "cgroup.controllers").read_text().split()
    else:
        controllers = [item for path in base.glob("*") if path.is_dir() for item in path.name.split(",")]
        if "blkio" in controllers:
            controllers.append("io")
    tc = shutil.which("tc", path="/sbin:/usr/sbin:/usr/bin:/bin") is not None
    data = dict(models=list(dict.fromkeys(models)), hostModel=host_model, cores=physical_cores(conn),
                maximum=maximum, unified=unified, controllers=sorted(set(controllers)), tc=tc)
    data["stamp"] = digest(data)
    return data


def default_tuning():
    return dict(model="host-passthrough", pins=[], shares=0, percent=0, softMiB=0, weight=0, disks=[], nics=[])


def compact_limits(values):
    while values and not any(values[-1].values()):
        values.pop()
    return values


def compact_pins(pins):
    while pins and not pins[-1]:
        pins.pop()
    return pins


def mib_value(node):
    if node is None:
        return 0
    factor = {"KiB": 1024, "MiB": 1024**2, "GiB": 1024**3, "bytes": 1}.get(node.get("unit", "KiB"))
    if not factor:
        return -1
    size = int(node.text) * factor
    return size // (1024**2) if size % (1024**2) == 0 else -1


def disk_limits(disk):
    io = disk.find("iotune")
    if disk.get("type") not in ("file", "block") or disk.find("throttlefilters") is not None:
        return None
    if io is not None and any(child.tag not in {v[0] for v in DISK_LIMITS.values()} for child in io):
        return None
    result = {}
    for key, (tag, scale) in DISK_LIMITS.items():
        value = int(disk.findtext("iotune/" + tag, "0"))
        if value % scale:
            return None
        result[key] = value // scale
    return result


def network_limits(nic):
    bandwidth = nic.find("bandwidth")
    if nic.get("type") not in ("network", "bridge"):
        return None
    if bandwidth is not None and any(v.tag not in NET_LIMITS.values() or set(v.attrib) != {"average"}
                                     for v in bandwidth):
        return None
    result = {}
    for key, tag in NET_LIMITS.items():
        node = nic.find("bandwidth/" + tag)
        result[key] = int(node.get("average")) if node is not None else 0
    return result


def resource_state(tree):
    value, locked = default_tuning(), set()
    cpu = tree.find("cpu")
    value["model"] = "default"
    if cpu is not None:
        mode = cpu.get("mode", "custom")
        value["model"] = (cpu.findtext("model") or "default") if mode == "custom" else mode
        if mode not in ("host-model", "host-passthrough", "custom") or any(c.tag != "model" for c in cpu):
            locked.add("model")
    count = int(tree.findtext("vcpu"))
    vcpu = tree.find("vcpu")
    if (tree.find("cpu/topology") is not None or tree.find("cpu/numa") is not None
            or tree.find("vcpus") is not None or vcpu.get("current") or
            any(tree.find("cputune/" + k) is not None for k in ("vcpusched", "cachetune", "memorytune"))):
        locked.add("cpu")
    memory = mib_value(tree.find("memory"))
    if (memory < 1 or mib_value(tree.find("currentMemory")) not in (0, memory)
            or any(tree.find(k) is not None for k in ("maxMemory", "devices/memory", "cpu/numa"))):
        locked.add("memory")
    if vcpu.get("cpuset") or vcpu.get("placement") == "auto" or tree.find("numatune") is not None:
        locked.add("pins")
    try:
        pins = [[] for _ in range(min(count, 256))]
        for pin in tree.findall("cputune/vcpupin"):
            index = number(int(pin.get("vcpu")), 0, len(pins) - 1)
            pins[index] = cpu_list(pin.get("cpuset"))
        value["pins"] = compact_pins(pins)
    except ValueError:
        locked.update(("pins", "cpu"))
    value["shares"] = int(tree.findtext("cputune/shares", "0"))
    quota = int(tree.findtext("cputune/global_quota", "-1"))
    period = int(tree.findtext("cputune/global_period", "0"))
    if quota > 0:
        if period > 0 and quota * 100 % period == 0:
            value["percent"] = quota * 100 // period
        else:
            locked.add("percent")
    if any(tree.find("cputune/" + item) is not None for item in ("period", "quota")):
        locked.add("percent")
    value["weight"] = int(tree.findtext("blkiotune/weight", "0"))
    soft = mib_value(tree.find("memtune/soft_limit"))
    if soft < 0 or tree.find("memtune/hard_limit") is not None:
        locked.add("softMiB")
    value["softMiB"] = max(0, soft)
    for key, path, read, fields in (("disks", "devices/disk[@device='disk']", disk_limits, DISK_LIMITS),
                                    ("nics", "devices/interface", network_limits, NET_LIMITS)):
        for i, device in enumerate(tree.findall(path)):
            limits = read(device)
            if limits is None:
                locked.add(key + str(i))
                limits = dict.fromkeys(fields, 0)
            value[key].append(limits)
        compact_limits(value[key])
    return value, locked


def resource_report(conn, request):
    tree = None
    result = dict(locked=[], disks=[], nics=[], editable=True)
    if request.get("id"):
        domain, tree = current(conn, request)
        tuning, locked = resource_state(tree)
        disks = [d.find("target").get("dev") for d in tree.findall("devices/disk[@device='disk']")]
        nics = []
        for i, nic in enumerate(tree.findall("devices/interface")):
            src = nic.find("source")
            label = (src.get("network") or src.get("bridge")) if src is not None else None
            nics.append(label or ("NIC " + str(i + 1)))
        result.update(tuning=tuning, cpu=int(tree.findtext("vcpu")), memory=mib_value(tree.find("memory")),
                      locked=sorted(locked), disks=disks, nics=nics,
                      editable=state(domain) == "off" and domain.isPersistent() and not domain.hasManagedSaveImage(0))
    result["host"] = host_resources(conn, tree)
    return result


def clean_tuning(raw):
    # Rebuild nested values explicitly. Never store arbitrary extra request
    # fields in a template or interpret a request key as an XML element name.
    require(isinstance(raw, dict))
    value = default_tuning()
    model = raw["model"]
    require(isinstance(model, str) and 0 < len(model) <= 128 and model.isprintable(), "VM_CPU_MODEL")
    value["model"] = model
    require(isinstance(raw["pins"], list) and len(raw["pins"]) <= 256, "VM_CPU_PIN")
    for group in raw["pins"]:
        require(isinstance(group, list) and len(group) <= 65536, "VM_CPU_PIN")
        value["pins"].append(sorted(set(number(t, 0, 65535) for t in group)))
    compact_pins(value["pins"])
    for key in ("shares", "percent", "softMiB", "weight"):
        value[key] = number(raw[key], 0, 2**53 - 1)
    for key, fields in (("disks", DISK_LIMITS), ("nics", NET_LIMITS)):
        require(isinstance(raw[key], list) and len(raw[key]) <= 256)
        value[key] = compact_limits([{k: number(limits[k], 0, 2**53 - 1) for k in fields}
                                    for limits in raw[key]])
    return value


def check_tuning(r, host, drive_count, nic_count, previous=None, locked=(), old_cpu=None, old_memory=None):
    value = clean_tuning(r["tuning"])
    cpu, memory = number(r["cpu"], 1, 256), number(r["memory"], 256, 4194304)
    if host["stamp"] != r.get("resourceStamp"):
        raise ValueError("VM_CPU_CHANGED")
    require(cpu <= host["maximum"] or cpu == old_cpu, "VM_CPU_COUNT")
    for key in ("pins", "shares", "percent", "softMiB", "weight", "model"):
        if previous is not None and value[key] == previous[key]:
            continue
        require(key not in locked, "VM_KVM_COMPLEX")
        if key == "model":
            require(value[key] in host["models"], "VM_CPU_MODEL")
        if key == "pins":
            threads = {t for core in host["cores"] for t in core["threads"]}
            require(all(set(group) <= threads for group in value["pins"]), "VM_CPU_PIN")
        if not value[key]:
            continue
        controller = {"shares": "cpu", "percent": "cpu", "weight": "io", "softMiB": "memory"}.get(key)
        require(not controller or controller in host["controllers"], "VM_CPU_CONTROLLER")
        if key == "shares":
            number(value[key], 1 if host["unified"] else 2, 10000 if host["unified"] else 262144)
        if key == "weight":
            number(value[key], 100, 1000)
    require(len(value["pins"]) <= cpu, "VM_CPU_PIN")
    if previous is None or value["percent"] != previous["percent"] or cpu != old_cpu:
        require(value["percent"] <= cpu * 100, "VM_CPU_QUOTA")
    if previous is None or value["softMiB"] != previous["softMiB"] or memory != old_memory:
        require(value["softMiB"] <= memory, "VM_CPU_MEMORY")
    for key, count in (("disks", drive_count), ("nics", nic_count)):
        require(len(value[key]) <= count, "VM_KVM_CHANGED")
        before = previous[key] if previous else []
        for i in range(max(len(before), len(value[key]))):
            now = value[key][i] if i < len(value[key]) else {}
            old = before[i] if i < len(before) else {}
            if old == now or not (any(old.values()) or any(now.values())):
                continue
            require(key + str(i) not in locked, "VM_KVM_COMPLEX")
            for field, raw in now.items():
                number(raw, 0, 2**31 - 1 if key == "nics" or field.endswith("IOPS") else 1048576)
            if key == "nics" and any(now.values()):
                require(host["tc"], "VM_CPU_NETWORK")
    return value


def prepare_tuning(conn, r, drives):
    r["tuning"] = check_tuning(r, host_resources(conn), drives, int(bool(r["network"])))


def update_xml(parent, section, names, items):
    """Replace only managed children. Preserve unrelated libvirt settings."""
    container = parent.find(section)
    if container is None:
        if not items:
            return
        container = ET.SubElement(parent, section)
    for node in list(container):
        if node.tag in names:
            container.remove(node)
    for tag, text, attributes in items:
        child = ET.SubElement(container, tag, attributes)
        if text is not None:
            child.text = str(text)
    if not len(container) and not container.attrib:
        parent.remove(container)


def apply_tuning(tree, value, previous):
    if value["model"] != previous["model"]:
        cpu = tree.find("cpu")
        if cpu is not None:
            tree.remove(cpu)
        model = value["model"]
        if model in ("host-passthrough", "host-model"):
            ET.SubElement(tree, "cpu", mode=model)
        elif model != "default":
            cpu = ET.SubElement(tree, "cpu", mode="custom", match="exact", check="full")
            ET.SubElement(cpu, "model", fallback="forbid").text = model
    if value["pins"] != previous["pins"]:
        items = [("vcpupin", None, dict(vcpu=str(i), cpuset=",".join(map(str, group))))
                 for i, group in enumerate(value["pins"]) if group]
        update_xml(tree, "cputune", {"vcpupin"}, items)
    if value["percent"] != previous["percent"]:
        quota = value["percent"] * 1000
        items = [("global_period", 100000, {}), ("global_quota", quota, {})] if quota else []
        update_xml(tree, "cputune", {"global_period", "global_quota"}, items)
    for key, section, tag in (("shares", "cputune", "shares"), ("weight", "blkiotune", "weight"),
                              ("softMiB", "memtune", "soft_limit")):
        if value[key] != previous[key]:
            attrs = {"unit": "MiB"} if key == "softMiB" else {}
            update_xml(tree, section, {tag}, [(tag, value[key], attrs)] if value[key] else [])
    for key, path in (("disks", "devices/disk[@device='disk']"), ("nics", "devices/interface")):
        for i, device in enumerate(tree.findall(path)):
            old = previous[key][i] if i < len(previous[key]) else {}
            new = value[key][i] if i < len(value[key]) else {}
            if old == new or not (any(old.values()) or any(new.values())):
                continue
            if key == "disks":
                items = [(tag, new[k] * scale, {}) for k, (tag, scale) in DISK_LIMITS.items() if new.get(k)]
                update_xml(device, "iotune", {v[0] for v in DISK_LIMITS.values()}, items)
            else:
                items = [(tag, None, dict(average=str(new[k]))) for k, tag in NET_LIMITS.items() if new.get(k)]
                update_xml(device, "bandwidth", set(NET_LIMITS.values()), items)


def edit_resources(conn, tree, r):
    before, locked = resource_state(tree)
    old_cpu, old_memory = int(tree.findtext("vcpu")), mib_value(tree.find("memory"))
    require("cpu" not in locked or r["cpu"] == old_cpu, "VM_KVM_COMPLEX")
    require("memory" not in locked or r["memory"] == old_memory, "VM_KVM_COMPLEX")
    value = check_tuning(r, host_resources(conn, tree), len(tree.findall("devices/disk[@device='disk']")),
                         len(tree.findall("devices/interface")), before, locked, old_cpu, old_memory)
    apply_tuning(tree, value, before)
    resources(tree, r, old_cpu, old_memory)
