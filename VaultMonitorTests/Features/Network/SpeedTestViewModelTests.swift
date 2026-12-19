import XCTest
@testable import VaultMonitor

final class SpeedTestViewModelTests: XCTestCase {
    @MainActor private final class Client: SpeedTestClient {
        var port: SpeedTestPort = .iperf
        var tests: [SpeedTest] = []
        var conflict = false

        func check(_ port: Int) async -> SpeedTestPort { self.port }
        func run(_ test: SpeedTest) async throws -> Double {
            tests.append(test)
            if conflict { throw SpeedTestPort.Conflict() }
            return test.download ? 80 : 40
        }
    }

    @MainActor func testReuseListenerAndInvalidateResultsOnPortChange() async {
        let client = Client()
        let model = SpeedTestViewModel()
        await model.checkPort(using: client)
        model.toggle()
        XCTAssertTrue(model.running)
        XCTAssertFalse(model.confirm)
        await model.measure(using: client)
        XCTAssertEqual(client.tests.map(\.temporary), [false, false])
        XCTAssertEqual(client.tests.map(\.download), [false, true])
        XCTAssertEqual(model.download, 80)
        XCTAssertEqual(model.upload, 40)
        XCTAssertFalse(model.running)
        model.port = "5202"
        XCTAssertNil(model.upload)
        XCTAssertNil(model.download)
        XCTAssertEqual(model.plan, .blocked)
    }

    @MainActor func testListenerRequiresConsentAndStopsOnPortConflict() async {
        let client = Client()
        client.port = .free
        let model = SpeedTestViewModel()
        await model.checkPort(using: client)
        model.toggle()
        XCTAssertTrue(model.confirm)
        await model.measure(using: client)
        XCTAssertTrue(client.tests.isEmpty)
        model.startTemporary()
        client.port = .occupied("nginx")
        client.conflict = true
        await model.measure(using: client)
        XCTAssertEqual(client.tests.map(\.temporary), [true])
        XCTAssertNotNil(model.issue)
        XCTAssertFalse(model.running)
        model.existingOnly = true
        model.toggle()
        XCTAssertFalse(model.running)
        XCTAssertEqual(model.plan, .blocked)
    }
}
