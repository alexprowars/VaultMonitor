import XCTest
@testable import VaultMonitor

final class VMPCITests: XCTestCase {
    private func guest(off: Bool = true, auto: Bool = false) throws -> VMGuest {
        try JSONDecoder().decode(VMGuest.self, from: Data("""
        {"id":"017fd297-0ae9-450d-bdeb-12481d869ce1","stamp":"token","name":"lab","state":"\(off ? "off" : "running")",
         "boot":1,"active":\(!off),"persistent":true,"auto":\(auto),"serial":true,"cpu":2,"memory":2048,
         "networks":[],"disks":[],"pciGuest":true}
        """.utf8))
    }

    private func group(owner: String = "", managed: Bool = false, reason: String = "",
                       live: Bool = false, token: String = "current") -> VMPCIGroup {
        let gpu = VMPCIMember(slot: "0000:01:00.0", name: "Test GPU", kind: "gpu", code: "1234:1111",
                              driver: "vfio-pci", reason: reason)
        let audio = VMPCIMember(slot: "0000:01:00.1", name: "HD Audio", kind: "media", code: "8086:293e",
                                driver: "snd_hda_intel", reason: "")
        return VMPCIGroup(id: "group", token: token, reason: reason, owner: owner, ownerName: "lab", number: 42,
                          managed: managed, live: live, members: [gpu, audio])
    }

    func testEligibilityChecksVMAndHostState() throws {
        let vm = try guest()
        let card = group()
        let supported = VMPCIInventory(status: "", groups: [card])
        XCTAssertTrue(card.canAssign(to: vm, support: supported))
        XCTAssertFalse(card.canAssign(to: try guest(off: false), support: supported))
        XCTAssertFalse(card.canAssign(to: try guest(auto: true), support: supported))
        for status in ["iommu", "unsafe", "kvm", "backend", "load", "vfio", "permission", "unknown"] {
            let info = VMPCIInventory(status: status, groups: [card])
            XCTAssertNotNil(info.message)
            XCTAssertFalse(card.canAssign(to: vm, support: info))
        }
        for reason in ["network", "boot", "storage", "usb", "system", "busy", "display", "external", "changed"] {
            XCTAssertFalse(group(reason: reason).canAssign(to: vm, support: supported))
        }
        XCTAssertFalse(group(owner: "other").canAssign(to: vm, support: supported))
    }

    func testRemoveOnlyOwnInactiveAssignmentsEvenWhenHardwareIsMissing() throws {
        let vm = try guest()
        let card = group(owner: vm.id, managed: true, reason: "changed")
        let info = VMPCIInventory(status: "iommu", groups: [card])
        XCTAssertNoThrow(try VMPCIRequest.change(.detachPCI, group: card, guest: vm, support: info))
        XCTAssertFalse(group(owner: vm.id, managed: false).canDetach(from: vm))
        XCTAssertFalse(group(owner: vm.id, managed: true, live: true).canDetach(from: vm))
        XCTAssertFalse(group(owner: "other", managed: true).canDetach(from: vm))
    }

    func testConfirmationShowsAllFunctionsAndBindsSelection() throws {
        let vm = try guest()
        let card = group()
        let info = VMPCIInventory(status: "", groups: [card])
        let change = try VMPCIRequest.change(.attachPCI, group: card, guest: vm, support: info)
        XCTAssertTrue(change.destructive)
        XCTAssertTrue(card.searchText.contains("snd_hda_intel"))
        for member in card.members {
            XCTAssertTrue(change.detail.contains(member.slot))
            XCTAssertTrue(change.detail.contains(member.name))
            XCTAssertFalse(change.command.contains(member.slot))
        }
        XCTAssertThrowsError(try VMPCIRequest.change(.attachPCI, group: group(token: "old"), guest: vm, support: info))
        XCTAssertThrowsError(try VMPCIRequest.change(.detachPCI, group: card, guest: vm, support: info))
    }
}
