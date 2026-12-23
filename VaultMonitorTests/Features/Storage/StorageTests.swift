import XCTest
@testable import VaultMonitor

final class StorageTests: XCTestCase {
    private func partition(_ mounts: [String]) -> DiskRecord {
        DiskRecord(id: "/sdb/sdb1", name: "sdb1", device: "sdb1", type: "part", filesystem: "ext4",
                   model: "", size: 2_000_000_000_000, depth: 1, mounts: mounts, uuid: "2f74-9a65")
    }

    private func unit(_ suffix: String, status: String = "active", device: String = "/dev/sdb1") -> MountUnit {
        let name = "mnt-media." + suffix
        let source = suffix == "automount" ? "" : device
        return MountUnit(name: name, what: source, device: source, file: "/etc/systemd/system/" + name,
                         boot: "enabled", status: status, location: "/mnt/media", loaded: true)
    }

    @MainActor func testPendingUnmountTracksDeviceAndUnitChanges() throws {
        let vm = StorageViewModel()
        let disk = partition(["/mnt/media"])
        vm.disks.value = [disk]
        vm.units.value = [unit("mount")]
        let action = try XCTUnwrap(vm.partitionActions(for: disk).first)
        let pending = try vm.change(action, for: disk)
        XCTAssertTrue(pending.isAvailable())
        vm.units.value = [unit("mount", status: "inactive")]
        XCTAssertFalse(pending.isAvailable())
        vm.units.value = [unit("mount")]
        vm.disks.value = [partition([])]
        XCTAssertFalse(pending.isAvailable())
        vm.disks.value = []
        XCTAssertFalse(pending.isAvailable())
    }

    @MainActor func testDirectUnmountUsesOnlyTheSelectedPathAndActiveTrigger() throws {
        let vm = StorageViewModel()
        vm.units.value = [unit("automount"), unit("mount")]
        let actions = vm.partitionActions(for: partition(["/mnt/media", "/srv/archive", "/mnt/media"]))
        XCTAssertEqual(actions.map(\.id), ["/mnt/media", "/srv/archive"])
        for action in actions {
            let change = try action.change()
            XCTAssertTrue(change.destructive)
            XCTAssertTrue(change.detail.contains(action.id))
            XCTAssertTrue(change.detail.contains("/dev/sdb1"))
            let input = try change.pythonRequest(.partition)
            let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: input) as? [String:Any])
            XCTAssertEqual(body["unmount"] as? Bool, true)
            XCTAssertEqual(body["path"] as? String, action.id)
            let units = try XCTUnwrap(body["units"] as? [[String:Any]])
            let names = units.compactMap { $0["name"] as? String }
            XCTAssertEqual(names, action.id == "/mnt/media" ? ["mnt-media.automount", "mnt-media.mount"] : [])
            for name in names { XCTAssertTrue(change.detail.contains(name)) }
        }
        XCTAssertEqual(vm.mounts, 0)
    }

    @MainActor func testUnitRemountAndStaleOrProtectedUnmount() throws {
        let vm = StorageViewModel()
        let mounted = partition(["/mnt/media"])
        vm.units.value = [unit("mount", status: "inactive"), unit("automount")]
        let start = try XCTUnwrap(vm.partitionActions(for: partition([])).first)
        let input = try start.change().pythonRequest(.partition)
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: input) as? [String:Any])
        XCTAssertEqual(body["operation"] as? String, "start")
        XCTAssertEqual((body["unit"] as? [String:Any])?["name"] as? String, "mnt-media.mount")
        XCTAssertThrowsError(try vm.partitionActions(for: mounted)[0].change())
        vm.units.value = [unit("mount", device: "/dev/sda1")]
        XCTAssertThrowsError(try vm.partitionActions(for: mounted)[0].change())
        vm.units.value = [unit("mount"), unit("automount", status: "inactive")]
        let stop = try vm.partitionActions(for: mounted)[0].change()
        XCTAssertTrue(stop.detail.contains("mnt-media.mount"))
        XCTAssertFalse(stop.detail.contains("mnt-media.automount"))
        let root = try XCTUnwrap(vm.partitionActions(for: partition(["/"])).first)
        XCTAssertFalse(root.available)
        XCTAssertThrowsError(try root.change())
    }

    @MainActor func testDiskGroupsKeepTheirRootsWhenOnlyPartitionsMatch() throws {
        let vm = StorageViewModel()
        vm.disks.value = try DiskRecord.parse("""
        {"blockdevices":[
          {"name":"sda","kname":"sda","children":[{"name":"sda1","kname":"sda1","fstype":"ext4"}]},
          {"name":"sdb","kname":"sdb","children":[{"name":"sdb1","kname":"sdb1","fstype":"ext4"}]}
        ]}
        """)
        XCTAssertEqual(vm.visibleDiskGroups.map { $0.rows.map(\.name) }, [["sda", "sda1"], ["sdb", "sdb1"]])
        let allIDs = vm.visibleDiskGroups.flatMap(\.rows).map(\.id)
        XCTAssertEqual(allIDs, ["/sda", "/sda/sda1", "/sdb", "/sdb/sdb1"])
        XCTAssertTrue(vm.visibleDiskGroups.compactMap(\.title).isEmpty)
        vm.query = "EXT4"
        XCTAssertEqual(vm.visibleDiskGroups.map(\.id), ["/sda", "/sdb"])
        XCTAssertEqual(vm.visibleDiskGroups.map { $0.rows.map(\.name) }, [["sda1"], ["sdb1"]])
        XCTAssertEqual(vm.visibleDiskGroups.flatMap(\.rows).map(\.id), [allIDs[1], allIDs[3]])
        XCTAssertEqual(vm.visibleDiskGroups.compactMap(\.title), ["/dev/sda", "/dev/sdb"])
        vm.query = "sdb1"
        XCTAssertEqual(vm.visibleDiskGroups.map(\.id), ["/sdb"])
        XCTAssertEqual(vm.visibleDiskGroups.first?.title, "/dev/sdb")
    }

    func testMountUnitCommandsFollowSupportedStates() throws {
        for state in ["active", "inactive", "failed", "activating"] {
            let item = unit("mount", status: state)
            XCTAssertEqual(item.canStartOrStop, state != "activating")
            XCTAssertEqual(item.startStopTitle, state == "active" ? tr("Stop") : tr("Start"))
            if item.canStartOrStop {
                let change = try item.change(autostart: false)
                XCTAssertEqual(change.title, item.startStopTitle + " · " + item.name + "?")
                XCTAssertEqual(change.destructive, state == "active")
            } else {
                XCTAssertThrowsError(try item.change(autostart: false))
            }
            XCTAssertTrue(item.canEnable)
            XCTAssertTrue(try item.change(autostart: true).title.contains(item.bootAction))
        }
    }

    func testDisksMountsAndSMART() throws {
        let disks = try DiskRecord.parse(#"{"blockdevices":[{"name":"sda","type":"disk","kname":"sda","size":"32768","children":[{"name":"sda1","type":"part","kname":"sda1","mountpoints":["/","/home",null]}]}]}"#)
        XCTAssertEqual(disks.map(\.depth), [0, 1])
        XCTAssertEqual(disks.first?.size, 32768)
        XCTAssertTrue(try disks[0].smartCommand().contains("/dev/sda"))
        XCTAssertThrowsError(try disks[1].smartCommand())
        XCTAssertEqual(disks.last?.mounts, ["/", "/home"])
        let malformed = try DiskRecord.parse(#"{"blockdevices":[{"name":"x","type":"disk","kname":"../sda"}]}"#)
        XCTAssertThrowsError(try malformed[0].smartCommand())
        let mounts = try MountRecord.parse(#"{"filesystems":[{"target":"/","source":"/dev/sda1","fstype":"ext4","size":"1024","used":128,"avail":800}]}"#)
        XCTAssertEqual(mounts.first?.available, 800)
        let report = try SMARTReport(#"{"smart_status":{"passed":false},"temperature":{"current":38},"nvme_smart_health_information_log":{"media_errors":10}}"#)
        XCTAssertEqual(report.passed, false)
        XCTAssertEqual(report.fields.count, 2)
        XCTAssertThrowsError(try SMARTReport(#"{"smartctl":{"messages":[{"string":"Permission denied"}]}}"#))
    }

    func testMountUnitGuardsAndSelection() throws {
        for path in ["/","/boot/efi","/etc/test","/var/log","/mnt/../etc","//home/test","/mnt/data\n","/home","/dev/pts"] {
            XCTAssertFalse(PartitionRequest.allowed(path),path)
        }
        for path in ["/data","/srv/media","/mnt/Big Disk"] { XCTAssertTrue(PartitionRequest.allowed(path)) }
        let raw = #"{"name":"mnt-data.automount","what":"","where":"/mnt/data","device":"","boot":"disabled","loaded":true,"status":"inactive","file":"/etc/systemd/system/mnt-data.automount"}"#
        let row = try JSONDecoder().decode(MountUnit.self,from:Data(raw.utf8))
        for (boot,operation) in [(true,"enable"),(false,"start")] {
            let input = try row.change(autostart:boot).pythonRequest(.partition)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: input) as? [String:Any])
            XCTAssertEqual(json["operation"] as? String,operation)
            XCTAssertEqual((json["unit"] as? [String:Any])?["where"] as? String,"/mnt/data")
        }
        let request = PartitionRequest(device:"sdc1",uuid:"a1-b2",filesystem:"ext4",path:"/mnt/data",unmount:false,readOnly:true,method:"automount")
        let input = try request.change().pythonRequest(.partition)
        XCTAssertTrue(String(decoding:input,as:UTF8.self).contains("automount"))
    }
}
