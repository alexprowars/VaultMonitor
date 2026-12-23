"""Run locally on the selected hypervisor. No persistent process or remote API listener."""
import base64
import contextlib
import fcntl
import hashlib
import ipaddress
import json
import os
from pathlib import Path
import re
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import time
import uuid
import zlib
import xml.etree.ElementTree as ET

import libvirt as lv

URI = "qemu:///system"
GIB = 1024 ** 3
JOB_DIR = Path("/var/lib/vaultmonitor/vm-jobs")
UNITS = Path("/etc/systemd/system")
SYSTEMD = Path("/run/systemd/system")
MEDIA = {".iso", ".img", ".qcow2", ".raw"}
READS = {"inventory", "display", "addresses", "sshInfo", "guestInfo", "agentInfo", "screen", "diskInfo", "checkShare"}
AGENT_PORT = "org.qemu.guest_agent.0"
SSH_METADATA = "{urn:vaultmonitor:guest}ssh"
STATES = {0: "unknown", 1: "running", 2: "blocked", 3: "paused", 4: "shutdown",
          5: "off", 6: "crashed", 7: "suspended"}


def require(ok, message="VM_KVM_INVALID"):
    if not ok:
        raise ValueError(message)


def name(value):
    require(isinstance(value, str) and re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_.-]{0,62}", value))
    return value


def identifier(value):
    require(str(uuid.UUID(value)) == value)
    return value


def number(value, lower, upper):
    require(type(value) is int and lower <= value <= upper)
    return value


def digest(*values):
    return hashlib.sha256(json.dumps(values, sort_keys=True).encode()).hexdigest()


def xml(tree):
    return ET.tostring(tree, encoding="unicode")


def run(*args, timeout=60):
    result = subprocess.run(args, stdin=subprocess.DEVNULL, capture_output=True,
                            timeout=timeout, env={"PATH": "/usr/sbin:/usr/bin:/sbin:/bin", "LC_ALL": "C"})
    if result.returncode:
        raise ValueError(Path(args[0]).name + ": " + result.stderr.decode(errors="replace")[-512:])
    return result.stdout


def connected(write):
    if write:
        return lv.open(URI), True
    try:
        # Prefer the read-only socket for listing. The RW socket is probed separately.
        conn = lv.openReadOnly(URI)
    except lv.libvirtError:
        return lv.open(URI), True
    try:
        probe = lv.open(URI)
        probe.close()
        return conn, True
    except lv.libvirtError:
        return conn, False


def config(d):
    return d.XMLDesc(lv.VIR_DOMAIN_XML_INACTIVE if d.isPersistent() else 0)


def state(d):
    return STATES.get(d.state()[0], "unknown")


def domain_stamp(d, definition, status):
    return digest(d.UUIDString(), definition, status, d.ID(), d.autostart() if d.isPersistent() else False)


def current(conn, req, offline=False):
    d = conn.lookupByUUIDString(identifier(req["id"]))
    definition, status = config(d), state(d)
    require(req["stamp"] == domain_stamp(d, definition, status), "VM_KVM_CHANGED")
    if offline:
        require(status == "off" and d.isPersistent() and not d.hasManagedSaveImage(0), "VM_KVM_OFFLINE")
    return d, ET.fromstring(definition)


def display_host(g):
    child = g.find("listen")
    return child.get("address", g.get("listen")) if child is not None else g.get("listen")


def display_info(tree):
    for g in tree.findall("devices/graphics"):
        port = int(g.get("port", "-1"))
        if display_host(g) == "127.0.0.1" and g.get("type") in ("vnc", "spice") and 5900 <= port <= 65535:
            return dict(kind=g.get("type"), port=port)
    return None


def changeable_video(tree):
    # Leave multi-head, accelerated and custom devices to their original manager.
    videos = tree.findall("devices/video")
    if len(videos) != 1 or videos[0].attrib or any(
            child.tag not in ("model", "alias", "address") for child in videos[0]):
        return None
    models = videos[0].findall("model")
    if len(models) != 1:
        return None
    model = models[0]
    kind = model.get("type")
    if (kind not in ("vga", "virtio") or len(model) or model.get("heads", "1") != "1" or
            model.get("primary", "yes") != "yes" or model.get("vram", "16384") != "16384" or
            set(model.attrib) - {"type", "heads", "primary", "vram"}):
        return None
    return kind


def supports_clipboard(conn):
    return conn.getLibVersion() >= 8_004_000 and conn.getVersion() >= 6_001_000


def clipboard_channel(tree):
    # Do not replace a SPICE channel or an unrelated virtio port.
    for channel in tree.findall("devices/channel"):
        target = channel.find("target")
        if channel.get("type") == "qemu-vdagent" or (
                target is not None and target.get("name") == "com.redhat.spice.0"):
            return channel
    return None


def clipboard_state(tree):
    graphics = tree.findall("devices/graphics")
    if len(graphics) != 1 or graphics[0].get("type") != "vnc" or display_host(graphics[0]) != "127.0.0.1":
        return None
    channel = clipboard_channel(tree)
    if channel is None:
        return False
    target = channel.find("target")
    if (channel.get("type") != "qemu-vdagent" or target is None or target.get("type") != "virtio" or
            target.get("name", "com.redhat.spice.0") != "com.redhat.spice.0"):
        return None
    return channel.find("source/clipboard[@copypaste='yes']") is not None


def guest_channel(tree):
    channels = [ch for ch in tree.findall("devices/channel") if
                ch.find("target[@name='" + AGENT_PORT + "']") is not None]
    if not channels:
        return "missing"
    if len(channels) != 1 or channels[0].get("type") != "unix" or channels[0].find("target").get("type") != "virtio":
        return "conflict"
    return "ready"


def guest_agent_connected(live):
    return guest_channel(live) == "ready" and any(
        t.get("name") == AGENT_PORT and t.get("state") == "connected"
        for t in live.findall("devices/channel/target"))


def agent_info(d):
    # Query only the selected machine. A connected port alone does not
    # imply a working service or permission to run a particular RPC.
    require(state(d) == "running" and guest_agent_connected(ET.fromstring(d.XMLDesc(0))), "VM_AGENT_OFFLINE")
    try:
        import libvirt_qemu
        reply = libvirt_qemu.qemuAgentCommand(d, '{"execute":"guest-info"}', 5, 0)
        info = json.loads(reply)["return"]
        allowed = {"guest-get-osinfo", "guest-network-get-interfaces", "guest-fstrim",
                   "guest-exec", "guest-exec-status"}
        commands = {item["name"] for item in info["supported_commands"]
                    if item.get("enabled") is True and item["name"] in allowed}
        version = info["version"]
        require(isinstance(version, str) and version.isprintable() and 0 < len(version) <= 96, "VM_AGENT_PROBE")
        return dict(version=version, commands=sorted(commands))
    except (ImportError, TypeError, KeyError, ValueError, AttributeError, lv.libvirtError):
        raise ValueError("VM_AGENT_PROBE")


def guest_firmware(tree):
    if tree.find("os[@firmware='efi']") is not None or tree.find("os/loader[@type='pflash']") is not None:
        return "UEFI"
    if tree.find("os[@firmware='bios']") is not None or (
            tree.find("os/type[@arch='x86_64']") is not None and tree.find("os/loader") is None):
        return "BIOS"
    return None


def adapter_rows(tree):
    result = []
    for nic in tree.findall("devices/interface"):
        src, model, mac = nic.find("source"), nic.find("model"), nic.find("mac")
        name = None if src is None else src.get("network") or src.get("bridge") or src.get("dev")
        result.append(dict(name=name or nic.get("type") or "—", model=model.get("type") if model is not None else None,
                           mac=mac.get("address") if mac is not None else None))
    return result


def machines(conn):
    mask = (lv.VIR_DOMAIN_STATS_STATE | lv.VIR_DOMAIN_STATS_CPU_TOTAL | lv.VIR_DOMAIN_STATS_BALLOON |
            lv.VIR_DOMAIN_STATS_BLOCK | lv.VIR_DOMAIN_STATS_INTERFACE)
    try:
        stats = {d.UUIDString(): s for d, s in conn.getAllDomainStats(mask, 0)}
    except lv.libvirtError:
        stats = {}
    result = []
    for d in conn.listAllDomains(0):
        try:
            definition = config(d)
            tree = ET.fromstring(definition)
            active = bool(d.isActive())
            live = ET.fromstring(d.XMLDesc(0)) if active else tree
            status, uid = state(d), d.UUIDString()
            info = d.info()
            s = stats.get(uid, {})

            def counter(prefix, keys):
                values = [val for key, val in s.items() if key.startswith(prefix + ".") and
                          key.endswith(keys) and isinstance(val, int) and val >= 0]
                return sum(values) if values else None

            disks = []
            for disk in tree.findall("devices/disk"):
                target, src = disk.find("target"), disk.find("source")
                if target is not None:
                    driver = disk.find("driver")
                    discard = None
                    if (disk.get("type") == "file" and disk.get("device") == "disk" and driver is not None
                            and driver.get("type") in ("raw", "qcow2") and disk.find("readonly") is None
                            and disk.find("shareable") is None):
                        discard = driver.get("discard") == "unmap"
                    disks.append(dict(device=target.get("dev", ""), kind=disk.get("device", ""),
                                      discard=discard,
                                      path=src.get("file", src.get("dev", "")) if src is not None else ""))
            interfaces = [s.get("network") or s.get("bridge") or s.get("dev") or "—"
                          for s in tree.findall("devices/interface/source")]
            login = tree.find("metadata/" + SSH_METADATA)
            result.append(dict(id=uid, name=d.name(), state=status, active=active,
                               firmware=guest_firmware(tree), adapters=adapter_rows(tree),
                               shares=share_rows(tree, live if active else None),
                               usbReady=usb_controller(live), usbSaved=len(usb_rules(tree)),
                               usbAssigned=bool(usb_hosts(tree) or usb_hosts(live)),
                               pciAssigned=bool(pci_nodes(tree) or pci_nodes(live)),
                               pciManaged=bool(pci_assignments(tree)), pciGuest=tree.get("type") == PCI_VIRT,
                               guestAgent=active and guest_agent_connected(live),
                               agentChannel=guest_channel(live), agentConfig=guest_channel(tree),
                               windowsHint=tree.find("clock[@offset='localtime']") is not None,
                               sshUser=login.get("user") if login is not None else None,
                               persistent=bool(d.isPersistent()), boot=d.ID(),
                               stamp=domain_stamp(d, definition, status),
                               auto=bool(d.isPersistent() and d.autostart()), cpu=info[3],
                               memory=info[2] // 1024, rss=s.get("balloon.rss"),
                               cpuTime=s.get("cpu.time", info[4]) if active else None,
                               disk=counter("block", (".rd.bytes", ".wr.bytes")),
                               net=counter("net", (".rx.bytes", ".tx.bytes")), disks=disks,
                               readBytes=counter("block", ".rd.bytes"), writeBytes=counter("block", ".wr.bytes"),
                               readOps=counter("block", ".rd.reqs"), writeOps=counter("block", ".wr.reqs"),
                               rxBytes=counter("net", ".rx.bytes"), txBytes=counter("net", ".tx.bytes"),
                               networks=interfaces, serial=live.find("devices/console") is not None,
                               videoModel=changeable_video(tree), display=display_info(live) if active else None,
                               vncClipboard=clipboard_state(live)))
        except lv.libvirtError as e:
            if e.get_error_code() != lv.VIR_ERR_NO_DOMAIN:
                raise
    return sorted(result, key=lambda x: x["name"].casefold())


def addresses(d, for_ssh=False):
    macs = set()
    if for_ssh:
        tree = ET.fromstring(d.XMLDesc(0))
        macs = {m.get("address", "").lower() for m in tree.findall("devices/interface/mac")}
    for src in (lv.VIR_DOMAIN_INTERFACE_ADDRESSES_SRC_LEASE,
                lv.VIR_DOMAIN_INTERFACE_ADDRESSES_SRC_AGENT,
                lv.VIR_DOMAIN_INTERFACE_ADDRESSES_SRC_ARP):
        try:
            interfaces = d.interfaceAddresses(src, 0)
        except lv.libvirtError:
            continue
        values = set()
        for row in interfaces.values():
            # A guest agent may report private Docker and VPN adapters too.
            if macs and row.get("hwaddr") and row["hwaddr"].lower() not in macs:
                continue
            for entry in row.get("addrs") or []:
                try:
                    ip = ipaddress.ip_address(entry.get("addr"))
                except ValueError:
                    continue
                if ip.is_loopback or ip.is_unspecified or ip.is_multicast:
                    continue
                if for_ssh and (ip.is_link_local or "%" in str(ip) or
                                (ip.version == 6 and ip.ipv4_mapped) or
                                (ip.version == 4 and (int(ip) >> 24 == 0 or ip.is_reserved))):
                    continue
                values.add(ip)
        if values:
            return [str(ip) for ip in sorted(values, key=lambda a: (a.version, int(a)))]
    return []


def ssh_info(conn, r):
    # A terminal tab can outlive an entire boot and DHCP lease. Resolve the
    # guest again even when a manual address is selected.
    d = conn.lookupByUUIDString(identifier(r["id"]))
    require(d.name() == r["name"], "VM_KVM_CHANGED")
    if "stamp" in r:
        current(conn, r)
    boot = d.ID()
    require(state(d) == "running", "VM_SSH_STOPPED")
    result = addresses(d, for_ssh=True) if r["detect"] else []
    require(d.ID() == boot and state(d) == "running", "VM_KVM_CHANGED")
    return result


def qemu_uptime(d):
    # This is the lifetime of the VM process, not the guest kernel.
    try:
        if not re.fullmatch(r"[a-zA-Z0-9._-]+", d.name()):
            return None
        pid = int((Path("/run/libvirt/qemu") / (d.name() + ".pid")).read_text())
        proc = Path("/proc") / str(pid)
        args = (proc / "cmdline").read_bytes().split(b"\0")
        if args[args.index(b"-uuid") + 1] != d.UUIDString().encode():
            return None
        start = int((proc / "stat").read_text().rsplit(")", 1)[1].split()[19])
        return max(0, float(Path("/proc/uptime").read_text().split()[0]) - start / os.sysconf("SC_CLK_TCK"))
    except (OSError, ValueError, IndexError):
        return None


def guest_info(d):
    os_name = None
    try:
        info = d.guestInfo(lv.VIR_DOMAIN_GUEST_INFO_OS, 0)
        os_name = info.get("os.pretty-name") or info.get("os.name")
    except (lv.libvirtError, AttributeError):
        pass
    return dict(addresses=addresses(d), os=os_name[:160] if os_name else None, uptime=qemu_uptime(d))


def screen_png(raw):
    # QEMU can return a P6 pixmap. Reduce it to a small PNG before SSH.
    if raw.startswith(b"\x89PNG\r\n\x1a\n"):
        require(len(raw) <= 6 * 1024**2, "VM_KVM_SCREEN")
        return raw
    header = re.match(rb"P6\s+(\d{1,5})\s+(\d{1,5})\s+255\s", raw)
    require(header, "VM_KVM_SCREEN")
    width, height = map(int, header.groups())
    pixels = memoryview(raw)[header.end():]
    require(width > 0 and height > 0 and len(pixels) == width*height*3, "VM_KVM_SCREEN")
    scale = max(1, width/400, height/240)
    w, h = max(1, int(width/scale)), max(1, int(height/scale))
    data = bytearray()
    for y in range(h):
        data.append(0)
        row = int(y*scale)*width
        for x in range(w):
            i = (row+int(x*scale))*3
            data.extend(pixels[i:i+3])

    def chunk(tag, b):
        return struct.pack(">I", len(b)) + tag + b + struct.pack(">I", zlib.crc32(tag+b))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">2I5B", w, h, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(data)) + chunk(b"IEND", b""))


def screen(conn, d):
    stream = conn.newStream(0)
    try:
        d.screenshot(stream, 0, 0)
        raw = bytearray()
        while chunk := stream.recv(65536):
            raw.extend(chunk)
            require(len(raw) <= 32*1024**2, "VM_KVM_SCREEN")
        stream.finish()
    except (lv.libvirtError, ValueError):
        with contextlib.suppress(lv.libvirtError):
            stream.abort()
        raise ValueError("VM_KVM_SCREEN") from None
    return base64.b64encode(screen_png(raw)).decode("ascii")


def snapshots(d):
    result = []
    for snap in d.listAllSnapshots(0):
        raw = snap.getXMLDesc(0)
        tree = ET.fromstring(raw)
        internal = (tree.findtext("state") == "shutoff" and
                    all(item.get("snapshot") in ("internal", "no") for item in tree.findall("disks/disk")))
        result.append(dict(id=snap.getName(), stamp=digest(raw), date=int(tree.findtext("creationTime", "0")),
                           current=bool(snap.isCurrent(0)), internal=internal))
    return sorted(result, key=lambda item: -item["date"])


def snapshot_change(conn, d, tree, r):
    check_disks(tree, qcow=True)
    if r["op"] == "snapshot":
        root = ET.Element("domainsnapshot")
        ET.SubElement(root, "name").text = name(r["name"])
        require(not any(s.getName() == r["name"] for s in d.listAllSnapshots(0)), "VM_KVM_EXISTS")
        d.snapshotCreateXML(xml(root), lv.VIR_DOMAIN_SNAPSHOT_CREATE_ATOMIC)
        return
    row = next((s for s in snapshots(d) if s["id"] == r["name"]), None)
    require(row and row["internal"] and row["stamp"] == r["token"], "VM_KVM_CHANGED")
    snap = d.snapshotLookupByName(r["name"], 0)
    if r["op"] == "revert":
        saved = ET.fromstring(snap.getXMLDesc(0)).find("domain")
        require(saved is not None and disk_paths(saved) == disk_paths(tree), "VM_KVM_CHANGED")
        require(share_rows(saved) == share_rows(tree), "VM_SHARE_SNAPSHOT")
        require(not pci_nodes(saved) and not pci_nodes(tree), "VM_PCI_SNAPSHOT")
        require(usb_rules(saved) == usb_rules(tree) and
                list(map(xml, usb_hosts(saved))) == list(map(xml, usb_hosts(tree))), "VM_USB_SNAPSHOT")
        validate_shared_paths(conn, tree)
        d.revertToSnapshot(snap, 0)
    else:
        snap.delete(0)
