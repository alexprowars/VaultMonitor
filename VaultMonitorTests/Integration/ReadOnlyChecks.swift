import XCTest
@testable import VaultMonitor

extension ConnectionTests {
    @MainActor func testReadOnlySSHAndSFTP() async throws {
        let dir = try SocketDirectory()
        let (fixture, fields) = try await startFixture(in: dir)
        defer { fixture.stop() }
        let server = Server(name: "ReadOnly", host: "127.0.0.1", user: NSUserName(),
                            port: try XCTUnwrap(Int(fields[1])), keyID: UUID(), readOnly: true)
        let profile = SavedServer(server)
        XCTAssertEqual(profile.value, server)
        let connection = try await SSHSession.open(profile.value, privateKey: Data(contentsOf: URL(filePath: fields[0] + "/client")),
                                                   passphrase: "test-passphrase", trustFile: URL(filePath: dir.path + "/known_hosts")) {
            $0.fingerprint == fields[2]
        }
        let model = Workspace(session: connection)
        defer { model.shutdown() }
        let response = try await connection.read("printf connected")
        XCTAssertEqual(response, "connected")
        let databases = model.sections.databases
        for monitor: any DatabaseMonitor in [databases.mysql, databases.postgres, databases.redis] {
            await monitor.load(on: connection, revision: model.refreshID)
            let target = try XCTUnwrap(monitor.diagnosis.value?.target, monitor.listingError ?? "")
            model.propose { try monitor.startDatabase(target, revision: model.refreshID) }
            XCTAssertNil(model.pendingChange)
            XCTAssertEqual(model.error, tr("This connection is read only."))
            model.error = nil
        }
        let history = try await MonitorRequest(series: "host", period: .day).send(connection)
        XCTAssertEqual(history.hours, 24)
        do {
            _ = try await connection.execute("printf connected")
            XCTFail("Unclassified command sent")
        } catch { XCTAssertEqual(error.localizedDescription, tr("This connection is read only.")) }
        do {
            _ = try await connection.execute(RemoteTool.python(.web), input: JSONEncoder().encode(WebRequest(action: "backup")))
            XCTFail("Write request sent")
        } catch { XCTAssertEqual(error.localizedDescription, tr("This connection is read only.")) }
        model.propose { RemoteChange(title: "Test", detail: "", command: "printf connected") }
        XCTAssertNil(model.pendingChange)
        XCTAssertEqual(model.error, tr("This connection is read only."))
        model.newTab()
        model.setTerminalDocked(true)
        XCTAssertFalse(model.terminalDocked)
        let sftp = try SFTP(connection)
        let folder = try sftp.canonical(".")
        _ = try sftp.list(folder)
        XCTAssertThrowsError(try sftp.open(folder + "/blocked", writing: true))
        XCTAssertThrowsError(try sftp.mkdir(folder + "/blocked"))
        XCTAssertThrowsError(try sftp.remove(folder + "/blocked", directory: false))
        sftp.stop()
        model.shutdown()
        try await finishFixture(fixture)
    }
}
