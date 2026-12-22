"""Run only on the emulated, isolated hypervisor in Integration/usb.sh."""
from pathlib import Path
from unittest.mock import patch
import libvirt_qemu

if "vaultmonitor.pci=1" not in Path("/proc/cmdline").read_text().split():
    raise SystemExit("Run VM_TEST_PCI=1 bash Integration/usb.sh")

root = Path("VaultMonitor/Features/VM/Scripts")
scripts = ("VMCore", "VMStorage", "VMTuning", "VMDomains", "VMBackups", "VMTemplates", "VMDisk", "VMShares",
           "VMUSB", "VMPCI", "VMTool")
source = b"\n".join((root / (script + ".py")).read_bytes() for script in scripts)
worker = dict(__name__="worker", source=source)
exec(compile(source, "VMTool", "exec"), worker)
# Only this isolated test uses TCG. The host PCI devices and guest VFIO
# backend are real Linux/libvirt APIs operating on a virtual IOMMU.
worker["PCI_VIRT"] = "qemu"
globals().update({k: v for k, v in worker.items() if not k.startswith("_")})
conn = lv.open(URI)
reader = lv.openReadOnly(URI)
assert not conn.listAllDomains(0)
assert pci_status(conn) == "load", pci_status(conn)
dispatch(conn, dict(op="loadVFIO"), True)
print("Loaded VFIO on the isolated test host")


def create_guest(label):
    request = dict(name=label, cpu=1, memory=256, efi=False, windows=False, graphics="vnc")
    payload = domain_xml(request, [], None)
    payload = payload.replace('type="kvm"', 'type="qemu"').replace("host-passthrough", "maximum")
    return conn.defineXML(payload.replace('type="vnc"', 'type="vnc" passwd="testpass"'))


def action(op, group=None, target=None):
    target = target or guest
    vm = next(v for v in machines(reader) if v["id"] == target.UUIDString())
    req = dict(op=op, id=vm["id"], stamp=vm["stamp"])
    if group:
        req.update(ref=group["id"], token=group["token"])
    result = dispatch(conn, req, True)
    print(op, "passed")
    return result


def rejected(op, group, expected, target=None):
    try:
        action(op, group, target)
        raise AssertionError("Unexpected success " + op)
    except ValueError as exc:
        assert str(exc) == expected, exc


def devices():
    return inventory(conn, dict(section="pci"), True)["pci"]


guest, second = create_guest("pci-probe"), create_guest("other")
info = devices()
print("PCI status", repr(info["status"]))
for row in info["groups"]:
    print("Group", row["number"], row["reason"], [(m["slot"], m["code"], m["driver"]) for m in row["members"]])
assert not info["status"]
nic, = [g for g in info["groups"] if any(m["kind"] == "network" for m in g["members"])]
gpu, = [g for g in info["groups"] if any(m["kind"] == "gpu" for m in g["members"])]
assert len(gpu["members"]) == 2 and not gpu["reason"] and not nic["reason"]
assert any(g["reason"] in ("storage", "usb") and any(m["kind"] == "usb" for m in g["members"])
           for g in info["groups"])
iface, = [p for p in Path("/sys/class/net").iterdir() if p.name != "lo"]
run("ip", "link", "set", iface.name, "up")
rejected("attachPCI", nic, "VM_PCI_CHANGED")
run("ip", "link", "set", iface.name, "down")
action("attachPCI", nic)
action("attachPCI", gpu)
rejected("auto", None, "VM_PCI_AUTO")
rejected("snapshot", None, "VM_PCI_SNAPSHOT")
assigned = [g for g in devices()["groups"] if g["managed"]]
assert len(assigned) == 2
rejected("attachPCI", assigned[0], "VM_PCI_BUSY", second)
tree = ET.fromstring(config(guest))
assert len(pci_nodes(tree)) == 3 and tree.find("devices/graphics[@type='vnc']") is not None
assert "testpass" in guest.XMLDesc(lv.VIR_DOMAIN_XML_INACTIVE | lv.VIR_DOMAIN_XML_SECURE)
run("ip", "link", "set", iface.name, "up")
rejected("start", None, "VM_PCI_BUSY")
run("ip", "link", "set", iface.name, "down")
action("start")
assert guest.isActive()
rejected("detachPCI", gpu, "VM_KVM_OFFLINE")
rejected("migrate", None, "VM_PCI_MIGRATE")
for dev in pci_nodes(tree):
    assert (PCI_BUS / "devices" / pci_slot(dev) / "driver").resolve().name == "vfio-pci"


# The emulated firmware need not have numbered downstream PCI buses yet.
# Inspect QEMU's instantiated devices and the host address on each one.
def monitor(command, **args):
    payload = json.dumps(dict(execute=command, arguments=args))
    return json.loads(libvirt_qemu.qemuMonitorCommand(guest, payload, 0))["return"]


peripherals = {entry["name"]: entry["type"] for entry in monitor("qom-list", path="/machine/peripheral")}
for dev in pci_nodes(tree):
    alias = dev.find("alias").get("name")
    assert peripherals[alias] == "child<vfio-pci>", peripherals[alias]
    slot = monitor("qom-get", path="/machine/peripheral/" + alias, property="host")
    assert slot == pci_slot(dev), slot
print("QEMU confirmed the GPU, audio function and Ethernet device inside the guest")
action("forceOff")
assert (PCI_BUS / "devices" / nic["members"][0]["slot"] / "driver").resolve().name == "e1000e"
with patch.dict(worker, pci_groups=lambda: []):
    unavailable = devices()["groups"]
    assert len(unavailable) == 2 and all(r["managed"] and r["reason"] == "changed" for r in unavailable)
    rejected("start", None, "VM_PCI_BUSY")
    action("detachPCI", gpu)
action("detachPCI", nic)
assert not pci_nodes(ET.fromstring(config(guest)))
guest.undefine()
second.undefine()
print("PCI CHECKS PASSED")
