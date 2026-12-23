"""Debian 13 with python3-libvirt, qemu-utils, libvirt-clients, cloud-image-utils.
Run with python3 -I Integration/VMTests.py. Only the in-memory libvirt test driver
and a private temporary directory are used. No root or active hypervisor required.
"""
from pathlib import Path
import tempfile
from unittest.mock import patch

if __name__ == "__main__":
    root = Path(__file__).resolve().parents[1] / "VaultMonitor/Features/VM/Scripts"
    scripts = ["VMCore", "VMStorage", "VMTuning", "VMDomains", "VMBackups", "VMTemplates", "VMDisk", "VMShares", "VMUSB", "VMPCI", "VMTool"]
    source = "\n".join((root / (s + ".py")).read_text() for s in scripts).encode()
    worker = dict(__name__="worker", source=source)
    exec(compile(source, "VMTool", "exec"), worker)
    globals().update({k: v for k, v in worker.items() if not k.startswith("_")})


def deny(fn, match=None):
    try:
        fn()
    except (ValueError, KeyError, OSError, lv.libvirtError) as e:
        if match:
            assert match in str(e), e
        return
    raise AssertionError("Invalid request was accepted")


def check_guest_addresses():
    class Guest:
        def XMLDesc(self, flags):
            return "<domain><devices><interface><mac address='52:54:00:11:12:ab'/></interface></devices></domain>"

        def interfaceAddresses(self, src, flags):
            if src == lv.VIR_DOMAIN_INTERFACE_ADDRESSES_SRC_LEASE:
                return {"eth0": {"addrs": [{"addr": "fe80::a"}, {"addr": "0.0.0.0"}, {"addr": "invalid"}]}}
            if src == lv.VIR_DOMAIN_INTERFACE_ADDRESSES_SRC_AGENT:
                return {
                    "docker0": {"hwaddr": "00:12:34:56:78:90", "addrs": [{"addr": "10.0.0.1"}]},
                    "eth0": {"hwaddr": "52:54:00:11:12:AB",
                             "addrs": [{"addr": ip} for ip in ("::1", "127.0.0.1", "169.254.1.1", "ff02::1",
                                                               "fd00::3", "192.168.10.8", "192.168.10.8")]}}
            raise AssertionError("Unexpected ARP fallback")

    assert addresses(Guest(), for_ssh=True) == ["192.168.10.8", "fd00::3"]
    print("SSH address filtering and guest NIC selection passed")


def check_image_tools(conn, base, selection):
    source = base / "Данные.raw"
    payload = b"vault" * 327680 + bytes(8 * 1024**2)
    source.write_bytes(payload)
    source.chmod(0o640)
    req = dict(selection, op="diskInfo", image=str(source), imageStamp=file_token(source))
    info = dispatch(conn, req, False)
    assert info["virtual"] == len(payload) and info["format"] == "raw"
    assert info["suggestion"] == "Данные.qcow2"
    job = dict(req, op="diskRun", mode="compact", output="", switchGuest=False, compressed=False)

    def apply(**kwargs):
        return process_image(conn, dict(job, **kwargs), DiskProgress(False))

    deny(lambda: dispatch(conn, job, False), "PERMISSION")
    deny(lambda: apply(mode="compress"), "INVALID")
    deny(lambda: apply(switchGuest=True), "INVALID")
    with patch.object(shutil, "disk_usage", return_value=shutil.disk_usage(base)._replace(free=0)):
        deny(apply, "SPACE")
    with patch.dict(process_image.__globals__, list_templates=lambda _: [{"image": str(source)}]):
        deny(apply, "TEMPLATE")
    for path in ("../escape.qcow2", "x/y.qcow2", "test.iso", ".qcow2", ".hidden.qcow2", "file.raw"):
        deny(lambda: apply(mode="convert", output=path), "PATH")
    compact = apply()
    assert compact["changed"] and compact["after"] < compact["before"]
    assert source.read_bytes() == payload and source.stat().st_mode & 0o777 == 0o640
    deny(apply, "CHANGED")
    job.update(imageStamp=file_token(source))
    assert not apply()["changed"] and file_token(source) == job["imageStamp"]
    dest = base / info["suggestion"]
    apply(mode="convert", output=dest.name)
    assert dispatch(conn, dict(req, imageStamp=file_token(source)), False)["suggestion"] == "Данные-2.qcow2"
    deny(lambda: apply(mode="convert", output=dest.name), "EXISTS")
    assert file_token(source) == job["imageStamp"]
    job.update(image=str(dest), imageStamp=file_token(dest))

    class Interrupted(DiskProgress):
        def send(self, stage, percent=0):
            if stage == "publishing":
                raise ValueError("INTERRUPTED")

    deny(lambda: process_image(conn, dict(job, mode="compress"), Interrupted()), "INTERRUPTED")
    assert file_token(dest) == job["imageStamp"] and not list(base.glob(".vaultmonitor-disk-*"))
    compressed = apply(mode="compress")
    assert compressed["changed"] and compressed["after"] < compressed["before"]
    assert source.exists()
    run("qemu-img", "compare", "-f", "raw", "-F", "qcow2", str(source), str(dest))
    backing = base / "backing.qcow2"
    run("qemu-img", "create", "-f", "qcow2", "-F", "raw", "-b", str(source), str(backing))
    deny(lambda: apply(image=str(backing), imageStamp=file_token(backing)), "DISK")
    alias = base / "alias.qcow2"
    alias.symlink_to(dest)
    deny(lambda: apply(image=str(alias)), "PATH")
    run("qemu-img", "snapshot", "-c", "keep", str(dest))
    deny(lambda: apply(imageStamp=file_token(dest)), "HISTORY")
    print("RAW compaction, conversion, compression, cancellation and snapshot guards passed")


def check_resources():
    class Host:
        def getCapabilities(self):
            return """<capabilities><host><topology><cells><cell><cpus>
                <cpu id="0" socket_id="0" core_id="0" siblings="0,4"/>
                <cpu id="2" socket_id="1" core_id="0" siblings="2,6"/>
                <cpu id="4" socket_id="0" core_id="0" siblings="0,4"/>
                <cpu id="6" socket_id="1" core_id="0" siblings="2,6"/>
                </cpus></cell></cells></topology></host></capabilities>"""

        def getCPUMap(self, flags):
            return (7, [True, False, True, False, True, False, False], 3)

        def getDomainCapabilities(self, *args):
            return """<domainCapabilities><vcpu max="8"/><cpu>
                <mode name="host-passthrough" supported="yes"/>
                <mode name="host-model" supported="yes"><model>EPYC</model></mode>
                <mode name="custom" supported="yes">
                    <model usable="yes">EPYC</model><model usable="no">Haswell</model>
                    <model usable="yes" deprecated="yes">Obsolete</model>
                </mode></cpu></domainCapabilities>"""

    host = host_resources(Host())
    assert host["models"] == ["host-passthrough", "host-model", "EPYC", "default"]
    assert host["maximum"] == 8 and host["hostModel"] == "EPYC"
    assert [core["threads"] for core in host["cores"]] == [[0, 4], [2]]
    assert cpu_list("0-4,^1,^3") == [0, 2, 4]
    deny(lambda: cpu_list("0-100000000"), "PIN")
    host.update(controllers=["cpu", "io", "memory"], unified=True, tc=True)
    disk = dict(read=48, write=16, readIOPS=3000, writeIOPS=1000)
    nic = dict(receive=3000, send=800)
    tuning = dict(model="EPYC", pins=[[0, 4], [2]], shares=200, percent=150, softMiB=700,
                  weight=300, disks=[disk], nics=[nic])
    r = dict(cpu=2, memory=1024, tuning=tuning, resourceStamp=host["stamp"])
    assert check_tuning(r, host, 1, 1) == tuning
    for edit, message in [(dict(model="Haswell"), "MODEL"), (dict(pins=[[6]]), "PIN"),
                          (dict(pins=[[], [], [0]]), "PIN"), (dict(percent=201), "QUOTA"),
                          (dict(shares=10001), "INVALID"), (dict(weight=99), "INVALID"),
                          (dict(softMiB=1025), "MEMORY"), (dict(disks=[disk, disk]), "CHANGED"),
                          (dict(nics=[dict(nic, send=-1)]), "INVALID")]:
        deny(lambda: check_tuning(dict(r, tuning=dict(tuning, **edit)), host, 1, 1), message)
    deny(lambda: check_tuning(dict(r, resourceStamp="stale"), host, 1, 1), "CHANGED")
    deny(lambda: check_tuning(dict(r, cpu=9), host, 1, 1), "COUNT")
    deny(lambda: check_tuning(r, dict(host, tc=False), 1, 1), "NETWORK")
    deny(lambda: check_tuning(r, dict(host, controllers=[]), 1, 1), "CONTROLLER")
    xml_text = domain_xml(dict(r, name="test-tuning", windows=False, efi=False, graphics="vnc"),
                          [("/tmp/test.qcow2", "vda", "virtio")], "default")
    tree = ET.fromstring(xml_text)
    assert resource_state(tree) == (tuning, set())
    assert tree.findtext("cpu/model") == "EPYC" and tree.find("cpu/model").get("fallback") == "forbid"
    assert tree.findtext("cputune/global_quota") == "150000"
    assert tree.findtext("devices/disk/iotune/read_bytes_sec") == str(48 * 1024**2)
    assert tree.find("devices/interface/bandwidth/inbound").get("average") == "3000"
    assert tree.find("devices/disk[@device='cdrom']/iotune") is None
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "tuned.xml"
        path.write_text(xml_text)
        run("virt-xml-validate", str(path), "domain")
    ET.SubElement(tree.find("cputune"), "emulatorpin", cpuset="0-2")
    apply_tuning(tree, default_tuning(), tuning)
    assert resource_state(tree) == (default_tuning(), set())
    assert tree.find("cputune/emulatorpin").get("cpuset") == "0-2"
    assert tree.find("devices/disk/iotune") is None and tree.find("devices/interface/bandwidth") is None
    ET.SubElement(tree.find("cpu"), "topology", sockets="1", cores="2", threads="1")
    io = ET.SubElement(tree.find("devices/disk"), "iotune")
    ET.SubElement(io, "total_bytes_sec").text = "123456"
    extra = ET.SubElement(tree.find("devices"), "disk", device="disk", type="file")
    before, locked = resource_state(tree)
    assert {"model", "cpu", "disks0"} <= locked
    deny(lambda: check_tuning(r, host, 2, 1, before, locked), "COMPLEX")
    second = dict(before, disks=[dict.fromkeys(disk, 0), disk])
    apply_tuning(tree, check_tuning(dict(r, tuning=second), host, 2, 1, before, locked), before)
    assert io.findtext("total_bytes_sec") == "123456" and disk_limits(extra) == disk
    print("Physical cores, models, priorities, per-device limits, XML validation and reset passed")


def check_share_settings():
    private = ET.fromstring("""<domain><memoryBacking><access mode="private"/></memoryBacking>
        <devices><filesystem><driver type="virtiofs"/></filesystem></devices></domain>""")
    deny(lambda: share_memory(private), "VM_SHARE_MEMORY")
    custom = ET.fromstring("""<domain><memoryBacking><source type="memfd"/><access mode="shared"/></memoryBacking>
        <devices><filesystem type="mount"><driver type="virtiofs"/><source dir="/srv/data"/>
        <target dir="docs"/></filesystem></devices></domain>""")
    share_memory(custom)
    assert not share_rows(custom)[0]["managed"]
    deny(lambda: find_share(custom, share_rows(custom)[0]["id"]), "VM_KVM_CHANGED")
    custom.find("devices").clear()
    share_memory(custom)
    assert custom.find("memoryBacking/access").get("mode") == "shared"
    print("External filesystems and custom memory backing preserved")


def check_usb_devices():
    class OtherVM:
        def UUIDString(self):
            return "external"

        def name(self):
            return "Other"

        def isPersistent(self):
            return True

        def isActive(self):
            return False

        def XMLDesc(self, flags):
            return """<domain><devices><hostdev type="usb"><source><vendor id="0x1a2b"/>
                      <product id="0x00fe"/></source></hostdev></devices></domain>"""

    class Host:
        domains = []

        def listAllDomains(self, flags):
            return self.domains

    host = Host()
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        node = root / "1-3.1"
        interface = node / "1-3.1:1.0"
        net = interface / "net/enx"
        net.mkdir(parents=True)
        blocks = root / "block"
        blocks.mkdir()
        for attr, value in dict(busnum="1", devnum="4", idVendor="1a2b", idProduct="00fe",
                                product="LAN", serial="private-number", bDeviceClass="00").items():
            (node / attr).write_text(value)
        (interface / "bInterfaceClass").write_text("02")
        (net / "flags").write_text("0x1003")
        with patch.dict(worker, USB_SYS=root, USB_BLOCK=blocks), patch.object(Path, "is_char_device", return_value=True):
            active, = usb_inventory(host)
            assert active["reason"] == "network" and "private-number" not in json.dumps(active)
            deny(lambda: usb_available(active, "vm"), "VM_USB_NETWORK")
            (net / "flags").write_text("0x1002")
            first, = usb_inventory(host)
            assert not first["reason"]
            (node / "devnum").write_text("12")
            second, = usb_inventory(host)
            assert first["id"] == second["id"] and first["token"] != second["token"]
            (node / "serial").write_text("new unit")
            changed, = usb_inventory(host)
            assert changed["id"] != second["id"]
            host.domains.append(OtherVM())
            assigned, = usb_inventory(host)
            assert assigned["reason"] == "external" and not assigned["managed"]
            deny(lambda: usb_available(assigned, "vm"), "VM_USB_BUSY")
            (node / "bDeviceClass").write_text("09")
            assert not usb_inventory(host)
    print("USB network, external assignments, re-enumeration and hub checks passed")


def check_pci_devices():
    with tempfile.TemporaryDirectory() as temp:
        node = Path(temp)
        assert pci_blocker(node, "gpu", [], set(), "17") == ""
        assert pci_blocker(node, "bridge", [], set(), "17") == "system"
        assert pci_blocker(node, "gpu", [], None, "17") == "visibility"
        (node / "boot_vga").write_text("1")
        assert pci_blocker(node, "gpu", [], set(), "17") == "boot"
        (node / "boot_vga").write_text("0")
        (node / "enabled").write_text("enabled")
        assert pci_blocker(node, "gpu", [("drm", node)], set(), "17") == "display"
        (node / "enabled").write_text("disabled")
        (node / "uevent").write_text("DEVNAME=dri/renderD128")
        assert pci_blocker(node, "gpu", [("drm", node)], {"/dev/dri/renderD128"}, "17") == "busy"
        assert pci_blocker(node, "gpu", [], {"/dev/vfio/17"}, "17") == "busy"
        assert pci_blocker(node, "usb", [("usb", node)], set(), "17") == "usb"
        assert pci_blocker(node, "storage", [("block", node)], set(), "17") == "storage"
        (node / "flags").write_text("0x1003")
        assert pci_blocker(node, "network", [("net", node)], set(), "17") == "network"
        (node / "flags").write_text("0x1002")
        assert not pci_blocker(node, "network", [("net", node)], set(), "17")
        (node / "sriov_numvfs").write_text("2")
        assert pci_blocker(node, "network", [], set(), "17") == "virtual"

    tree = ET.fromstring("<domain><devices><video/></devices></domain>")
    group = dict(id="1"*24, members=[dict(slot="0000:0b:00.0", driver="vfio-pci"),
                                    dict(slot="0000:0b:00.1", driver="snd_hda_intel")])
    pci_append(tree, group)
    assert [n.get("managed") for n in pci_nodes(tree)] == ["no", "yes"]
    assert [pci_slot(n) for n in pci_nodes(tree)] == [m["slot"] for m in group["members"]]
    assert list(pci_assignments(tree)) == [group["id"]]
    assert tree.find("devices/video") is not None
    deny(lambda: pci_append(tree, dict(group, members=[dict(slot="bad", driver="")])), "VM_PCI_CHANGED")
    print("PCIe boot display, storage, network, isolation and pre-bound VFIO checks passed")


def check():
    lv.registerErrorHandler(lambda *_: None, None)
    check_resources()
    check_share_settings()
    check_usb_devices()
    check_pci_devices()
    conn = lv.open("test:///default")
    assert conn.getType() == "TEST"
    def action(op, **kwargs):
        return dispatch(conn, dict(op=op, **kwargs), True)
    def row(label):
        return next(v for v in machines(conn) if v["name"] == label)
    def target(label):
        item = row(label)
        return dict(id=item["id"], stamp=item["stamp"])
    guest = target("test")
    check_guest_addresses()
    lookup = dict(op="sshInfo", id=guest["id"], detect=False, name="test")
    assert dispatch(conn, lookup, False) == []
    deny(lambda: dispatch(conn, dict(lookup, name="wrong"), False), "CHANGED")
    deny(lambda: dispatch(conn, dict(op="pause", **guest), False), "PERMISSION")
    action("pause", **guest)
    assert row("test")["state"] == "paused"
    deny(lambda: dispatch(conn, lookup, False), "SSH_STOPPED")
    deny(lambda: action("resume", **guest), "CHANGED")
    action("resume", **target("test"))
    assert row("test")["state"] == "running"
    deny(lambda: action("undefine", **target("test")), "OFFLINE")
    deny(lambda: action("clipboard", vncClipboard=True, **target("test")), "OFFLINE")
    for value in ("../escape", "-bad", "", "a; touch file", "a\n", "z"*64):
        deny(lambda: name(value))
    deny(lambda: mount_root(dict(mount="/", mountDevice="other")), "MOUNT")
    for path in ("", "/", "/etc/systemd", "/srv", "/srv/../etc", "/var/lib/libvirtx/bad"):
        deny(lambda: pool_target(Path("/"), path), "PATH")
    assert pool_target(Path("/"), "/var/lib/libvirt/images") == Path("/var/lib/libvirt/images")
    assert pool_target(Path("/"), "/srv/VM") == Path("/srv/VM")
    deny(lambda: action("newNetwork", mode="nat", address="1.1.1.0/24", name="bad", dhcp=True))
    action("newNetwork", mode="nat", address="192.168.150.0/24", name="sandbox", dhcp=True)
    net = next(n for n in inventory(conn, {}, True)["networks"] if n["name"] == "sandbox")
    assert net["active"] and net["auto"] and "192.168.150.2" in net["dhcp"]
    action("netStop", id=net["id"], stamp=net["stamp"])
    deny(lambda: action("netRemove", id=net["id"], stamp=net["stamp"]), "CHANGED")
    assert display_info(ET.fromstring('<domain><devices><graphics type="vnc" port="5900" listen="0.0.0.0"/></devices></domain>')) is None
    with tempfile.TemporaryDirectory() as tmp:
        base = Path(tmp).resolve()
        for path in ("relative", str(base), str(base) + "-other/vm", str(base / ".." / "outside")):
            deny(lambda: pool_target(base, path), "PATH")
        existing = base / "Диски VM"
        existing.mkdir(mode=0o750)
        marker = existing / "keep.txt"
        marker.write_text("unchanged")
        perms = existing.stat().st_mode
        create_pool_directory(base, pool_target(base, str(existing)))
        assert existing.stat().st_mode == perms and marker.read_text() == "unchanged"
        link = base / "shortcut"
        link.symlink_to(existing)
        deny(lambda: create_pool_directory(base, link / "blocked"), "PATH")
        deny(lambda: create_pool_directory(base, marker / "blocked"), "PATH")
        assert not (existing / "blocked").exists()
        image = base / "installer.iso"
        image.write_bytes(b"test")
        pool = conn.storagePoolDefineXML(f'<pool type="dir"><name>vmtest</name><target><path>{base}</path></target></pool>', 0)
        activate(pool)
        original = pool_row
        def sandbox_pool(p):
            x = original(p)
            x["usable"] = x["path"] == str(base)
            return x
        ctx = dispatch.__globals__
        with patch.dict(ctx, pool_row=sandbox_pool, mount_root=lambda r: base, JOB_DIR=base / "jobs"):
            child = existing / "Новая папка"
            deny(lambda: dispatch(conn, dict(op="newFolder", poolPath=str(child)), False), "PERMISSION")
            assert action("newFolder", poolPath=str(child)) == {"path": str(child)}
            assert child.is_dir() and child.stat().st_mode & 0o777 == 0o711
            deny(lambda: action("newFolder", poolPath=str(child)), "EXISTS")
            deny(lambda: action("newFolder", poolPath=str(marker)), "EXISTS")
            for path in (base / "missing" / "leaf", link / "blocked", base / ".." / "outside", base):
                deny(lambda: action("newFolder", poolPath=str(path)), "PATH")
            assert not (base / "missing").exists() and not (existing / "blocked").exists()
            assert existing.stat().st_mode == perms and marker.read_text() == "unchanged"
            custom = existing / "Linux" / "A & B"
            created = action("newPool", name="custom", poolPath=str(custom))
            entry = conn.storagePoolLookupByUUIDString(created["pool"])
            assert pool_row(entry)["path"] == str(custom) and custom.is_dir()
            assert entry.isActive() and entry.autostart()
            deny(lambda: action("newPool", name="duplicate", poolPath=str(custom)), "EXISTS")
            deny(lambda: action("newPool", name="custom", poolPath=str(base / "unused")), "EXISTS")
            assert not (base / "unused").exists()
            pid = pool.UUIDString()
            selection = dict(pool=pid, poolPath=str(base), poolStamp=pool_row(pool)["stamp"])
            check_image_tools(conn, base, selection)
            common = dict(cpu=2, memory=1024, size=1, mode="iso", efi=False, windows=False,
                          tuning=dict(default_tuning(), model="default"), resourceStamp=host_resources(conn)["stamp"],
                          graphics="vnc", start=False, network="", **selection,
                          image=str(image), sourcePool=pid, imageStamp=file_token(image))
            deny(lambda: action("create", name="stale", **dict(common, poolStamp="old")), "MOUNT")
            action("create", name="example", **common)
            disk = base / "example.qcow2"
            assert image_format(disk) == "qcow2"
            assert row("example")["state"] == "off"
            deny(lambda: action("diskInfo", image=str(disk), imageStamp=file_token(disk), **selection), "DISK_BUSY")
            deny(lambda: action("create", name="example", **common), "EXISTS")
            settings_report = resource_report(conn, target("example"))
            action("edit", **target("example"), cpu=3, memory=2048, tuning=settings_report["tuning"],
                   resourceStamp=settings_report["host"]["stamp"])
            assert row("example")["memory"] == 2048
            action("adapter", **target("example"), network=conn.networkLookupByName("default").UUIDString())
            assert row("example")["networks"] == ["default"]
            adapter, = row("example")["adapters"]
            assert adapter["name"] == "default" and adapter["model"] == "virtio"
            action("adapter", **target("example"), network="")
            assert not row("example")["networks"]
            action("auto", **target("example"))
            assert row("example")["auto"]
            action("newDisk", name="extra", size=1, **selection)
            extra = base / "extra.qcow2"
            action("attach", **target("example"), image=str(extra), sourcePool=pid, imageStamp=file_token(extra))
            assert any(item["path"] == str(extra) for item in row("example")["disks"])
            def templates():
                return inventory(conn, dict(section="templates"), True)["templates"]
            def ref(item):
                return {k: item[k] for k in ("id", "pool", "stamp")}
            limits = dict(read=100, write=30, readIOPS=500, writeIOPS=0)
            settings = dict(common, vncClipboard=False, virtioVideo=True, key="should never be saved",
                            tuning=dict(common["tuning"], disks=[limits]))
            deny(lambda: action("newTemplate", name="../bad", **settings), "NAME")
            action("newTemplate", name="Мой Linux", **settings)
            deny(lambda: action("newTemplate", name="мой linux", **settings), "EXISTS")
            preset, = templates()
            catalog = base / TEMPLATE_DIR
            doc = catalog / preset["id"] / "manifest.json"
            assert preset["mode"] == "iso" and preset["image"] == str(image)
            assert preset["virtioVideo"] is True
            assert preset["tuning"]["disks"] == [limits]
            assert not {"start", "key", "uuid", "password"}.intersection(json.loads(doc.read_bytes()))
            action("editTemplate", name="Linux II", **dict(settings, cpu=8, template=ref(preset)))
            deny(lambda: action("deleteTemplate", template=ref(preset), **selection), "CHANGED")
            edited, = templates()
            assert edited["id"] == preset["id"] and edited["cpu"] == 8
            deny(lambda: action("create", name="stale-preset", template=ref(preset), **common), "CHANGED")
            action("create", name="from-preset", **dict(common, cpu=8, template=ref(edited)))
            assert row("from-preset")["cpu"] == 8
            action("deleteTemplate", template=ref(edited), **selection)
            assert image.exists() and not templates()
            action("newTemplate", name="Cloud", **dict(settings, mode="cloud", image="", user="debian", installGuestAgent=True))
            cloud_template, = templates()
            assert cloud_template["installGuestAgent"]
            assert cloud_template["user"] == "debian" and not cloud_template["image"]
            action("deleteTemplate", template=ref(cloud_template), **selection)
            with patch.dict(ctx, copy_disk=lambda *_: require(False, "COPY_FAILED")):
                deny(lambda: action("captureTemplate", name="Interrupted", **target("example"), **selection), "COPY_FAILED")
            assert not list(catalog.iterdir())
            action("captureTemplate", name="Multi disk", **target("example"), **selection)
            full, = templates()
            assert full["driveCount"] == 2 and full["mode"] == "template" and not full["network"]
            assert full["targets"] == ["vda", "vdb"] and not full["tuning"]["nics"]
            template_file = catalog / full["id"] / "0.qcow2"
            original_disk = file_token(template_file)
            action("editTemplate", **dict(settings, name="New name", mode="template", template=ref(full), memory=3072))
            full, = templates()
            assert full["name"] == "New name" and full["memory"] == 3072 and file_token(template_file) == original_disk
            deploy = dict(common, template=ref(full), mode="template", image="", cpu=4, memory=3072)
            deny(lambda: action("create", name="bad-mode", **dict(deploy, windows=True)), "CHANGED")
            action("create", name="multi", **deploy)
            assert row("multi")["cpu"] == 4 and len([d for d in row("multi")["disks"] if d["kind"] == "disk"]) == 2
            assert row("multi")["id"] != row("example")["id"]
            with patch.dict(ctx, pool_row=lambda p: dict(original(p), usable=p.UUIDString() in (pid, entry.UUIDString()))):
                destination = dict(pool=entry.UUIDString(), poolStamp=pool_row(entry)["stamp"], poolPath=str(custom))
                action("create", name="other-pool", **dict(deploy, **destination))
                assert (custom / "other-pool.qcow2").is_file() and (custom / "other-pool-1.qcow2").is_file()
                assert row("other-pool")["id"] != row("multi")["id"]
            (catalog / full["id"] / "extra").write_text("keep")
            deny(lambda: action("deleteTemplate", template=ref(full), **selection), "CHANGED")
            (catalog / full["id"] / "extra").unlink()
            action("deleteTemplate", template=ref(full), **selection)
            assert (base / "multi.qcow2").exists() and (base / "multi-1.qcow2").exists() and disk.exists()
            print("VM presets, independent multi-disk templates and rollback passed")
            deny(lambda: action("removeFile", **selection, image=str(extra),
                                sourcePool=pid, imageStamp=file_token(extra)), "ATTACHED")
            action("detach", **target("example"), device="vdb")
            action("grow", **selection, image=str(extra), sourcePool=pid, imageStamp=file_token(extra), size=2)
            action("clone", name="copy", **target("example"), **common)
            assert row("copy")["id"] != row("example")["id"]
            action("backup", **target("example"))
            # Use a private unit directory, never contact the host's systemd.
            if os.geteuid() == 0:
                calls = []
                with patch.dict(ctx, UNITS=base, SYSTEMD=base, run=lambda *args: calls.append(args)):
                    daily = dict(**target("example"), mount=str(base), mountDevice="test", hour=4)
                    action("schedule", **daily)
                    uid = daily["id"]
                    job, service, timer = job_paths(uid)
                    assert "04:00:00" in timer.read_text()
                    assert str(job) + " --scheduled" in service.read_text()
                    compile(job.read_bytes(), str(job), "exec")
                    assert job_status(uid)["name"] == "example"
                    deny(lambda: action("schedule", **daily), "EXISTS")
                    deny(lambda: action("unschedule", id=uid, stamp="stale"), "CHANGED")
                    action("unschedule", id=uid, stamp=job_status(uid)["stamp"])
                    assert not any(p.exists() for p in job_paths(uid))
                    assert ("systemctl", "enable", "--now", timer.name) in calls
                    assert ("systemctl", "disable", "--now", timer.name) in calls
            copies = backups([{"id": str(base), "device": "test"}])
            assert len(copies) == 1 and copies[0]["guestID"] == row("example")["id"]
            bk = dict(id=copies[0]["id"], stamp=copies[0]["stamp"])
            action("restore", name="restored", **bk, **common)
            assert (base / "restored.qcow2").exists()
            action("deleteBackup", **bk)
            assert not backups([{"id": str(base), "device": "test"}])
            action("undefine", **target("restored"))
            assert (base / "restored.qcow2").exists()
            cloud = dict(common, mode="cloud", image=str(extra), imageStamp=file_token(extra),
                         user="debian", key="ssh-ed25519 " + base64.b64encode(b"\x00\x00\x00\x0bssh-ed25519\x00\x00\x00\x20" + bytes(range(32))).decode())
            action("create", name="cloud", **cloud)
            assert row("cloud")["sshUser"] == "debian"
            assert cloud["key"] not in config(conn.lookupByName("cloud"))
            assert (base / "cloud-seed.iso").stat().st_size
            assert b"qemu-guest-agent" not in (base / "cloud-seed.iso").read_bytes()
            deny(lambda: action("create", name="no-net", **dict(cloud, installGuestAgent=True)), "VM_AGENT_NETWORK")
            assert not (base / "no-net.qcow2").exists()
            action("create", name="with-agent", **dict(cloud, installGuestAgent=True,
                                                        network=conn.networkLookupByName("default").UUIDString()))
            seed = (base / "with-agent-seed.iso").read_bytes()
            assert b'"packages": ["qemu-guest-agent"]' in seed and b'"systemctl", "start", "qemu-guest-agent.service"' in seed
            deny(lambda: action("create", name="invalid", **dict(cloud, key="xxx")), "KEY")
            assert not (base / "invalid.qcow2").exists()
            link = base / "link.qcow2"
            link.symlink_to(disk)
            deny(lambda: image_format(link), "PATH")
            fake = base / "backing.qcow2"
            run("qemu-img", "create", "-f", "qcow2", "-F", "qcow2", "-b", str(extra), str(fake))
            deny(lambda: image_format(fake), "DISK")
            for windows in (True, False):
                video_tree = ET.fromstring(domain_xml(dict(common, name="virtio", windows=windows, virtioVideo=True),
                                                       [(disk, "vda", "virtio")], None))
                assert changeable_video(video_tree) == "virtio" and disk_spec(video_tree)["virtioVideo"]
                model = video_tree.find("devices/video/model")
                model.set("heads", "2")
                assert changeable_video(video_tree) is None
                model.set("heads", "1")
                ET.SubElement(model, "acceleration", accel3d="yes")
                assert changeable_video(video_tree) is None
                deny(lambda: domain_xml(dict(common, name="malformed", windows=windows, virtioVideo="false"),
                                        [(disk, "vda", "virtio")], None), "INVALID")
                definition = domain_xml(dict(common, name="schema", windows=windows, vncClipboard=True),
                                        [(disk, "vda", "virtio")], None)
                tree = ET.fromstring(definition)
                assert clipboard_state(tree)
                set_clipboard(tree, False)
                assert clipboard_channel(tree) is None
                set_clipboard(tree, True)
                clipboard_channel(tree).find("alias").set("name", "ua-custom")
                set_clipboard(tree, False)
                assert clipboard_state(tree) is False
                clipboard_channel(tree).set("type", "spicevmc")
                deny(lambda: set_clipboard(tree, True), "COMPLEX")
                if shutil.which("virt-xml-validate"):
                    config_file = base / "schema.xml"
                    config_file.write_text(definition)
                    run("virt-xml-validate", str(config_file), "domain")
                assert 'listen="127.0.0.1"' in definition
                assert disk_spec(ET.fromstring(definition))["windows"] == windows
    conn.close()
    print("VM worker integration passed")


check()
