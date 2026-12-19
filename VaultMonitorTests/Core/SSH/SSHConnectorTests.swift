import XCTest
@testable import VaultMonitor

final class SSHConnectorTests: XCTestCase {
    @MainActor func testCancelPromptAndStartAgain() async throws {
        let trust = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let connector = SSHConnector(configFile: nil, trustFile: trust)
        let server = Server(name: "Test", host: "test.invalid", keyID: UUID())
        for mode: SSHConnector.Mode in [.manual, .reconnect(previousBoot: "old")] {
            connector.start(server, encrypted: true, mode: mode) { _ in
                XCTFail("Cancelled prompts must not deliver sessions or errors.")
            }
            for _ in 0..<100 where connector.unlock == nil { await Task.yield() }
            XCTAssertEqual(connector.unlock?.id, server.id)
            if case .reconnect = mode { XCTAssertEqual(connector.recovery?.reboot, true) }
            connector.cancel()
            for _ in 0..<100 where connector.connecting != nil { await Task.yield() }
            XCTAssertNil(connector.connecting)
            XCTAssertNil(connector.unlock)
            XCTAssertNil(connector.verifyHost)
            XCTAssertNil(connector.recovery)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: trust.path))
    }
}
