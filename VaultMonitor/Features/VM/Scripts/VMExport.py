"""Read the hardware subset of offline exports. Never execute source configuration."""
from urllib.parse import unquote

IMPORT_IMAGES = (".vmdk", ".vdi", ".qcow2", ".raw", ".img")
IMPORT_EXTENSIONS = (".ova", ".ovf", ".vmx", ".vbox", ".conf", ".vma", ".vma.zst", ".vma.gz", ".vma.lzo") + IMPORT_IMAGES
IMPORT_LIMIT = 4 * 1024**2
IMPORT_MAX = 64 * 1024 * GIB


def component(value):
    require(isinstance(value, str) and value.isprintable() and value.strip() == value and
            0 < len(value.encode()) <= 255 and not value.startswith(".") and
            not any(c in value for c in "/\\:"), "VM_IMPORT_PATH")
    return value


def hardware(label, cpu, memory, efi=False, windows=False):
    suggestion = re.sub(r"[^a-zA-Z0-9_.-]+", "-", label).strip("._-")[:63] or "imported-vm"
    return dict(name=suggestion, cpu=number(int(cpu), 1, 256),
                memory=number(int(memory), 256, 4194304), efi=bool(efi), windows=bool(windows))


def export_xml(data):
    require(b"\0" not in data and b"<!DOCTYPE" not in data.upper() and b"<!ENTITY" not in data.upper(),
            "VM_IMPORT_CONFIG")
    root = ET.fromstring(data.decode("utf-8-sig"))
    for node in root.iter():
        node.tag = node.tag.split("}")[-1]
        node.attrib = {k.split("}")[-1]: v for k, v in node.attrib.items()}
    return root


def ovf_config(data, label):
    root = export_xml(data)
    systems = root.findall(".//VirtualSystem")
    require(root.tag == "Envelope" and len(systems) == 1, "VM_IMPORT_CONFIG")
    system = systems[0]
    refs, drives = {}, {}
    for entry in root.findall("References/File"):
        key = entry.get("id")
        require(key and key not in refs and not entry.get("compression"), "VM_IMPORT_CONFIG")
        refs[key] = unquote(entry.get("href", ""), errors="strict").removeprefix("./")
    for disk in root.findall("DiskSection/Disk"):
        key = disk.get("diskId")
        require(key and key not in drives and disk.get("fileRef") in refs and not disk.get("parentRef"),
                "VM_IMPORT_DISK")
        drives[key] = component(refs[disk.get("fileRef")])
    paths = []
    cpu, ram = 2, 2048
    for item in system.findall("VirtualHardwareSection/Item"):
        kind = item.findtext("ResourceType", "").strip()
        if kind == "3":
            cpu = item.findtext("VirtualQuantity")
        elif kind == "4":
            value = int(item.findtext("VirtualQuantity"))
            unit = item.findtext("AllocationUnits", "MB").lower().replace(" ", "")
            if unit in ("byte*2^30", "gib", "gb", "gigabytes"):
                value *= 1024
            elif unit in ("byte", "bytes"):
                value //= 1024**2
            else:
                require(unit in ("byte*2^20", "mb", "mib", "megabytes", "megabyte"), "VM_IMPORT_CONFIG")
            ram = value
        elif kind == "17":
            key = item.findtext("HostResource", "").strip().split("/")[-1]
            require(key in drives, "VM_IMPORT_DISK")
            paths.append(drives[key])
    require(not paths or len(paths) == len(drives), "VM_IMPORT_DISK")
    os_id = system.find("OperatingSystemSection")
    hint = "" if os_id is None else os_id.get("osType", "") + " " + os_id.findtext("Description", "")
    machine = system.find("Machine")
    if machine is not None:
        hint += " " + machine.get("OSType", "")
    efi = any(n.get("key") == "firmware" and n.get("value", "").lower() in ("efi", "uefi")
              for n in system.iter("Config")) or any(n.get("type", "").upper().startswith("EFI")
                                                     for n in system.iter("Firmware"))
    require("arm64" not in hint.lower() and "aarch64" not in hint.lower(), "VM_IMPORT_ARCH")
    return hardware(system.findtext("Name") or system.get("id") or label, cpu, ram, efi,
                    re.search(r"\bwin(?:dows|\d|nt)", hint, re.I)), paths or list(drives.values())


def vbox_config(data, label):
    root = export_xml(data)
    machine = root.find("Machine") if root.tag == "VirtualBox" else None
    require(machine is not None and machine.find("Snapshot") is None and not machine.get("currentSnapshot"),
            "VM_IMPORT_CONFIG")
    require(all(node.get("architecture", "x86").lower() in ("x86", "amd64", "x86_64")
                for node in [machine, *machine.findall("Platform")]) and
            "arm" not in machine.get("OSType", "").lower(), "VM_IMPORT_ARCH")
    drives = {}
    for node in machine.findall("MediaRegistry/HardDisks/HardDisk"):
        key = node.get("uuid")
        require(key and key not in drives and node.find("HardDisk") is None, "VM_IMPORT_DISK")
        drives[key] = node.get("location")
    paths = []
    for dev in machine.findall(".//StorageController/AttachedDevice"):
        if dev.get("type") == "HardDisk":
            image = dev.find("Image")
            require(image is not None and image.get("uuid") in drives, "VM_IMPORT_DISK")
            paths.append(component(drives[image.get("uuid")]))
    hw = machine.find("Hardware")
    require(hw is not None, "VM_IMPORT_CONFIG")
    cpu, ram, firmware = hw.find("CPU"), hw.find("Memory"), hw.find("Firmware")
    return hardware(machine.get("name", label), cpu.get("count", 1) if cpu is not None else 1,
                    ram.get("RAMSize") if ram is not None else 2048,
                    firmware is not None and firmware.get("type", "").upper().startswith("EFI"),
                    machine.get("OSType", "").lower().startswith("win")), paths


def vmx_config(data, label):
    config = {}
    for line in data.decode("utf-8-sig").splitlines():
        match = re.fullmatch(r'\s*([\w.:-]+)\s*=\s*"([^"]*)"\s*', line)
        if match:
            require(match[1].lower() not in config, "VM_IMPORT_CONFIG")
            config[match[1].lower()] = match[2]
        elif re.match(r"\s*(?:ide|scsi|sata|nvme)\d+:\d+\.filename", line, re.I):
            raise ValueError("VM_IMPORT_CONFIG")
    devices = []
    for key, value in config.items():
        match = re.fullmatch(r"((?:ide|scsi|sata|nvme)(\d+):(\d+))\.filename", key)
        if match and config.get(match[1] + ".present", "true").lower() == "true":
            if "cdrom" in config.get(match[1] + ".devicetype", "").lower() or value.lower().endswith(".iso"):
                continue
            require(value.lower().endswith(".vmdk"), "VM_IMPORT_DISK")
            devices.append((int(match[2]), int(match[3]), component(value)))
    guest = config.get("guestos", "").lower()
    require("arm" not in guest, "VM_IMPORT_ARCH")
    return hardware(config.get("displayname", label), config.get("numvcpus", 1), config.get("memsize", 2048),
                    config.get("firmware", "").lower() == "efi", guest.startswith("win")), [v[2] for v in sorted(devices)]


def pve_config(data, label, available):
    # Only current values before [snapshot] sections. Never evaluate args,
    # hooks, storage paths, passthrough devices or network configuration.
    config = {}
    for line in data.rstrip(b"\0").decode("utf-8-sig").splitlines():
        if line.startswith("["):
            break
        key, sep, value = line.partition(":")
        if sep and re.fullmatch(r"[\w-]+", key):
            config[key] = value.strip()
    require(config.get("arch", "x86_64") == "x86_64", "VM_IMPORT_ARCH")
    boot = config.get("boot", "").removeprefix("order=").split(";")
    if config.get("bootdisk") and not any(re.fullmatch(r"(scsi|sata|ide|virtio)\d+", x) for x in boot):
        boot = [config["bootdisk"]]
    devices = {}
    for key, value in config.items():
        if not re.fullmatch(r"(scsi|sata|ide|virtio)\d+", key):
            continue
        volume, *options = value.split(",")
        if volume == "none" or "media=cdrom" in options or volume.endswith("cloudinit"):
            continue
        if available is not None:
            require("drive-" + key in available, "VM_IMPORT_MISSING")
            devices[key] = "drive-" + key
        else:
            volume = volume.removeprefix("file=").split(":")[-1]
            if re.fullmatch(r"\d+/[^/]+", volume):
                volume = volume.split("/")[1]
            devices[key] = component(volume)
    ordered = sorted(devices, key=lambda x: boot.index(x) if x in boot else len(boot))
    if available is not None:
        require(set(devices.values()) == available, "VM_IMPORT_MISSING")
    cpu = int(config.get("cores", 1)) * int(config.get("sockets", 1))
    ram = config.get("memory", "2048").removeprefix("current=").split(",")[0]
    return hardware(config.get("name", label), cpu, ram, config.get("bios") == "ovmf",
                    config.get("ostype", "").startswith("w")), [devices[k] for k in ordered]


def import_disk_header(file, size, read):
    """Select a format explicitly. Reject references before invoking qemu-img."""
    suffix = Path(file).suffix.lower()
    require(suffix in IMPORT_IMAGES and size > 0, "VM_IMPORT_DISK")
    header = read(0, min(512, size))
    if suffix == ".vmdk":
        if header.startswith(b"KDMV") and len(header) == 512:
            sectors, _, offset, count = struct.unpack_from("<4Q", header, 12)
            require(sectors and offset and 0 < count <= 2048 and (offset + count) * 512 <= size, "VM_IMPORT_DISK")
            descriptor = read(offset * 512, count * 512)
            require(b"parentfilenamehint" not in descriptor.lower() and
                    re.search(rb'(?im)^\s*parentCID\s*=\s*ffffffff\s*$', descriptor) and
                    re.search(rb'(?im)^\s*createType\s*=\s*"(monolithicSparse|streamOptimized)"', descriptor),
                    "VM_IMPORT_DISK")
            return "vmdk", sectors * 512, None
        # A standalone ESXi descriptor is treated as metadata only. Never
        # pass a textual VMDK to QEMU, which could resolve arbitrary extents.
        require(size <= IMPORT_LIMIT, "VM_IMPORT_DISK")
        descriptor = read(0, size).decode("utf-8-sig")
        extents = [x.strip() for x in descriptor.splitlines() if re.match(r"\s*(RW|RDONLY|NOACCESS)\b", x)]
        require(len(extents) == 1 and "parentfilenamehint" not in descriptor.lower() and
                re.search(r"(?im)^\s*parentCID\s*=\s*ffffffff\s*$", descriptor), "VM_IMPORT_DISK")
        extent = re.fullmatch(r'RW\s+(\d+)\s+(?:VMFS|FLAT)\s+"([^"]+)"(?:\s+0)?', extents[0])
        require(extent and extent[2].lower().endswith(".vmdk"), "VM_IMPORT_DISK")
        return "raw", int(extent[1]) * 512, component(extent[2])
    if suffix == ".vdi":
        require(len(header) == 512 and struct.unpack_from("<I", header, 64)[0] == 0xbeda107f and
                struct.unpack_from("<I", header, 76)[0] in (1, 2) and not any(header[424:456]), "VM_IMPORT_DISK")
        return "vdi", struct.unpack_from("<Q", header, 368)[0], None
    if header.startswith(b"QFI\xfb"):
        require(len(header) >= 104 and int.from_bytes(header[4:8], "big") in (2, 3) and
                not any(header[8:20]) and not any(header[32:36]) and not any(header[60:64]) and
                (header[7] == 2 or not int.from_bytes(header[72:80], "big") & 7), "VM_IMPORT_DISK")
        return "qcow2", int.from_bytes(header[24:32], "big"), None
    require(suffix in (".raw", ".img") and size % 512 == 0, "VM_IMPORT_DISK")
    return "raw", size, None
