"""Import real disk formats on the private libvirt instance started by vm.sh."""
import gzip
import hashlib
import io
from unittest.mock import patch
import os
from pathlib import Path
import struct
import subprocess
import tarfile
import tempfile


def vma_fixture(data):
    # Proxmox VMA v1. One sparse data stream with out-of-order clusters.
    head = bytearray(12800)
    identity = bytes(range(16))
    struct.pack_into(">4sI16s", head, 0, b"VMA\0", 1, identity)
    pos = 1

    def blob(value):
        nonlocal pos
        start = pos
        struct.pack_into("<H", head, 12288 + pos, len(value))
        head[12290+pos:12290+pos+len(value)] = value
        pos += 2 + len(value)
        return start

    struct.pack_into(">I", head, 2044, blob(b"qemu-server.conf\0"))
    struct.pack_into(">I", head, 3068, blob(b"name: pve-guest\ncores: 2\nmemory: 1024\nscsi0: local:vm-101-disk-0\n"))
    struct.pack_into(">I4xQ", head, 4096+32, blob(b"drive-scsi0\0"), len(data))
    struct.pack_into(">III", head, 48, 12288, pos, len(head))
    head[32:48] = hashlib.md5(head).digest()
    extent = bytearray(512)
    body = bytearray()
    for i, index in enumerate(reversed(range(len(data)//65536))):
        mask = 0
        for bit in range(16):
            offset = index*65536 + bit*4096
            block = data[offset:offset+4096]
            if any(block):
                body.extend(block)
                mask |= 1 << bit
        struct.pack_into(">HBBI", extent, 40+8*i, mask, 0, 1, index)
    struct.pack_into(">4sHH16s", extent, 0, b"VMAE", 0, len(body)//4096, identity)
    extent[24:40] = hashlib.md5(extent).digest()
    return head + extent + body


def check_import(root, pool):
    assert os.environ.get("VM_DISPOSABLE_QEMU") == "1" and Path("/.dockerenv").exists()
    scripts = ["VMCore", "VMStorage", "VMDomains", "VMDisk", "VMExport", "VMArchive", "VMImport"]
    w = {"__name__": "test_import"}
    exec(compile("\n".join((root / (script + ".py")).read_text() for script in scripts), "VMImport", "exec"), w)
    conn = w["lv"].open(w["URI"])
    plain_xml = w["domain_xml"]
    w["domain_xml"] = lambda *a: plain_xml(*a).replace('type="kvm"', 'type="qemu"').replace("host-passthrough", "maximum")
    target = dict(pool=pool["id"], poolPath=pool["path"], poolStamp=pool["stamp"])
    dest = Path(pool["path"])
    with tempfile.TemporaryDirectory(dir=dest, prefix="exports-") as directory:
        folder = Path(directory)
        raw = folder / "test.raw"
        contents = bytearray(2 * 1024 * 1024)
        contents[:512] = os.urandom(512)
        contents[8192:8196] = b"data"
        contents[-16384:] = os.urandom(16384)
        raw.write_bytes(contents)
        for filename, fmt, options in [
            ("vmware.vmdk", "vmdk", []), ("vbox.vdi", "vdi", []),
            ("stream.vmdk", "vmdk", ["-o", "subformat=streamOptimized"]),
            ("vm-101-disk-0.qcow2", "qcow2", [])]:
            subprocess.run(["qemu-img", "convert", "-f", "raw", "-O", fmt, *options, raw, folder / filename], check=True)
        (folder / "test.vmx").write_text('displayName = "vmware lab"\nnumvcpus = "2"\nmemsize = "512"\n'
                                         'scsi0:0.fileName = "vmware.vmdk"\nide1:0.fileName = "cd.iso"\n')
        (folder / "vbox.vbox").write_text("""<VirtualBox xmlns="http://www.virtualbox.org/"><Machine name="vbox">
            <MediaRegistry><HardDisks><HardDisk uuid="a" location="vbox.vdi"/></HardDisks></MediaRegistry>
            <Hardware><CPU count="2"/><Memory RAMSize="1024"/><Firmware type="EFI"/></Hardware>
            <StorageControllers><StorageController><AttachedDevice type="HardDisk"><Image uuid="a"/>
            </AttachedDevice></StorageController></StorageControllers></Machine></VirtualBox>""")
        (folder / "test.ovf").write_text("""<Envelope xmlns="urn:ovf" xmlns:ovf="urn:ovf" xmlns:rasd="urn:rasd">
            <References><File ovf:id="d" ovf:href="stream.vmdk"/></References>
            <DiskSection><Disk ovf:diskId="vmdisk1" ovf:fileRef="d"/></DiskSection>
            <VirtualSystem ovf:id="ova"><Name>Ova Lab</Name><VirtualHardwareSection>
            <Item><rasd:ResourceType>3</rasd:ResourceType><rasd:VirtualQuantity>2</rasd:VirtualQuantity></Item>
            <Item><rasd:ResourceType>4</rasd:ResourceType><rasd:VirtualQuantity>1024</rasd:VirtualQuantity></Item>
            <Item><rasd:ResourceType>17</rasd:ResourceType><rasd:HostResource>ovf:/disk/vmdisk1</rasd:HostResource></Item>
            </VirtualHardwareSection></VirtualSystem></Envelope>""")
        (folder / "101.conf").write_text("name: pve-test\ncores: 1\nsockets: 2\nmemory: 512\nboot: order=virtio0;scsi0\n"
                                         "scsi0: local-lvm:vm-101-disk-0,size=2M\nvirtio0: local:101/test.raw\n"
                                         "ide2: none,media=cdrom\n[old]\ncores: 10\n")
        vma = vma_fixture(contents)
        (folder / "101.vma").write_bytes(vma)
        (folder / "101.vma.gz").write_bytes(gzip.compress(vma))
        for tool, ext in (("zstd", "zst"), ("lzop", "lzo")):
            (folder / ("101.vma." + ext)).write_bytes(subprocess.check_output([tool, "-c"], input=vma))
        (folder / "esxi-flat.vmdk").write_bytes(contents)
        (folder / "esxi.vmdk").write_text('parentCID=ffffffff\nRW 4096 VMFS "esxi-flat.vmdk"\n')

        def archive(filename, disk="stream.vmdk", checksum=None):
            checksum = checksum or hashlib.sha256((folder / "stream.vmdk").read_bytes()).hexdigest()
            with tarfile.open(folder / filename, "w") as tar:
                tar.add(folder / "test.ovf", "test.ovf")
                tar.add(folder / "stream.vmdk", disk)
                manifest = f"SHA256(stream.vmdk)= {checksum}\n".encode()
                record = tarfile.TarInfo("test.mf")
                record.size = len(manifest)
                tar.addfile(record, io.BytesIO(manifest))
        archive("test.ova")
        base = dict(target, directory=directory)
        items = w["import_list"](conn, base)
        assert any(row["name"] == "test.ova" for row in items)

        def preview(filename):
            source = dict(base, file=filename, stamp=w["file_token"](folder / filename))
            info = w["ImportSource"](conn, source).info
            return dict(op="import", source=source, target=target, stamp=info["stamp"], name="import-check",
                        cpu=info["cpu"], memory=info["memory"], windows=info["windows"], efi=info["efi"],
                        network="", bus="sata", boot=0), info

        def run(req, progress=None):
            return w["import_guest"](conn, req, progress or w["ImportProgress"](False))

        for filename in ("test.ova", "test.ovf", "test.vmx", "esxi.vmdk", "vbox.vbox", "vbox.vdi", "101.conf",
                         "101.vma", "101.vma.zst", "101.vma.gz", "101.vma.lzo"):
            req, info = preview(filename)
            assert req["cpu"] == 2 and info["disks"][0]["size"] == len(contents)
            if filename == "101.conf":
                assert info["disks"][0]["file"] == "test.raw" and len(info["disks"]) == 2
                req.update(boot=1, bus="virtio")
            if filename == "vbox.vbox":
                assert req["efi"]
            if filename == "test.vmx":
                req.update(windows=True, efi=False)
            result = run(req)
            domain = conn.lookupByUUIDString(result["id"])
            assert not domain.isActive() and domain.isPersistent() and not domain.autostart()
            tree = w["ET"].fromstring(domain.XMLDesc(0))
            assert tree.find("devices/interface") is None and tree.find("devices/graphics").get("type") == "vnc"
            if filename == "test.vmx":
                assert tree.find("os/loader") is None and tree.find("devices/tpm") is None
            if filename == "vbox.vbox":
                assert tree.find("os").get("firmware") == "efi" or tree.find("os/loader") is not None
            assert len(result["paths"]) == len(info["disks"])
            for disk in result["paths"]:
                subprocess.run(["qemu-img", "compare", "-q", "-f", "raw", "-F", "qcow2", raw, disk], check=True)
            if filename == "test.ova":
                domain.create()
                assert domain.isActive()
                domain.destroy()
            domain.undefineFlags(w["lv"].VIR_DOMAIN_UNDEFINE_NVRAM if req["efi"] else 0)
            for disk in result["paths"]:
                Path(disk).unlink()
            print("VM import passed", filename)

        def blocked(action, code):
            try:
                action()
            except ValueError as error:
                assert str(error) == code, error
            else:
                raise AssertionError(code)
            assert not list(dest.glob(".vaultmonitor-import-*")) and not conn.listAllDomains(0)

        archive("unsafe.ova", "../outside.vmdk")
        blocked(lambda: preview("unsafe.ova"), "VM_IMPORT_PATH")
        archive("bad.ova", checksum="0"*64)
        blocked(lambda: run(preview("bad.ova")[0]), "VM_IMPORT_CHECKSUM")
        (folder / "linked.vdi").symlink_to(raw)
        blocked(lambda: preview("linked.vdi"), "VM_KVM_PATH")
        (folder / "bad.vmx").write_text('scsi0:0.fileName = "../outside.vmdk"\n')
        blocked(lambda: preview("bad.vmx"), "VM_IMPORT_PATH")
        (folder / "bad.vbox").write_text('<VirtualBox><Machine><Platform architecture="ARM"/></Machine></VirtualBox>')
        blocked(lambda: preview("bad.vbox"), "VM_IMPORT_ARCH")
        (folder / "bad.vmdk").write_text('parentCID=11111111\nRW 4096 VMFS "esxi-flat.vmdk"\n')
        blocked(lambda: preview("bad.vmdk"), "VM_IMPORT_DISK")
        subprocess.run(["qemu-img", "create", "-q", "-f", "qcow2", "-F", "raw", "-b", raw,
                        folder / "backing.qcow2"], check=True)
        blocked(lambda: preview("backing.qcow2"), "VM_IMPORT_DISK")
        (folder / "bad.vma").write_bytes(vma[:-4096])
        blocked(lambda: run(preview("bad.vma")[0]), "VM_IMPORT_ARCHIVE")
        (folder / "bad.vma").write_bytes(vma[:24] + b"bad" + vma[27:])
        blocked(lambda: preview("bad.vma"), "VM_IMPORT_ARCHIVE")
        req, _ = preview("test.vmx")
        os.utime(folder / "vmware.vmdk")
        blocked(lambda: run(req), "VM_KVM_CHANGED")
        req, _ = preview("101.conf")
        occupied = dest / "import-check-1.qcow2"
        occupied.write_bytes(b"keep")
        blocked(lambda: run(req), "VM_KVM_EXISTS")
        assert occupied.read_bytes() == b"keep"
        occupied.unlink()

        class Cancel(w["ImportProgress"]):
            def send(self, stage, percent=0):
                if self.index == 2 and stage == "writing":
                    raise ValueError("VM_DISK_CANCELLED")

        blocked(lambda: run(req, Cancel(False)), "VM_DISK_CANCELLED")
        with patch.dict(w, import_space=lambda *_: w["require"](False, "VM_DISK_SPACE")):
            blocked(lambda: run(req), "VM_DISK_SPACE")

        def refuse_definition(xml):
            assert (dest / "import-check.qcow2").exists() and (dest / "import-check-1.qcow2").exists()
            raise ValueError("VM_IMPORT_DEFINE")

        with patch.object(conn, "defineXML", refuse_definition):
            blocked(lambda: run(req), "VM_IMPORT_DEFINE")
        assert not list(dest.glob("import-check*")) and raw.read_bytes() == contents
        print("VM import cancellation, source checks and rollback passed")
    conn.close()
