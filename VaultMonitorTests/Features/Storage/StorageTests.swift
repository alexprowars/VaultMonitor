import XCTest
@testable import VaultMonitor

final class StorageTests: XCTestCase {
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
            let input = try XCTUnwrap(row.change(autostart:boot).input)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: input) as? [String:Any])
            XCTAssertEqual(json["operation"] as? String,operation)
            XCTAssertEqual((json["unit"] as? [String:Any])?["where"] as? String,"/mnt/data")
        }
        let request = PartitionRequest(device:"sdc1",uuid:"a1-b2",filesystem:"ext4",path:"/mnt/data",unmount:false,readOnly:true,method:"automount")
        let input = try XCTUnwrap(request.change().input)
        XCTAssertTrue(String(decoding:input,as:UTF8.self).contains("automount"))
    }
}
