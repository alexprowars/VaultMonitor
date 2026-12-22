"""Exercise the actual libvirt USB hostdev implementation inside usb.sh."""
from pathlib import Path
import libvirt_qemu

if "vaultmonitor.usb=1" not in Path("/proc/cmdline").read_text().split():
    raise SystemExit("Only run inside the disposable Debian system in Integration/usb.sh")

root = Path("VaultMonitor/Features/VM/Scripts")
scripts = ("VMCore", "VMStorage", "VMTuning", "VMDomains", "VMBackups", "VMTemplates", "VMDisk", "VMShares", "VMUSB", "VMPCI", "VMTool")
source = b"\n".join((root / (script + ".py")).read_bytes() for script in scripts)
worker = dict(__name__="worker", source=source)
exec(compile(source, "VMTool", "exec"), worker)
globals().update({k: v for k, v in worker.items() if not k.startswith("_")})
conn = lv.open(URI)
reader = lv.openReadOnly(URI)
assert not conn.listAllDomains(0)
os.umask(0o077)


def domain(label):
    request = dict(name=label, cpu=1, memory=256, efi=False, windows=False, graphics="vnc")
    xml_data = domain_xml(request, [], None)
    xml_data = xml_data.replace('type="kvm"', 'type="qemu"').replace("host-passthrough", "maximum")
    return conn.defineXML(xml_data.replace('type="vnc"', 'type="vnc" passwd="testpass"'))


def action(op, usb=None, target=None, **extra):
    target = target or guest
    vm = next(v for v in machines(reader) if v["id"] == target.UUIDString())
    if usb is not None:
        extra.update(ref=usb["id"], token=usb["token"])
    result = dispatch(conn, dict(op=op, id=vm["id"], stamp=vm["stamp"], **extra), True)
    print(op, "passed")
    return result


def rejected(op, usb, expected, target=None):
    try:
        action(op, usb, target)
        raise AssertionError("Unexpected success " + op)
    except ValueError as exc:
        assert str(exc) == expected, exc


def devices():
    return inventory(reader, dict(section="usb"), True)["usb"]


def get(key):
    return next(row for row in devices() if row["id"] == key)


guest = domain("usb-probe")
other = domain("second")
all_devices = devices()
print("Hypervisor USB inventory", all_devices)
tablets = [r for r in all_devices if r["family"] == "input"]
assert len(tablets) == 2 and tablets[0]["id"] != tablets[1]["id"] and tablets[0]["code"] == tablets[1]["code"]
disk, = [r for r in all_devices if r["family"] == "storage"]
assert disk["hasSerial"] and not disk["reason"]
run("mount", "/dev/sda", "/mnt")
assert get(disk["id"])["reason"] == "storage"
rejected("rememberUSB", disk, "VM_USB_STORAGE")
run("umount", "/mnt")
key = tablets[1]["id"]
rejected("rememberUSB", dict(get(key), token="stale"), "VM_USB_CHANGED")
action("rememberUSB", get(key))
assert get(key)["saved"] and not get(key)["live"]
assert "testpass" in guest.XMLDesc(lv.VIR_DOMAIN_XML_INACTIVE | lv.VIR_DOMAIN_XML_SECURE)
rejected("rememberUSB", get(key), "VM_USB_BUSY", other)
assert not action("start")
assert get(key)["live"] and get(key)["saved"] and not get(tablets[0]["id"])["live"]
assert not usb_hosts(ET.fromstring(config(guest)))
rejected("migrate", None, "VM_USB_MIGRATE")
action("forgetUSB", get(key))
assert not get(key)["saved"] and get(key)["live"]
action("detachUSB", get(key))
assert not get(key)["live"]
with Path("/dev/sda").open("rb") as held:
    rejected("attachUSB", get(disk["id"]), "VM_USB_OPEN")
action("attachUSB", get(disk["id"]))
monitor = json.dumps({"execute": "human-monitor-command", "arguments": {"command-line": "info usb"}})
attached = json.loads(libvirt_qemu.qemuMonitorCommand(guest, monitor, 0))["return"]
assert USB_ALIAS + disk["id"] in attached and "QEMU USB HARDDRIVE" in attached, attached
print("QEMU attached USB", attached)
assert get(disk["id"])["live"]
action("detachUSB", get(disk["id"]))
assert not get(disk["id"])["live"]
action("forceOff")
# Simulate a device that is no longer present on this port.
missing = dict(id="a"*32, name="Missing device", family="other", code="abcd:0123", port="1-9")
usb_save(guest, {missing["id"]: missing})
assert get(missing["id"])["reason"] == "missing"
assert action("start") == {"usbSkipped": 1} and guest.isActive()
action("forgetUSB", get(missing["id"]))
action("forceOff")
guest.undefine()
other.undefine()
print("USB CHECKS PASSED")
