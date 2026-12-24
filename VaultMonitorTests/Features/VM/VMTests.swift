import XCTest
import AppKit
@testable import VaultMonitor

final class VMTests: XCTestCase {
    private let id = "017fd297-0ae9-450d-bdeb-12481d869ce1"

    @MainActor func testClipboardIsOptInAndScopedToTheActiveWindow() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        func copy(_ text: String) {
            board.clearContents()
            board.setString(text, forType: .string)
        }
        copy("before connection")
        let clip = VNCClipboard(board)
        clip.reset(available: true)
        XCTAssertNil(clip.textToSend(ifChanged: true))
        clip.sync(true)
        XCTAssertNil(clip.textToSend(ifChanged: true))
        copy("с Mac")
        clip.receive("late update", active: true)
        XCTAssertEqual(board.string(forType: .string), "с Mac")
        XCTAssertEqual(clip.textToSend(ifChanged: true), "с Mac")
        XCTAssertNil(clip.textToSend(ifChanged: true))
        clip.receive("guest in background", active: false)
        XCTAssertEqual(board.string(forType: .string), "с Mac")
        clip.receive("из VM", active: true)
        XCTAssertEqual(board.string(forType: .string), "из VM")
        XCTAssertNil(clip.textToSend(ifChanged: true))
        copy("private")
        board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        XCTAssertNil(clip.textToSend(ifChanged: true))
        XCTAssertNil(clip.lineToType())
        copy("two\nlines")
        XCTAssertNil(clip.lineToType())
        copy(String(repeating: "я", count: 33000))
        XCTAssertNil(clip.textToSend(ifChanged: false))
        clip.reset()
        XCTAssertFalse(clip.canCopy)
        XCTAssertFalse(clip.automatic)
        copy("ls -l\n")
        XCTAssertNil(clip.textToSend(ifChanged: false))
        XCTAssertEqual(clip.lineToType(), "ls -l")
    }

    @MainActor func testInstallPlanIsHardwareAndPackageAware() throws {
        func probe(_ os: String, _ version: String, _ tools: [String], _ packages: [String] = []) throws -> ServerSoftware {
            let rows = ["ID=" + os, "VERSION_ID=" + version] + tools.map { "tool=" + $0 } +
                       packages.map { "pkg=" + $0 } + ["VM_SOFTWARE_END"]
            return try ServerSoftware(rows.joined(separator: "\n"))
        }
        let tools = ["x86-64", "virtualization"]
        let debian = try probe("debian", "13", tools, ["python3"])
        let plan = try XCTUnwrap(debian.plan(for: .kvm))
        XCTAssertFalse(plan.packages.contains("python3"))
        for name in ["virt-install", "qemu-system-x86", "libvirt-daemon-system", "python3-libvirt", "ovmf", "swtpm", "cloud-image-utils"] {
            XCTAssertTrue(plan.packages.contains(name))
        }
        let job = try plan.job()
        XCTAssertTrue(job.command.contains("apt-get install --no-remove -- " + plan.packages.joined(separator: " ")))
        XCTAssertTrue(job.command.contains("sudo apt-get update"))
        let installed = try probe("debian", "13", tools, plan.packages + ["python3"])
        XCTAssertTrue(installed.hasVMRuntime)
        XCTAssertNil(installed.plan(for: .kvm))
        XCTAssertNil(try probe("debian", "13", ["x86-64"]).plan(for: .kvm))
        XCTAssertNil(try probe("ubuntu", "24.04", ["kvm"]).plan(for: .kvm))
        let ubuntu = try probe("ubuntu", "24.04", ["kvm", "x86-64", "virsh", "libvirt-socket"])
        let packages = try XCTUnwrap(ubuntu.plan(for: .kvm)).packages
        XCTAssertTrue(packages.contains("virtinst"))
        XCTAssertFalse(packages.contains("libvirt-clients"))
    }

    private func inventory(_ time: Int, boot: Int = 1) throws -> VMInventory {
        let json = """
        {"machines":[{"id":"\(id)","stamp":"token","name":"build","state":"running","boot":\(boot),
        "active":true,"persistent":true,"auto":false,"serial":true,"cpu":2,"memory":1024,"rss":512,
        "cpuTime":\(time * 1000000000),"disk":\(time * 64),"net":\(time * 32),"disks":[],"networks":[]}],
        "networks":[],"pools":[],"files":[],"mounts":[],"bridges":[],"snapshots":[],"backups":[],"jobs":[],"templates":[],
        "writable":true,"root":false,"kvm":true,"timestamp":\(time)}
        """
        return try JSONDecoder().decode(VMInventory.self, from: Data(json.utf8))
    }

    func testDashboardGuestUsageAndFiltering() throws {
        let first = DashboardMachines(try inventory(1), previous: nil)
        let next = DashboardMachines(try inventory(11), previous: first)
        XCTAssertNil(first.usage[id]?.cpu)
        XCTAssertEqual(next.usage[id]?.cpu, 50)
        XCTAssertEqual(next.usage[id]?.memory, 524288)
        XCTAssertEqual(next.usage[id]?.net, 32)
        XCTAssertNil(DashboardMachines(try inventory(21, boot: 2), previous: next).usage[id]?.cpu)
        XCTAssertNil(DashboardMachines(try inventory(80), previous: next).usage[id]?.net)
        let guest = try XCTUnwrap(first.guests.first)
        XCTAssertTrue(DashboardFilter(mode: .running).matches(guest))
        XCTAssertFalse(DashboardFilter(mode: .problems).matches(guest))
        XCTAssertTrue(DashboardFilter(mode: .favorites, favorites: ["build"]).matches(guest))
    }

    @MainActor func testMetricsAreScopedToOneBootAndBounded() throws {
        let vm = VMViewModel()
        vm.record(try inventory(1))
        XCTAssertEqual(vm.selected, id)
        XCTAssertNil(vm.history[id]?.last?.cpu)
        for t in 2...75 { vm.record(try inventory(t)) }
        let point = try XCTUnwrap(vm.history[id]?.last)
        XCTAssertEqual(vm.history[id]?.count, 60)
        XCTAssertEqual(point.cpu, 50)
        XCTAssertEqual(point.disk, 64)
        XCTAssertEqual(point.net, 32)
        XCTAssertEqual(point.memory, 524288)
        vm.record(try inventory(76, boot: 2))
        XCTAssertEqual(vm.history[id]?.count, 1)
        XCTAssertNil(vm.history[id]?.last?.cpu)
        XCTAssertNil(vm.history[id]?.last?.disk)
    }

    @MainActor func testLifecycleAndConsoleBoundaries() throws {
        let guest = try XCTUnwrap(try inventory(1).machines.first)
        XCTAssertEqual(guest.power, [.pause, .reboot, .shutdown])
        let change = try VMRequest(.forceOff, guest).change()
        XCTAssertTrue(change.destructive)
        XCTAssertTrue(change.detail.contains(guest.name))
        XCTAssertFalse(change.command.contains(guest.name))
        XCTAssertTrue(change.command.contains(" VMTool "))
        let payload = try XCTUnwrap(change.input).dropFirst(try RemoteTool.python(.vm).source.count)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(payload)) as? [String: Any])
        XCTAssertEqual(object["op"] as? String, "forceOff")
        XCTAssertEqual(object["stamp"] as? String, "token")
        XCTAssertEqual(object["id"] as? String, id)
        XCTAssertNil(object["subject"])
        XCTAssertThrowsError(try VMRequest(.inventory).change())
        XCTAssertEqual(try VMViewModel.serialCommand(id: id), "exec virsh -c qemu:///system console --safe " + id)
        XCTAssertThrowsError(try VMViewModel.serialCommand(id: id + " ; test"))
        XCTAssertEqual(try VMConsole.target(.init(kind: "spice", port: 5902)), "127.0.0.1:5902")
        XCTAssertThrowsError(try VMConsole.target(.init(kind: "vnc", port: 22)))
        XCTAssertThrowsError(try VMConsole.target(.init(kind: "ssh", port: 5900)))
    }

    @MainActor func testPoolPathFollowsMountAndShowsExactDestination() throws {
        var request = VMRequest(.newPool)
        request.name = "custom"
        let mount = VMMount(id: "/mnt/Hole", device: "8:1", available: 100)
        request.selectMount(mount)
        XCTAssertEqual(request.poolPath, "/mnt/Hole/VirtualMachines/images")
        for path in ["VM", "Гости Linux/Тест & 1", "/mnt/Hole/Своя папка/"] {
            request.poolPath = path
            let change = try request.change()
            let fullPath = try XCTUnwrap(mount.poolDirectory(path))
            XCTAssertTrue(change.detail.contains(fullPath))
            XCTAssertFalse(change.command.contains(fullPath))
            let payload = try XCTUnwrap(change.input).dropFirst(try RemoteTool.python(.vm).source.count)
            let parsed = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(payload)) as? [String: Any])
            XCTAssertEqual(parsed["poolPath"] as? String, fullPath)
            XCTAssertEqual(parsed["mountDevice"] as? String, mount.device)
        }
        XCTAssertEqual(mount.poolDirectory("VM"), "/mnt/Hole/VM")
        XCTAssertTrue(mount.canCreateFolder(in: "/mnt/Hole"))
        XCTAssertTrue(mount.canCreateFolder(in: "/mnt/Hole/VM"))
        XCTAssertFalse(mount.canCreateFolder(in: "/mnt/Hole2"))
        XCTAssertFalse(mount.canCreateFolder(in: "/mnt/Hole/../etc"))
        XCTAssertThrowsError(try VMRequest(.newFolder).change())
        XCTAssertEqual(mount.poolDirectory("/mnt/Hole/VM/"), "/mnt/Hole/VM")
        for invalid in ["", "/mnt/Hole", "/mnt/Hole2/VM", "/mnt/Other", "../host", "v/../host", "/tmp", "a\nb"] {
            request.poolPath = invalid
            XCTAssertThrowsError(try request.change(), invalid)
        }
        let root = VMMount(id: "/", device: "8:2", available: 100)
        request.selectMount(root)
        XCTAssertEqual(request.poolPath, root.imageDir)
        XCTAssertEqual(request.mountDevice, root.device)
        XCTAssertEqual(root.poolDirectory("/srv/VM"), "/srv/VM")
        XCTAssertNil(root.poolDirectory("/etc/libvirt"))
        XCTAssertFalse(root.canCreateFolder(in: "/"))
        XCTAssertFalse(root.canCreateFolder(in: "/etc"))
        XCTAssertTrue(root.canCreateFolder(in: "/srv"))
        XCTAssertTrue(root.canCreateFolder(in: "/var/lib/libvirt"))
        request.selectMount(nil)
        XCTAssertTrue(request.poolPath.isEmpty)
        XCTAssertThrowsError(try request.change())
    }

    @MainActor func testWizardRejectsInvalidInputsAndDropsUnrelatedKey() throws {
        var request = VMRequest(.create)
        request.name = "example"
        XCTAssertThrowsError(try request.change())
        request.pool = id
        request.poolPath = "/mnt/Hole/VirtualMachines/images"
        request.image = "/mnt/Hole/VirtualMachines/images/debian.iso"
        request.key = "-----BEGIN OPENSSH PRIVATE KEY-----"
        request.mode = "cloud"
        XCTAssertThrowsError(try request.change())
        request.mode = "iso"
        let change = try request.change()
        XCTAssertFalse(String(decoding: try XCTUnwrap(change.input), as: UTF8.self).contains(request.key))
        XCTAssertTrue(change.detail.contains(request.poolPath))
        for name in ["", "../disk", "-option", "foo bar", "foo\n", String(repeating: "a", count: 64)] {
            request.name = name
            XCTAssertThrowsError(try request.change())
        }
    }
}
