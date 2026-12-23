import XCTest
@testable import VaultMonitor

@MainActor
final class VMNavigationTests: XCTestCase {
    private func inventory(_ id: String = "one", stamp: String = "v1", state: String = "off") throws -> VMInventory {
        let json = """
        {"machines":[{"id":"\(id)","stamp":"\(stamp)","name":"build","state":"\(state)","boot":1,
        "active":\(state != "off"),"persistent":true,"auto":false,"serial":true,"cpu":2,"memory":1024,
        "disks":[],"networks":[]}],"networks":[],"pools":[],"files":[],"mounts":[],"bridges":[],"snapshots":[],
        "backups":[{"id":"a","guestID":"one","name":"old-name","stamp":"a","device":"sda","mount":"/","date":1,"bytes":42},
                   {"id":"b","guestID":"two","name":"build","stamp":"b","device":"sda","mount":"/","date":2,"bytes":42},
                   {"id":"legacy","name":"build","stamp":"c","device":"sda","mount":"/","date":0,"bytes":42}],
        "jobs":[{"id":"one","name":"old-name","stamp":"job1","mount":"/","hour":3},
                {"id":"two","name":"build","stamp":"job2","mount":"/","hour":4}],
        "templates":[],"writable":true,"root":true,"kvm":true,"timestamp":1}
        """
        return try JSONDecoder().decode(VMInventory.self, from: Data(json.utf8))
    }

    private func editor(in vm: VMViewModel) throws -> VMProcessorDraft {
        let data = try inventory()
        vm.feed.value = data
        vm.navigate(to: .processor, guestID: "one")
        let host = VMHostResources(stamp: "topology", hostModel: "", models: ["default"], cores: [],
                                   maximum: 8, unified: true, tc: true, controllers: ["cpu", "io", "memory"])
        let tuning = VMTuning(model: "default", disks: [.init(read: 32)], nics: [.init(send: 100)])
        let report = VMResourceInfo(host: host, locked: [], disks: ["vda"], nics: ["default"],
                                    editable: true, cpu: 2, memory: 1024, tuning: tuning)
        let edit = VMProcessorDraft(guest: try XCTUnwrap(vm.current), report: report)
        vm.processor = edit
        return edit
    }

    func testHierarchyCoversAllOldDestinationsAndUsesServerSections() {
        XCTAssertEqual(VMSection.hostTabs, [.machines, .storage, .networks, .templates, .backups])
        XCTAssertEqual(VMSection.storageTabs, [.storage, .images])
        XCTAssertEqual(VMGuestTab.allCases, [.overview, .console, .snapshots, .backups, .settings])
        let settings = VMSection.settingsGroups.flatMap(\.items)
        XCTAssertEqual(settings, [.general, .processor, .disks, .adapter, .usb, .pci, .display, .shares, .agent, .ssh])
        XCTAssertEqual(Set(settings), Set(VMSection.allCases.filter { $0.guestTab == .settings }))
        XCTAssertEqual(Set(VMSection.allCases.filter { $0.guestTab == nil }), Set(VMSection.hostTabs + [.images]))
        XCTAssertEqual(VMSection.guestBackups.inventorySection, "backups")
        for section in settings {
            let dedicated = [VMSection.usb, .pci, .shares, .agent].contains(section)
            XCTAssertEqual(section.inventorySection, dedicated ? section.rawValue : "machines")
        }
    }

    func testSwitchGuestPreservesPageAndSearchIsScopedToList() {
        let vm = VMViewModel()
        vm.query = "build"
        vm.navigate(to: .monitoring, guestID: "one")
        vm.show(.settings)
        XCTAssertEqual(vm.section, .processor)
        vm.navigate(to: .usb)
        XCTAssertEqual(vm.query, "")
        vm.query = "zigbee"
        vm.navigate(to: vm.section, guestID: "two")
        XCTAssertEqual(vm.selected, "two")
        XCTAssertEqual(vm.section, .usb)
        vm.show(.console)
        vm.show(.settings)
        XCTAssertEqual(vm.section, .usb)
        XCTAssertEqual(vm.query, "zigbee")
        vm.navigate(to: .machines)
        XCTAssertEqual(vm.query, "build")
    }

    func testRemovedGuestDoesNotSelectAnotherWithTheSameName() throws {
        let vm = VMViewModel()
        vm.navigate(to: .snapshots, guestID: "one")
        let data = try inventory("two")
        vm.feed.value = data
        vm.record(data)
        XCTAssertNil(vm.current)
        XCTAssertEqual(vm.selected, "one")
        vm.navigate(to: .machines)
        vm.record(data)
        XCTAssertEqual(vm.current?.id, "two")
    }

    func testHostArchiveKeepsAllCopiesAndGuestUsesOnlyUUID() throws {
        let data = try inventory()
        let guest = try XCTUnwrap(data.machines.first)
        XCTAssertEqual(data.backups(for: guest).map(\.id), ["a"])
        XCTAssertEqual(data.jobs(for: guest).map(\.id), ["one"])
        XCTAssertEqual(data.backups(for: nil).map(\.id), ["a", "b", "legacy"])
        XCTAssertEqual(data.jobs(for: nil).map(\.id), ["one", "two"])
    }

    func testDiscardCanBeCancelledForTabsSettingsBackAndMachinePicker() throws {
        let vm = VMViewModel()
        let edit = try editor(in: vm)
        edit.draft.memory = 4096
        for destination in [VMSection.machines, .console, .disks] {
            vm.navigate(to: destination)
            XCTAssertNotNil(vm.navigation.pending)
            vm.navigation.pending = nil
            XCTAssertEqual(vm.section, .processor)
            XCTAssertEqual(vm.processor?.draft.memory, 4096)
        }
        vm.navigate(to: .processor, guestID: "two")
        XCTAssertEqual(vm.selected, "one")
        let discard = try XCTUnwrap(vm.navigation.pending)
        discard()
        XCTAssertEqual(vm.selected, "two")
        XCTAssertNil(vm.processor)
    }

    func testProcessorValidationRetainsLimitsAndRejectsChangedGuest() throws {
        let vm = VMViewModel()
        let edit = try editor(in: vm)
        XCTAssertFalse(edit.dirty)
        edit.draft.cpu = 9
        XCTAssertThrowsError(try edit.change(in: vm))
        edit.draft.cpu = 4
        let request = try edit.validated()
        XCTAssertEqual(request.tuning.disks.first?.read, 32)
        XCTAssertEqual(request.tuning.nics.first?.send, 100)
        let change = try edit.change(in: vm)
        XCTAssertTrue(change.isAvailable())
        vm.feed.value = try inventory(state: "running")
        XCTAssertFalse(change.isAvailable())
        XCTAssertThrowsError(try edit.change(in: vm))
        vm.feed.value = try inventory(stamp: "v2")
        XCTAssertFalse(change.isAvailable())
        XCTAssertThrowsError(try edit.change(in: vm))
    }
}
