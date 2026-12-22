import XCTest
@testable import VaultMonitor

final class VMShareTests: XCTestCase {
    private let root = VMMount(id: "/", device: "8:1", available: 100)
    private let drive = VMMount(id: "/mnt/HDD1", device: "8:2", available: 500)
    private let full = VMShareSupport(virtiofs: true, nineP: true, virtioReadonly: true)

    private func guest(running: Bool = false) throws -> VMGuest {
        try JSONDecoder().decode(VMGuest.self, from: Data("""
        {"id":"017fd297-0ae9-450d-bdeb-12481d869ce1","stamp":"token","name":"lab","state":"\(running ? "running" : "off")",
         "boot":1,"active":\(running),"persistent":true,"auto":false,"serial":true,"cpu":2,"memory":2048,
         "networks":[],"disks":[],"guestAgent":\(running)}
        """.utf8))
    }

    private func share(tag: String = "docs", method: String = "virtiofs", readonly: Bool = true,
                       managed: Bool = true, live: Bool = true) -> VMShare {
        VMShare(id: "ref", path: "/mnt/HDD1/Мои документы", tag: tag, method: method, readonly: readonly,
                managed: managed, live: live)
    }

    func testConfinesSelectionToSubdirectoriesOfVolume() {
        XCTAssertTrue(root.shareDirectory("/srv/Archive"))
        XCTAssertTrue(drive.shareDirectory("/mnt/HDD1/Обмен файлами"))
        for path in ["/", "/srv", "/srv/../etc", "/srv/.hidden", "/etc", "/var/lib/libvirt/images", "/srv/link//child"] {
            XCTAssertFalse(root.shareDirectory(path), path)
        }
        for path in ["/mnt/HDD1", "/mnt/HDD1/", "/mnt/HDD10/shared", "/mnt/HDD1/../other", "folder"] {
            XCTAssertFalse(drive.shareDirectory(path), path)
        }
    }

    func testGuestCommandsUseOnlyValidatedTagsAndDrivers() {
        XCTAssertEqual(share().mountCommand, "sudo mkdir -p -- /mnt/docs && sudo mount -t virtiofs -o nodev,nosuid,ro docs /mnt/docs")
        XCTAssertEqual(share(method: "9p", readonly: false).fstab,
                       "docs /mnt/docs 9p trans=virtio,version=9p2000.L,nodev,nosuid,rw,nofail 0 0")
        for value in ["", "-o", "..", "a/b", "a b", "a;id", "a\nb", "foo$", "рус", String(repeating: "a", count: 37)] {
            XCTAssertNil(share(tag: value).mountCommand)
            XCTAssertNil(share(tag: value).fstab)
        }
        XCTAssertNotNil(share(tag: "9.a-b_c").mountCommand)
        XCTAssertNil(share(method: "unsupported").mountCommand)
        XCTAssertNil(share(managed: false).fstab)
    }

    func testReadOnlyDefaultsWithoutDowngradingProtection() throws {
        var vm = try guest()
        vm.shares = [share(tag: "shared")]
        let draft = VMShareDraft(guest: vm, mounts: [root, drive], support: full)
        XCTAssertEqual(draft.request.tag, "shared-2")
        XCTAssertEqual(draft.request.method, "virtiofs")
        XCTAssertEqual(draft.request.mountDevice, drive.device)
        XCTAssertTrue(draft.request.readonly)
        let old = VMShareSupport(virtiofs: true, nineP: true, virtioReadonly: false)
        let compatible = VMShareDraft(guest: vm, mounts: [root], support: old)
        XCTAssertEqual(compatible.request.method, "9p")
        XCTAssertTrue(compatible.request.readonly)
        XCTAssertFalse(old.supports("virtiofs", readonly: true))
        XCTAssertTrue(old.supports("virtiofs", readonly: false))
        let edit = VMShareDraft(guest: vm, mounts: [drive], support: old, share: share())
        XCTAssertEqual(edit.request.method, "virtiofs")
        XCTAssertEqual(edit.request.ref, "ref")
        XCTAssertEqual(edit.request.path, share().path)
    }

    func testMountRequiresMatchingLiveFolderAndGuestAgent() throws {
        var running = try guest(running: true)
        XCTAssertTrue(share().canMount(in: running))
        XCTAssertFalse(share(live: false).canMount(in: running))
        XCTAssertFalse(share(managed: false).canMount(in: running))
        XCTAssertFalse(share().canMount(in: try guest()))
        running.guestAgent = false
        XCTAssertFalse(share().canMount(in: running))
    }

    func testSaveBindsPreviewAndWarnsForWrites() throws {
        let vm = try guest()
        var request = VMShareRequest(.saveShare, guest: vm, share: share(readonly: false))
        XCTAssertThrowsError(try request.change(for: vm))
        request.token = "verified"
        let change = try request.change(for: vm)
        XCTAssertTrue(change.destructive)
        XCTAssertTrue(change.detail.contains(share().path))
        XCTAssertTrue(change.detail.contains("/mnt/docs"))
        XCTAssertThrowsError(try request.change(for: guest(running: true)))
    }

    func testOptionalDaemonInstallation() throws {
        for (os, version) in [("debian", "13"), ("ubuntu", "24.04")] {
            let probe = "ID=\(os)\nVERSION_ID=\(version)\n"
            let missing = try ServerSoftware(probe + "VM_SOFTWARE_END")
            XCTAssertEqual(missing.plan(for: .virtiofs)?.packages, ["virtiofsd"])
            let installed = try ServerSoftware(probe + "pkg=virtiofsd\nVM_SOFTWARE_END")
            XCTAssertNil(installed.plan(for: .virtiofs))
        }
        let older = try ServerSoftware("ID=debian\nVERSION_ID=12\nVM_SOFTWARE_END")
        XCTAssertNil(older.plan(for: .virtiofs))
    }
}
