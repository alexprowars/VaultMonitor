import XCTest
@testable import VaultMonitor

final class VMUSBTests: XCTestCase {
    private func guest(_ state: String = "running") throws -> VMGuest {
        try JSONDecoder().decode(VMGuest.self, from: Data("""
        {"id":"017fd297-0ae9-450d-bdeb-12481d869ce1","stamp":"token","name":"lab","state":"\(state)",
         "boot":1,"active":\(state != "off"),"persistent":true,"auto":false,"serial":true,"cpu":2,"memory":2048,
         "networks":[],"disks":[],"usbReady":true,"usbSaved":0,"usbAssigned":false}
        """.utf8))
    }

    private func device(owner: String = "", live: Bool = false, saved: Bool = false,
                        reason: String = "", managed: Bool = true, input: Bool = false) -> VMUSBDevice {
        VMUSBDevice(id: String(repeating: "a", count: 32), token: "verified", name: "USB Device", port: "2-1.3",
                    code: "1234:abcd", family: input ? "input" : "other", speed: "480", owner: owner,
                    ownerName: owner.isEmpty ? "" : "guest", reason: reason, live: live, saved: saved,
                    managed: managed, input: input, hasSerial: false)
    }

    func testLiveAndFutureAssignmentsAreIndependent() throws {
        let vm = try guest()
        XCTAssertEqual(device().actions(for: vm), [.attachUSB, .rememberUSB])
        XCTAssertEqual(device(owner: vm.id, live: true).actions(for: vm), [.detachUSB, .rememberUSB])
        XCTAssertEqual(device(owner: vm.id, saved: true).actions(for: vm), [.attachUSB, .forgetUSB])
        XCTAssertEqual(device(owner: vm.id, live: true, saved: true).actions(for: vm), [.detachUSB, .forgetUSB])
        XCTAssertEqual(device().actions(for: try guest("off")), [.rememberUSB])
        XCTAssertEqual(device().actions(for: try guest("paused")), [])
    }

    func testMissingAndOccupiedDevices() throws {
        let vm = try guest()
        for reason in ["storage", "network", "missing", "external", "conflict", "unavailable"] {
            XCTAssertEqual(device(reason: reason).actions(for: vm), [])
        }
        XCTAssertEqual(device(owner: "someone-else", live: true).actions(for: vm), [])
        XCTAssertEqual(device(owner: vm.id, live: true, managed: false).actions(for: vm), [])
        XCTAssertEqual(device(owner: vm.id, saved: true, reason: "missing").actions(for: vm), [.forgetUSB])
        XCTAssertEqual(device(owner: vm.id, live: true, reason: "replug").actions(for: vm), [.detachUSB])
    }

    func testControllerAndLiveMigrationEligibility() throws {
        var vm = try guest("off")
        XCTAssertFalse(vm.usesUSB)
        XCTAssertThrowsError(try VMUSBRequest(.enableUSB, guest: vm).change(for: vm))
        vm.usbReady = false
        XCTAssertEqual(device().actions(for: vm), [])
        XCTAssertNoThrow(try VMUSBRequest(.enableUSB, guest: vm).change(for: vm))
        vm.usbSaved = 1
        XCTAssertTrue(vm.usesUSB)
        vm.usbSaved = 0
        vm.usbAssigned = true
        XCTAssertTrue(vm.usesUSB)
    }

    func testConfirmationAndRequestBinding() throws {
        let vm = try guest()
        let input = device(input: true)
        let request = VMUSBRequest(.attachUSB, guest: vm, device: input)
        let change = try request.change(for: vm, device: input)
        XCTAssertTrue(change.destructive)
        XCTAssertTrue(change.detail.contains(input.port))
        XCTAssertTrue(change.detail.contains(input.code))
        XCTAssertFalse(change.command.contains(input.name))
        let encoded = try JSONDecoder().decode([String: String].self, from: JSONEncoder().encode(request))
        XCTAssertEqual(encoded, ["op": "attachUSB", "id": vm.id, "stamp": vm.stamp, "ref": input.id, "token": input.token])
        XCTAssertThrowsError(try request.change(for: vm, device: device(reason: "storage")))
        XCTAssertThrowsError(try request.change(for: vm, device: device(owner: "other")))
    }

    @MainActor func testStartReportsSkippedDevicesOnly() throws {
        let change = try VMRequest(.start, guest("off")).change()
        XCTAssertNil(change.resultMessage?("{}"))
        XCTAssertNil(change.resultMessage?(#"{"usbSkipped":0}"#))
        XCTAssertNotNil(change.resultMessage?(#"{"usbSkipped":1}"#))
    }
}
