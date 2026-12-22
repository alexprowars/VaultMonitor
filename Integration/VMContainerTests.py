"""Real QEMU smoke test, only inside the disposable container in vm.sh."""
import os
import gzip
import socket
import struct
import sqlite3
import platform
import runpy
from unittest.mock import patch
from pathlib import Path

if os.environ.get("VM_DISPOSABLE_QEMU") != "1" or not Path("/.dockerenv").exists():
    raise SystemExit("Run via bash Integration/vm.sh")

root = Path(__file__).resolve().parents[1] / "VaultMonitor/Features/VM/Scripts"
source = b"\n".join((root / (script + ".py")).read_bytes()
                    for script in ("VMCore", "VMStorage", "VMTuning", "VMDomains", "VMBackups", "VMTemplates", "VMDisk", "VMShares", "VMUSB", "VMPCI", "VMTool"))
worker = dict(__name__="worker", source=source)
exec(compile(source, "VMTool", "exec"), worker)
globals().update({k: v for k, v in worker.items() if not k.startswith("_")})
os.umask(0o077)
conn = lv.open(URI)
reader, writable = connected(False)
assert writable and not machines(conn)
mount = next(m for m in mounts() if m["id"] == "/")
Path("/srv").mkdir(exist_ok=True)
parent = "/srv/Виртуальные машины"
folder_result = dispatch(conn, dict(op="newFolder", poolPath=parent, mount="/", mountDevice=mount["device"]), True)
assert folder_result == {"path": parent} and Path(parent).is_dir()
directory = parent + "/Linux"
new_pool = dispatch(conn, dict(op="newPool", name="custom", poolPath=directory,
                              mount="/", mountDevice=mount["device"]), True)
pool = pool_row(conn.storagePoolLookupByUUIDString(new_pool["pool"]))
assert pool["usable"] and pool["auto"] and pool["path"] == directory
print("Custom libvirt pool passed")
runpy.run_path("Integration/VMImportTests.py")["check_import"](root, pool)
runpy.run_path("Integration/ISOTests.py")["check_iso_download"](root, pool)
label = "vaultmonitor-test"
disk = Path(directory) / (label + ".qcow2")
create_disk(disk, 1)
request = dict(name=label, cpu=1, memory=512, windows=False, efi=False, graphics="vnc")
definition = domain_xml(request, [(disk, "vda", "virtio")], None)
# The CI host can be ARM64. Only this fixture substitutes TCG for KVM.
definition = definition.replace('type="kvm"', 'type="qemu"').replace("host-passthrough", "maximum")
definition = definition.replace('type="vnc"', 'type="vnc" passwd="testpass"')
domain = conn.defineXML(definition)


def action(op, **kwargs):
    guest = machines(reader)[0]
    assert guest["id"] == domain.UUIDString()
    result = dispatch(reader if op == "checkShare" else conn,
                      dict(op=op, id=guest["id"], stamp=guest["stamp"], **kwargs), True)
    print(op, "passed")
    return result


# Opt in an existing VM with no guest channel or optical drive. Secure
# redefinitions must preserve the password and existing serial devices.
tree = ET.fromstring(domain.XMLDesc(lv.VIR_DOMAIN_XML_INACTIVE | lv.VIR_DOMAIN_XML_SECURE))
devices = tree.find("devices")
devices.remove(devices.find("channel"))
devices.remove(devices.find("disk[@device='cdrom']"))
domain = conn.defineXML(xml(tree))
assert machines(reader)[0]["agentConfig"] == "missing"
action("addAgentChannel")
assert machines(reader)[0]["agentChannel"] == "ready"
try:
    action("addAgentChannel")
    raise AssertionError("duplicate agent channel")
except ValueError as exc:
    assert str(exc) == "VM_KVM_CHANGED"
image = Path(directory) / "virtio-win.iso"
image.write_bytes(bytes(4096))
iso = dict(image=str(image), sourcePool=pool["id"], imageStamp=file_token(image))
action("agentISO", device="", **iso)
cd, = (item for item in machines(reader)[0]["disks"] if item["kind"] == "cdrom")
assert cd["path"] == str(image)
action("media", device=cd["device"], image="")
action("agentISO", device=cd["device"], **iso)
assert "testpass" in domain.XMLDesc(lv.VIR_DOMAIN_XML_INACTIVE | lv.VIR_DOMAIN_XML_SECURE)
action("media", device=cd["device"], image="")
image.unlink()
domain = conn.defineXML(definition)
print("Guest Agent channel, VirtIO media and protected XML passed")

assert machines(reader)[0]["videoModel"] == "vga"
action("video", virtioVideo=True)
assert machines(reader)[0]["videoModel"] == "virtio"
assert "testpass" in domain.XMLDesc(lv.VIR_DOMAIN_XML_INACTIVE | lv.VIR_DOMAIN_XML_SECURE)
action("start")
assert action("display")["kind"] == "vnc"
assert ET.fromstring(domain.XMLDesc(0)).find("devices/video/model").get("type") == "virtio"
try:
    action("video", virtioVideo=False)
    raise AssertionError("live video adapter switch")
except ValueError as exc:
    assert str(exc) == "VM_KVM_OFFLINE"
action("forceOff")
action("video", virtioVideo=False)
assert machines(reader)[0]["videoModel"] == "vga"
assert "testpass" in domain.XMLDesc(lv.VIR_DOMAIN_XML_INACTIVE | lv.VIR_DOMAIN_XML_SECURE)
print("VGA to VirtIO-GPU boot with VNC, protected XML and VGA rollback passed")


def inspect_resources():
    guest = machines(reader)[0]
    return inventory(conn, dict(guest, section="resources"), True)["resourceInfo"]


def tune(cpu, memory, **settings):
    report = inspect_resources()
    action("edit", cpu=cpu, memory=memory, tuning=dict(report["tuning"], **settings),
           resourceStamp=report["host"]["stamp"])


tune(2, 1024)
assert domain.info()[3] == 2
resources_before = inspect_resources()
host = resources_before["host"]
disk_limit = dict(read=50, write=16, readIOPS=3000, writeIOPS=1100)
options = dict(disks=[disk_limit])
if host["cores"]:
    options["pins"] = [host["cores"][0]["threads"]]
if "cpu" in host["controllers"]:
    options.update(shares=200, percent=150)
if "io" in host["controllers"]:
    options["weight"] = 300
if "memory" in host["controllers"]:
    options["softMiB"] = 768
tune(2, 1024, **options)
checked = inspect_resources()
assert all(checked["tuning"][k] == v for k, v in options.items()), checked["tuning"]
assert domain.XMLDesc(lv.VIR_DOMAIN_XML_INACTIVE | lv.VIR_DOMAIN_XML_SECURE).find("testpass") >= 0
tune(2, 1024, **resources_before["tuning"])
assert inspect_resources()["tuning"] == resources_before["tuning"]
print("Read, apply and reset on real QEMU definition", sorted(options))
assert inventory(reader, {}, True)["supportsClipboard"]
assert machines(reader)[0]["vncClipboard"] is False
for enabled in (True, False, True):
    action("clipboard", vncClipboard=enabled)
    assert machines(reader)[0]["vncClipboard"] is enabled
    assert (clipboard_channel(ET.fromstring(config(domain))) is not None) is enabled
private = ET.fromstring(domain.XMLDesc(lv.VIR_DOMAIN_XML_INACTIVE | lv.VIR_DOMAIN_XML_SECURE))
assert private.find("devices/graphics").get("passwd") == "testpass"
assert len(private.findall("devices/channel[@type='qemu-vdagent']")) == 1
assert private.find("devices/channel/target[@name='org.qemu.guest_agent.0']") is not None
assert "testpass" not in json.dumps(machines(reader))
action("snapshot", name="first")
action("start")
assert not inspect_resources()["editable"]
try:
    tune(1, 512)
    raise AssertionError("Running guest was edited")
except ValueError as error:
    assert str(error) == "VM_KVM_OFFLINE"
storage = dict(pool=pool["id"], poolPath=directory, poolStamp=pool["stamp"])
try:
    action("captureTemplate", name="Busy", **storage)
    raise AssertionError("A running domain was captured")
except ValueError as error:
    assert str(error) == "VM_KVM_OFFLINE"
assert action("display")["kind"] == "vnc"
assert hasattr(domain, "guestInfo")
info = action("guestInfo")
assert isinstance(dispatch(reader, dict(op="sshInfo", id=domain.UUIDString(), name=label, detect=True), False), list)
assert isinstance(info["addresses"], list) and info["uptime"] is not None, info
assert base64.b64decode(action("screen")).startswith(b"\x89PNG")


def check_metrics():
    arch = {"aarch64": "arm64", "x86_64": "amd64"}[platform.machine()]
    binary = Path("/tmp/agent")
    binary.write_bytes(gzip.decompress(Path(".build/agent/payload/vaultmonitor-agent-" + arch + ".gz").read_bytes()))
    binary.chmod(0o755)
    work = Path("/tmp/vm-agent-test")
    work.mkdir(mode=0o700)
    os.chown(work, 65534, 65534)
    cfg = Path("/tmp/test-config")
    cfg.write_text(json.dumps(dict(format="vaultmonitor-agent-v1", sampleSeconds=1, flushSeconds=60, retentionDays=7)))
    cfg.chmod(0o644)
    process = subprocess.Popen([str(binary), "-config", str(cfg)], env=dict(os.environ,
        STATE_DIRECTORY=str(work), RUNTIME_DIRECTORY=str(work)), user=65534, group=65534, extra_groups=[])
    try:
        time.sleep(4)
        health = json.loads((work / "status.json").read_bytes())
        if health["vmStatus"] != "ready":
            subprocess.run(["ls", "-ld", "/run/libvirt", "/run/libvirt/libvirt-sock-ro"])
            probe = Path("Agent/guests.py").read_text().split('if __name__')[0]
            subprocess.run(["/usr/bin/python3", "-I", "-B", "-c", probe + '\nprint(collect(lv.openReadOnly("qemu:///system")))'],
                           user=65534, group=65534, extra_groups=[])
        assert health["vmStatus"] == "ready" and health["vmCount"] == 1, health
        with socket.socket(socket.AF_UNIX) as sock:
            sock.connect(str(work / "history.sock"))
            sock.sendall(json.dumps({"series":domain.UUIDString(), "hours":1}).encode()+b"\n")
            value = json.load(sock.makefile("rb"))["points"][-1]["values"]
            assert value[0] is not None and value[1] > 0 and value[3] is not None, value
    finally:
        process.terminate()
        assert process.wait(timeout=10) == 0
    with sqlite3.connect(str(work / "metrics.db")) as db:
        assert db.execute("SELECT COUNT(*) FROM metrics WHERE series=?", (domain.UUIDString(),)).fetchone()[0] > 0
    print("Agent VM metrics passed")


check_metrics()
assert machines(reader)[0]["vncClipboard"]
loader = 'import sys; source=sys.stdin.buffer.read(int(sys.argv[2])); exec(compile(source,sys.argv[1],"exec"))'
result = subprocess.run([sys.executable, "-I", "-c", loader, "VMTool", str(len(source))],
                        input=source + b'{"op":"inventory","section":"machines"}', stdout=subprocess.PIPE, check=True)
assert json.loads(result.stdout)["machines"][0]["state"] == "running"
action("pause")
action("resume")
action("backup", mount="/", mountDevice=mount["device"])
copies = backups([mount])
assert len(copies) == 1 and copies[0]["name"] == label
action("forceOff")
assert not domain.isActive()
for op in ("revert", "deleteSnapshot"):
    snap = snapshots(domain)[0]
    action(op, name=snap["id"], token=snap["stamp"])
action("captureTemplate", name="Base Debian", **storage)
template, = inventory(reader, dict(section="templates"), True)["templates"]
assert template["driveCount"] == 1 and template["cpu"] == 2
assert "testpass" not in (Path(directory) / TEMPLATE_DIR / template["id"] / "manifest.json").read_text()
reference = {k: template[k] for k in ("id", "stamp", "pool")}
original_id = domain.UUIDString()
action("undefine")
assert disk.exists() and not machines(reader)
def tcg_definition(*args):
    return domain_xml(*args).replace('type="kvm"', 'type="qemu"').replace("host-passthrough", "maximum")
with patch.dict(worker, domain_xml=tcg_definition):
    dispatch(conn, dict(request, **storage, op="create", template=reference, mode="template",
                        tuning=dict(default_tuning(), model="default"), resourceStamp=host_resources(conn)["stamp"],
                        name="from-template", start=True, network=""), True)
created = conn.lookupByName("from-template")
assert created.UUIDString() != original_id and created.isActive()
assert str(Path(directory) / "from-template.qcow2") in config(created)
dispatch(conn, dict(**storage, template=reference, op="deleteTemplate"), True)
assert not list_templates([pool]) and created.isActive() and disk.exists()
created.destroy()
created.undefine()
print("Independent VM deployed and booted after removing the source definition")
# Test the persistent interface settings without needing a host bridge. Remove
# the adapter before booting, then inspect the affinity of the live QEMU vCPU.
fixture = dict(request, name="affinity", tuning=dict(default_tuning(), model="default"))
domain = conn.defineXML(tcg_definition(fixture, [(disk, "vda", "virtio")], "test-unconnected"))
report = inspect_resources()
host = report["host"]
assert host["tc"] and host["cores"]
allowed = sorted(set(host["cores"][0]["threads"]) & os.sched_getaffinity(0))
assert allowed
nic = dict(receive=2048, send=768)
tune(1, 512, pins=[allowed], nics=[nic], disks=[disk_limit])
assert inspect_resources()["tuning"]["nics"] == [nic]
assert inspect_resources()["nics"] == ["test-unconnected"]
tune(1, 512, nics=[])
assert ET.fromstring(config(domain)).find("devices/interface/bandwidth") is None
action("adapter", network="")
action("start")
assert [i for i, enabled in enumerate(domain.vcpuPinInfo(0)[0]) if enabled] == allowed
assert domain.blockIoTune("vda")["read_bytes_sec"] == disk_limit["read"] * 1024**2
domain.destroy()
domain.undefine()
print("Per-interface bandwidth, live CPU pinning and disk throttling passed")
domain = conn.defineXML(definition)
drive = dict(device="vda", image=str(disk))
assert machines(reader)[0]["disks"][0]["discard"]
action("discard", **drive, mode="ignore")
assert not machines(reader)[0]["disks"][0]["discard"]
action("discard", **drive, mode="unmap")
for output, fmt in (("disk.raw", "raw"), ("converted.qcow2", "qcow2")):
    guest = machines(reader)[0]
    selection = dict(storage, **drive, id=guest["id"], stamp=guest["stamp"], op="diskInfo")
    info = dispatch(reader, selection, False)
    assert info["virtual"] == GIB and info["format"] != fmt
    job = dict(selection, op="diskRun", imageStamp=info["stamp"], output=output,
               mode="convert", switchGuest=True, compressed=fmt == "qcow2")
    command = [sys.executable, "-I", "-c", loader, "VMTool", str(len(source))]
    payload = source + json.dumps(job).encode() + b"\n"
    cancelled = subprocess.run(command, input=payload, capture_output=True, timeout=10)
    assert cancelled.returncode and b"VM_DISK_CANCELLED" in cancelled.stderr
    assert not (Path(directory) / output).exists()
    with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as proc:
        proc.stdin.write(payload)
        proc.stdin.flush()
        events = [json.loads(line) for line in proc.stdout]
        assert proc.wait(timeout=10) == 0
    assert {"checking", "writing", "comparing", "publishing", "complete"} <= {e["stage"] for e in events}
    change = events[-1]
    assert change["switched"] and Path(drive["image"]).exists()
    drive["image"] = str(Path(directory) / output)
    assert change["path"] == drive["image"]
    assert check_disks(ET.fromstring(config(domain)))[0][:2] == (Path(drive["image"]), fmt)
    assert "testpass" in domain.XMLDesc(lv.VIR_DOMAIN_XML_INACTIVE | lv.VIR_DOMAIN_XML_SECURE)
    action("start")
    for op, args, expected in (("diskInfo", dict(storage, **drive), "VM_KVM_OFFLINE"),
                               ("trim", {}, "VM_TRIM_AGENT"), ("agentInfo", {}, "VM_AGENT_OFFLINE"),
                               ("addAgentChannel", {}, "VM_KVM_OFFLINE")):
        try:
            action(op, **args)
            raise AssertionError("Unsafe disk operation was accepted")
        except ValueError as e:
            assert str(e) == expected, e
    action("forceOff")
print("Verified QCOW2 → RAW → QCOW2, VM boot, VNC password retention and TRIM checks passed")


def apply_share(spec):
    preview = action("checkShare", **spec)
    action("saveShare", token=preview["token"], **spec)
    return next(row for row in machines(reader)[0]["shares"] if row["tag"] == spec["tag"])


def rejected_share(op, expected, **spec):
    try:
        action(op, **spec)
        raise AssertionError("Unexpected success: " + op)
    except ValueError as e:
        assert str(e) == expected, e


support = inventory(reader, dict(section="shares"), True)["shareSupport"]
assert all(support.values()), support
docs = dict(mount="/", mountDevice=mount["device"], tag="docs", path="/srv/Обмен VM",
            method="virtiofs", readonly=True, ref="")
action("shareFolder", **docs)
marker = Path(docs["path"]) / "marker.txt"
marker.write_text("from-host")
marker.chmod(0o644)
Path("/srv/link").symlink_to(marker.parent)
for bad_path, error in (("/etc", "VM_SHARE_PATH"), (directory, "VM_SHARE_STORAGE"),
                        ("/srv/link", "VM_SHARE_PATH"), ("/srv", "VM_SHARE_PATH")):
    rejected_share("checkShare", error, **dict(docs, path=bad_path))
rejected_share("checkShare", "VM_SHARE_TAG", **dict(docs, tag="../bad"))
preview = action("checkShare", **docs)
rejected_share("saveShare", "VM_KVM_CHANGED", token=preview["token"], **dict(docs, readonly=False))
original = marker.parent.rename("/srv/old-docs")
marker.parent.mkdir()
rejected_share("saveShare", "VM_KVM_CHANGED", token=preview["token"], **docs)
marker.parent.rmdir()
original.rename(marker.parent)
row = apply_share(docs)
assert row["managed"] and row["readonly"] and not row["live"]
assert ET.fromstring(config(domain)).find("memoryBacking/source").get("type") == "memfd"
rejected_share("checkShare", "VM_SHARE_DUPLICATE", **docs)
rejected_share("newPool", "VM_SHARE_STORAGE", name="unsafe", poolPath=str(marker.parent / "images"),
               mount="/", mountDevice=mount["device"])
original = marker.parent.rename("/srv/old-docs")
marker.parent.mkdir()
rejected_share("start", "VM_SHARE_MOUNT")
marker.parent.rmdir()
original.rename(marker.parent)
row = apply_share(dict(docs, ref=row["id"], readonly=False))
assert not row["readonly"]
action("snapshot", name="with-share")
action("detachShare", ref=row["id"])
snap = snapshots(domain)[0]
rejected_share("revert", "VM_SHARE_SNAPSHOT", name=snap["id"], token=snap["stamp"])
action("deleteSnapshot", name=snap["id"], token=snap["stamp"])
assert not machines(reader)[0]["shares"]
assert ET.fromstring(config(domain)).find("memoryBacking") is None
assert marker.read_text() == "from-host"
assert "testpass" in domain.XMLDesc(lv.VIR_DOMAIN_XML_INACTIVE | lv.VIR_DOMAIN_XML_SECURE)
print("VirtioFS definition, read-only mode, path checks, detach and memory restoration passed")
assert machines(reader)[0]["usbReady"]
# Test opting in on a guest which previously had no USB controller.
tree = ET.fromstring(domain.XMLDesc(lv.VIR_DOMAIN_XML_INACTIVE | lv.VIR_DOMAIN_XML_SECURE))
devices = tree.find("devices")
for item in devices.findall("controller[@type='usb']") + devices.findall("input[@bus='usb']"):
    devices.remove(item)
ET.SubElement(devices, "controller", type="usb", model="none")
domain = conn.defineXML(xml(tree))
assert not machines(reader)[0]["usbReady"]
action("enableUSB")
assert machines(reader)[0]["usbReady"]
assert "testpass" in domain.XMLDesc(lv.VIR_DOMAIN_XML_INACTIVE | lv.VIR_DOMAIN_XML_SECURE)
action("snapshot", name="without-usb")
absent = dict(id="a"*32, name="Camera & audio", family="video", code="abcd:0123", port="1-9")
usb_save(domain, {absent["id"]: absent})
assert machines(reader)[0]["usbSaved"] == 1
snap = snapshots(domain)[0]
try:
    action("revert", name=snap["id"], token=snap["stamp"])
    raise AssertionError("Revert dropped USB assignments")
except ValueError as exc:
    assert str(exc) == "VM_USB_SNAPSHOT", exc
action("deleteSnapshot", name=snap["id"], token=snap["stamp"])
with patch.dict(worker, usb_physical=lambda check_key: {}):
    assert action("start") == {"usbSkipped": 1}
    row, = inventory(reader, dict(section="usb"), True)["usb"]
    assert row["saved"] and row["reason"] == "missing"
    action("forgetUSB", ref=row["id"], token=row["token"])
assert machines(reader)[0]["usbSaved"] == 0
action("forceOff")
print("USB controller, metadata, offline snapshot and missing USB startup checks passed")
domain.undefine()
if Path("trim-kernel").is_file():
    # Format a private regular file containing non-zero unused blocks so that
    # reclaiming them has a measurable effect even on a sparse filesystem.
    raw = Path(directory) / "trim.raw"
    with raw.open("xb") as file:
        for _ in range(64):
            file.write(b"\xff" * 1024**2)
    run("mkfs.ext4", "-q", "-E", "nodiscard,lazy_itable_init=0", str(raw))
    volume = Path(directory) / "trim.qcow2"
    copy_disk(raw, "raw", volume)
    tree = ET.fromstring(tcg_definition(dict(request, name="trim", memory=1536, virtioVideo=True),
                                       [(volume, "vda", "virtio")], None))
    boot = tree.find("os")
    ET.SubElement(boot, "kernel").text = "/tmp/trim-kernel"
    ET.SubElement(boot, "initrd").text = "/tmp/trim.cpio"
    ET.SubElement(boot, "cmdline").text = "console=ttyS0 quiet rdinit=/init"
    devices = tree.find("devices")
    devices.remove(devices.find("console"))
    serial = ET.SubElement(devices, "serial", type="file")
    ET.SubElement(serial, "source", path="/tmp/trim-serial.log")
    ET.SubElement(serial, "target", port="0")
    domain = conn.defineXML(xml(tree))
    docs_share = apply_share(dict(docs, method="9p"))
    exchange = dict(docs, path="/srv/exchange", method="9p", tag="exchange", readonly=False)
    action("shareFolder", **exchange)
    exchange_share = apply_share(exchange)
    vfs_docs = dict(docs, path="/srv/vfs-docs", tag="vfs-docs")
    vfs_exchange = dict(exchange, path="/srv/vfs-exchange", method="virtiofs", tag="vfs-exchange")
    for spec in (vfs_docs, vfs_exchange):
        action("shareFolder", **spec)
    shutil.copy(marker, Path(vfs_docs["path"]) / marker.name)
    shares = (docs_share, exchange_share, apply_share(vfs_docs), apply_share(vfs_exchange))
    # Docker's seccomp policy disallows nested mount namespaces. Select
    # virtiofsd's chroot sandbox for this container fixture only.
    tree = ET.fromstring(config(domain))
    for filesystem in tree.findall("devices/filesystem"):
        if filesystem.find("driver[@type='virtiofs']") is not None:
            binary = ET.SubElement(filesystem, "binary", path="/usr/libexec/virtiofsd")
            ET.SubElement(binary, "sandbox", mode="chroot")
    domain = conn.defineXML(xml(tree))
    action("start")
    for _ in range(240):
        if ET.fromstring(domain.XMLDesc(0)).find("devices/channel/target[@state='connected']") is not None:
            break
        serial_output = Path("/tmp/trim-serial.log").read_text(errors="replace")
        if "Kernel panic" in serial_output:
            raise AssertionError(serial_output.split("Kernel panic")[0][-1500:])
        time.sleep(0.5)
    else:
        raise AssertionError(Path("/tmp/trim-serial.log").read_text()[-1024:])
    import libvirt_qemu
    assert machines(reader)[0]["guestAgent"] and all(s["live"] for s in machines(reader)[0]["shares"])
    agent = action("agentInfo")
    assert agent["version"] and {"guest-exec", "guest-exec-status", "guest-fstrim"} <= set(agent["commands"]), agent
    print("Live QEMU Guest Agent", agent)
    rejected_share("detachShare", "VM_KVM_OFFLINE", ref=docs_share["id"])
    for share in (*shares, docs_share):
        action("mountShare", ref=share["id"])

    def guest_command(cmd, args):
        payload = json.dumps(dict(execute=cmd, arguments=args))
        return json.loads(libvirt_qemu.qemuAgentCommand(domain, payload, 10, 0))["return"]

    # Check the real server's ExtendedDesktopSize negotiation and the DRM
    # mode delivered to the driver, without a desktop environment or network.
    with socket.create_connection(("127.0.0.1", action("display")["port"]), timeout=8) as vnc:
        stream = vnc.makefile("rb")

        def read(count):
            data = stream.read(count)
            assert len(data) == count, len(data)
            return data

        def extended_size():
            while True:
                token, count = struct.unpack(">BxH", read(4))
                assert token == 0
                for _ in range(count):
                    x, y, w, h, encoding = struct.unpack(">HHHHi", read(12))
                    if encoding == -308:
                        assert read(4)[0] == 1
                        screen_id = struct.unpack(">I", read(16)[:4])[0]
                        return x, y, w, h, screen_id
                    assert encoding == 0, encoding
                    read(w * h * 4)

        version = read(12)
        assert version == b"RFB 003.008\n"
        vnc.sendall(version)
        assert 1 in read(read(1)[0])
        vnc.sendall(b"\x01")
        assert read(4) == bytes(4)
        vnc.sendall(b"\x01")
        width, height, bits, length = struct.unpack(">HHB15xI", read(24))
        assert bits == 32
        read(length)
        vnc.sendall(struct.pack(">BxHii", 2, 2, -308, 0))
        vnc.sendall(struct.pack(">BBHHHH", 3, 0, 0, 0, width, height))
        reason, status, w, h, screen_id = extended_size()
        assert (reason, status, w, h) == (0, 0, width, height)
        vnc.sendall(struct.pack(">BxHHBxIHHHHI", 251, 1360, 832, 1, screen_id, 0, 0, 1360, 832, 0))
        reply = extended_size()
        assert reply[:2] == (1, 4), reply
        print("QEMU VNC forwarded 1360x832 to VirtIO-GPU", reply)
        # A graphical desktop would probe the connector on hotplug and select
        # its preferred mode. The initramfs has no compositor, so use DRM directly.
        probe = """
        set -ex
        sleep 1
        modetest -M virtio_gpu -c
        cat /sys/class/drm/card*-*/modes
        id=$(cat /sys/class/drm/card*-Virtual-1/connector_id)
        sleep 3 | modetest -M virtio_gpu -s "$id:1360x832"
        """
        pid = guest_command("guest-exec", {"path": "/bin/sh", "capture-output": True, "arg": ["-c", probe]})["pid"]
        for _ in range(50):
            result = guest_command("guest-exec-status", {"pid": pid})
            if result["exited"]:
                break
            time.sleep(0.2)
        modes = base64.b64decode(result.get("out-data", "")).decode()
        errors = base64.b64decode(result.get("err-data", "")).decode()
        assert result.get("exitcode") == 0 and "1360x832" in modes, (errors, modes[:1200])
        # The DRM console may select an intermediate fallback while probing.
        for _ in range(8):
            applied = extended_size()
            print("QEMU VNC framebuffer", applied)
            if applied[:4] == (0, 0, 1360, 832):
                break
        else:
            raise AssertionError((applied, modes[:1200], errors))
        stream.close()
        print("VirtIO-GPU applied 1360x832 and QEMU reported the new framebuffer")

    verify = """
    set -e
    for method in '' vfs-; do
        test "$(cat /mnt/${method}docs/marker.txt)" = from-host
        if touch /mnt/${method}docs/deny; then exit 13; fi
        echo from-guest > /mnt/${method}exchange/ok
    done
    """
    pid = guest_command("guest-exec", {"path": "/bin/sh", "arg": ["-c", verify]})["pid"]
    for _ in range(50):
        result = guest_command("guest-exec-status", {"pid": pid})
        if result["exited"]:
            break
        time.sleep(0.2)
    assert result.get("exitcode") == 0, result
    for spec in (docs, vfs_docs):
        assert not (Path(spec["path"]) / "deny").exists()
    for spec in (exchange, vfs_exchange):
        assert (Path(spec["path"]) / "ok").read_text().strip() == "from-guest"
    for share in shares:
        action("unmountShare", ref=share["id"])
    rejected_share("unmountShare", "VM_SHARE_NOT_MOUNTED", ref=docs_share["id"])
    print("VirtioFS and 9p file exchange, read-only and guest agent mount/unmount passed")
    before = volume.stat().st_blocks * 512
    action("trim")
    after = volume.stat().st_blocks * 512
    assert before - after > 32 * 1024**2, (before, after)
    print("Live TRIM reclaimed", before - after, "bytes on ext4 with QEMU Guest Agent")
    action("forceOff")
    domain.undefine()
print("QEMU and libvirt passed")
