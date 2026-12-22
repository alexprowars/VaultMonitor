import XCTest
@testable import VaultMonitor

final class VNCKeyboardTests: XCTestCase {
    func testRowsAndPrintableKeys() {
        let rows = [VNCKey.numbers, VNCKey.top, VNCKey.home, VNCKey.bottom, VNCKey.spaceRow]
        for row in rows {
            XCTAssertEqual(row.reduce(0.0) { $0 + $1.width }, 15, accuracy: 0.001)
        }
        let keys = (rows + [[.esc, .up], VNCKey.functions, VNCKey.controls, VNCKey.upperNav, VNCKey.lowerNav, VNCKey.arrows])
            .flatMap { $0 }
        XCTAssertEqual(Set(keys.map(\.code)).count, 87)
        XCTAssertEqual(keys.count, 87)
        let symbols = keys.map(\.symbol) + keys.compactMap { $0.shifted?.utf8.first.map(Int.init) }
        XCTAssertEqual(Set(symbols.filter { $0 < 128 }), Set(32...126))
        XCTAssertEqual(VNCKey.functions.map(\.symbol), Array(0xffbe...0xffc9))
        XCTAssertEqual(Set(keys.compactMap(\.russian)).count, 33)
    }

    func testModifiersAreOneShotAndMayBeCancelledOrSentTogether() {
        var keyboard = VNCKeyboard()
        let shift = VNCKey.bottom[0]
        XCTAssertTrue(keyboard.press(.alt).isEmpty)
        XCTAssertTrue(keyboard.press(.ctrl).isEmpty)
        XCTAssertTrue(keyboard.press(.alt).isEmpty)
        XCTAssertTrue(keyboard.press(shift).isEmpty)
        XCTAssertTrue(keyboard.shifted)
        let key = VNCKey.home[1]
        let strokes = keyboard.press(key)
        XCTAssertEqual(strokes.map(\.code), ["ControlLeft", "ShiftLeft", "KeyA"])
        XCTAssertEqual(strokes.map(\.symbol), [0xffe3, 0xffe1, 65])
        XCTAssertTrue(keyboard.modifiers.isEmpty)
        XCTAssertEqual(keyboard.press(key).map(\.symbol), [97])
        _ = keyboard.press(shift)
        XCTAssertEqual(keyboard.press(VNCKey.numbers[1]).last?.symbol, 33)
        _ = keyboard.press(.alt)
        _ = keyboard.press(shift)
        XCTAssertEqual(keyboard.takeModifiers().map(\.code), ["AltLeft", "ShiftLeft"])
        XCTAssertTrue(keyboard.takeModifiers().isEmpty)
    }

    func testBackoffIsBoundedAndShortConnectionsDoNotResetIt() {
        var plan = VNCRetries()
        let now = ContinuousClock.now
        for seconds in [1, 2, 4, 8, 15, 30] {
            plan.connected(at: now)
            XCTAssertEqual(plan.next(at: now + .seconds(3)), seconds)
        }
        XCTAssertNil(plan.next(at: now + .seconds(100)))
        plan.connected(at: now)
        XCTAssertEqual(plan.next(at: now + .seconds(10)), 1)
    }

    func testReconnectRequiresOriginalVMAndCanFollowAReassignedPort() throws {
        func inventory(id: String = "same", name: String = "debian", kind: String = "vnc",
                       active: Bool = true, port: Int = 5900) throws -> VMInventory {
            let json = """
            {"machines":[{"id":"\(id)","stamp":"token-\(port)","name":"\(name)","state":"running","boot":1,
            "active":\(active),"persistent":true,"auto":false,"serial":true,"cpu":2,"memory":1024,
            "display":{"kind":"\(kind)","port":\(port)},"disks":[],"networks":[]}],
            "networks":[],"pools":[],"files":[],"mounts":[],"bridges":[],"snapshots":[],"backups":[],"jobs":[],"templates":[],
            "writable":true,"root":false,"kvm":true,"timestamp":1}
            """
            return try JSONDecoder().decode(VMInventory.self, from: Data(json.utf8))
        }
        let destination = try VNCDestination(inventory().machines[0])
        let updated = try destination.machine(in: inventory(port: 5912))
        XCTAssertEqual(updated.display?.port, 5912)
        XCTAssertEqual(updated.stamp, "token-5912")
        for changed in try [inventory(id: "different"), inventory(name: "different"), inventory(kind: "spice"),
                            inventory(active: false), inventory(port: 22), inventory(port: 99999)] {
            XCTAssertThrowsError(try destination.machine(in: changed))
        }
    }
}
