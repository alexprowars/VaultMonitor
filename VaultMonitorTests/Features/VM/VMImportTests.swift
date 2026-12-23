import XCTest
@testable import VaultMonitor

final class VMImportTests: XCTestCase {
    private let pool = VMPool(id: "pool", stamp: "volume", name: "Images", path: "/srv/images",
                              active: true, auto: false, usable: true, capacity: 100, available: 75)

    func testSupportedExportsAndNameValidation() {
        for name in ["lab.vmx", "disc-flat.vmdk", "Ubuntu.ovf", "vm.OVA", "VM.vbox", "vm.vdi",
                     "103.conf", "103.vma", "103.vma.zst", "103.vma.gz", "103.vma.lzo", "disk.qcow2", "disk.raw"] {
            XCTAssertTrue(VMExportFile.canUpload(name), name)
        }
        for name in ["../test.ova", "iso.iso", "vm.vma.bak", ".hidden.vmx", "x\n.vdi", "file:test.vmdk"] {
            XCTAssertFalse(VMExportFile.canUpload(name), name)
        }
        XCTAssertTrue(VMImportRequest.validName("VM-02_a.1"))
        for name in ["", "a/b", ".disk", "vm test", String(repeating: "a", count: 64)] {
            XCTAssertFalse(VMImportRequest.validName(name))
        }
    }

    @MainActor func testSourceIdentityAndBootSettings() {
        let draft = VMImportDraft(pool: pool)
        draft.select(.init(name: "archive", stamp: "", bytes: 0, directory: true))
        XCTAssertEqual(draft.source.directory, "/srv/images/archive")
        draft.select(.init(name: "107.vma", stamp: "file", bytes: 1000, directory: false))
        draft.configure(VMImportPreview(kind: "Proxmox", name: "node", stamp: "inputs", cpu: 4, memory: 8192,
                                        efi: true, windows: false, disks: [.init(file: "drive-virtio0", format: "raw", size: 4000)]))
        XCTAssertEqual(draft.bus, "virtio")
        XCTAssertTrue(draft.efi)
        XCTAssertEqual(draft.cpu, "4")
        XCTAssertEqual(draft.network, "")
        XCTAssertEqual(draft.source.stamp, "file")
        draft.navigate(pool.path)
        XCTAssertNil(draft.preview)
        XCTAssertTrue(draft.source.file.isEmpty)
        XCTAssertEqual(draft.target.poolPath, pool.path)
    }

    @MainActor func testImportBackAndReinspectRetainsEditsOnlyForSameSourceRevision() {
        let draft = VMImportDraft(pool: pool)
        draft.select(.init(name: "107.vma", stamp: "file", bytes: 1000, directory: false))
        func inspect(_ stamp: String) {
            draft.configure(VMImportPreview(kind: "Proxmox", name: "node", stamp: stamp, cpu: 4, memory: 8192,
                                            efi: true, windows: false, disks: [.init(file: "disk", format: "raw", size: 4000)]))
        }
        inspect("revision")
        XCTAssertFalse(draft.dirty)
        draft.name = "custom"
        draft.cpu = "6"
        draft.preview = nil
        inspect("revision")
        XCTAssertEqual(draft.name, "custom")
        XCTAssertEqual(draft.cpu, "6")
        XCTAssertTrue(draft.dirty)
        draft.preview = nil
        inspect("changed")
        XCTAssertEqual(draft.name, "node")
        XCTAssertFalse(draft.dirty)
    }

    func testResultMustMatchAllImportedDisks() throws {
        let place = VMImportLocation(pool)
        let request = VMImportRequest(source: place, target: place, stamp: "export", name: "lab", cpu: 2, memory: 1024,
                                      efi: false, windows: false, bus: "sata", boot: 1, network: "")
        let paths = ["/srv/images/lab.qcow2", "/srv/images/lab-1.qcow2"]
        XCTAssertEqual(request.resultPaths(2), paths)
        let event = VMImportEvent(stage: .complete, index: nil, percent: nil, name: "lab", id: UUID().uuidString, paths: paths)
        XCTAssertTrue(event.confirms(request, count: 2))
        XCTAssertFalse(event.confirms(request, count: 1))
        let invalid = VMImportEvent(stage: .complete, index: nil, percent: nil, name: "lab", id: nil, paths: paths)
        XCTAssertFalse(invalid.confirms(request, count: 2))
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        XCTAssertEqual(encoded["op"] as? String, "import")
        XCTAssertNil(encoded["start"])
    }
}
