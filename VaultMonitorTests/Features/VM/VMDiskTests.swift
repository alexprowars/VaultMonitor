import XCTest
@testable import VaultMonitor

final class VMDiskTests: XCTestCase {
    let pool = VMPool(id: "storage", stamp: "mounted", name: "test", path: "/srv/images",
                      active: true, auto: false, usable: true, capacity: 10000, available: 5000)

    func info(_ format: VMDiskFormat) -> VMDiskInfo {
        VMDiskInfo(stamp: "checked", suggestion: "system." + format.other.rawValue, format: format,
                   virtual: 8192, allocated: 3072, available: 5000, estimate: 4096)
    }

    @MainActor func testQuarantineRequiresTheSameUnattachedImage() throws {
        let vm = VMViewModel()
        vm.poolID = pool.id
        let file = VMFile(id: pool.path + "/debian.qcow2", pool: pool.id, stamp: "v1", bytes: 8192, iso: false, allocated: 3072)
        let drive = VMDrive(device: "vda", kind: "disk", path: file.id)
        let guest = VMGuest(id: "guest", stamp: "1", name: "Debian", state: "running",
                            active: true, persistent: true, auto: false, serial: false, boot: 1, cpu: 2, memory: 2048,
                            rss: nil, cpuTime: nil, disk: nil, net: nil, readBytes: nil, writeBytes: nil,
                            rxBytes: nil, txBytes: nil, readOps: nil, writeOps: nil, disks: [drive], networks: [],
                            display: nil, vncClipboard: nil)
        func inventory(_ files: [VMFile], guests: [VMGuest] = []) -> VMInventory {
            VMInventory(machines: guests, networks: [], pools: [pool], files: files, mounts: [], bridges: [],
                        snapshots: [], backups: [], jobs: [], templates: [], writable: true, root: true, kvm: true,
                        supportsClipboard: nil, snapshotOwner: nil, timestamp: 0)
        }
        vm.feed.value = inventory([file])
        let change = try vm.quarantineChange(file, in: pool)
        XCTAssertTrue(change.isAvailable())
        XCTAssertTrue(change.destructive)
        vm.feed.value = inventory([file], guests: [guest])
        XCTAssertEqual(vm.feed.value?.owner(of: file)?.id, guest.id)
        XCTAssertFalse(change.isAvailable())
        let shutdown = try vm.rowChange(VMRequest(.shutdown, guest))
        var refresh = VMRequest(.refreshPool, subject: pool.name)
        refresh.id = pool.id
        refresh.stamp = pool.stamp
        refresh.select(pool)
        let refreshPool = try vm.rowChange(refresh)
        XCTAssertTrue(shutdown.isAvailable())
        XCTAssertTrue(refreshPool.isAvailable())
        vm.feed.value = inventory([VMFile(id: file.id, pool: pool.id, stamp: "v2", bytes: 8192, iso: false)])
        XCTAssertFalse(change.isAvailable())
        XCTAssertFalse(shutdown.isAvailable())
        XCTAssertTrue(refreshPool.isAvailable())
        vm.feed.value = inventory([])
        XCTAssertFalse(change.isAvailable())
        vm.feed.error = "offline"
        XCTAssertFalse(refreshPool.isAvailable())
    }

    func testNamesStayInSelectedPool() {
        for name in ["", "file.img", ".raw", ".hidden.raw", "/tmp/file.raw", "foo/bar.raw", "../a.raw",
                     "foo\\bar.raw", "file.raw ", " file.raw", "a\nb.raw", String(repeating: "я", count: 126) + ".raw"] {
            XCTAssertFalse(VMDiskRequest.validName(name, format: .raw), name)
        }
        XCTAssertTrue(VMDiskRequest.validName("Копия 1.RAW", format: .raw))
        XCTAssertTrue(VMDiskRequest.validName("file.qcow2", format: .qcow2))
    }

    func testOperationsAreBoundToFormatAndSourceStamp() throws {
        let disk = VMDiskTarget(pool: pool, image: "/srv/images/system.img", imageStamp: "checked")
        XCTAssertEqual(info(.raw).modes, [.compact, .convert])
        XCTAssertNil(disk.operation(info(.raw), mode: .compress, output: "", compressed: false, switchGuest: false))
        XCTAssertNil(disk.operation(info(.qcow2), mode: .convert, output: "new.qcow2", compressed: false, switchGuest: false))
        let copy = try XCTUnwrap(disk.operation(info(.raw), mode: .convert, output: "new.qcow2", compressed: true, switchGuest: true))
        XCTAssertEqual(copy.op, "diskRun")
        XCTAssertEqual(copy.poolStamp, "mounted")
        XCTAssertEqual(copy.imageStamp, "checked")
        XCTAssertTrue(copy.compressed)
        XCTAssertFalse(copy.switchGuest)
        XCTAssertEqual(copy.destination, "/srv/images/new.qcow2")
        let stale = VMDiskTarget(pool: pool, image: copy.image, imageStamp: "old")
        XCTAssertNil(stale.operation(info(.raw), mode: .compact, output: "", compressed: false, switchGuest: false))
    }

    func testSwitchOnlyOnConversionForSpecificVM() throws {
        let image = "/srv/images/os.qcow2"
        let guest = try JSONDecoder().decode(VMGuest.self, from: Data("""
        {"id":"vm","stamp":"version","name":"Server","state":"off","active":false,"persistent":true,
         "auto":false,"serial":true,"boot":-1,"cpu":2,"memory":1024,"networks":[],
         "disks":[{"device":"vda","kind":"disk","path":"\(image)","discard":true}]}
        """.utf8))
        XCTAssertEqual(guest.disks.first?.discard, true)
        let disk = VMDiskTarget(pool: pool, image: image, guest: guest, device: "vda")
        let convert = try XCTUnwrap(disk.operation(info(.qcow2), mode: .convert, output: "os.raw", compressed: true, switchGuest: true))
        XCTAssertEqual(convert.id, "vm")
        XCTAssertEqual(convert.stamp, "version")
        XCTAssertEqual(convert.device, "vda")
        XCTAssertEqual(convert.imageStamp, "checked")
        XCTAssertTrue(convert.switchGuest)
        XCTAssertFalse(convert.compressed)
        let compress = try XCTUnwrap(disk.operation(info(.qcow2), mode: .compress, output: "os.raw", compressed: true, switchGuest: true))
        XCTAssertEqual(compress.output, "")
        XCTAssertFalse(compress.switchGuest)
        XCTAssertFalse(compress.compressed)
        XCTAssertEqual(compress.destination, image)
    }

    func testConfirmationRequiresCorrectPathAndConsistentSpaceSavings() throws {
        let disk = VMDiskTarget(pool: pool, image: "/srv/images/os.raw", imageStamp: "checked")
        let request = try XCTUnwrap(disk.operation(info(.raw), mode: .compact, output: "", compressed: false, switchGuest: false))
        func accepted(_ path: String, _ size: Double, changed: Bool = true, switched: Bool = false) -> Bool {
            VMDiskEvent(stage: .complete, percent: nil, before: 3072, after: size,
                        switched: switched, changed: changed, path: path).confirms(request)
        }
        XCTAssertTrue(accepted(request.image, 1024))
        XCTAssertTrue(accepted(request.image, 3072, changed: false))
        XCTAssertFalse(accepted(request.image, 4096))
        XCTAssertFalse(accepted(request.image, 1024, switched: true))
        XCTAssertFalse(accepted("/srv/images/elsewhere.raw", 1024))
    }
}
