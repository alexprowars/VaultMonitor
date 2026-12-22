import XCTest
@testable import VaultMonitor

extension ConnectionTests {
    /// Only the first server can forward, and only to the second fixture.
    /// Both use independent host keys, client identities and forced commands.
    @MainActor func testGuestSSHThroughHost() async throws {
        let hostDir = try SocketDirectory()
        let guestDir = try SocketDirectory()
        let (guestFixture, target) = try await startFixture(in: guestDir)
        defer { guestFixture.stop() }
        let port = try XCTUnwrap(UInt16(target[1]))
        let (hostFixture, jump) = try await startFixture(in: hostDir, displayPort: port)
        defer { hostFixture.stop() }
        let server = Server(name: "Vault", host: "127.0.0.1", user: NSUserName(),
                            port: try XCTUnwrap(Int(jump[1])), keyID: UUID())
        let hostKey = try Data(contentsOf: URL(filePath: jump[0] + "/plain"))
        let session = try await SSHSession.open(server, privateKey: hostKey,
            trustFile: URL(filePath: hostDir.path + "/known_hosts")) { $0.fingerprint == jump[2] }
        defer { session.close() }
        let inventory = try await VMRequest(.inventory).send(session, as: VMInventory.self)
        let guest = try XCTUnwrap(inventory.machines.first(where: \.running))
        let offline = try XCTUnwrap(inventory.machines.first(where: \.off))
        let ips = try await VMSSHLookup(guest, detect: true).resolve(on: session)
        XCTAssertEqual(ips, ["192.168.122.5", "fd00::1234"])
        let suite = "GuestSSH-\(UUID().uuidString)"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let trust = URL(filePath: guestDir.path + "/guest keys")
        let identity = UUID(), encrypted = UUID()
        let privateKey = try Data(contentsOf: URL(filePath: target[0] + "/plain"))
        let lockedKey = try Data(contentsOf: URL(filePath: target[0] + "/client"))
        let controller = VMSSHController(preferences: prefs, trustFile: trust) { id in
            if id == encrypted { return lockedKey }
            guard id == identity else { throw Failure("Wrong guest identity") }
            return privateKey
        }
        let model = Workspace(session: session, preferences: prefs, guestSSH: controller)
        defer { model.shutdown() }
        model.sections.vm.feed.value = inventory
        let hostTab = model.terminal.active
        let normal = try VMSSHLaunch(profile: VMSSHProfile(user: "debian"), guestID: guest.id,
                                     detected: ips, session: session, trustFile: trust, agent: nil)
        XCTAssertEqual(normal.arguments.last, "192.168.122.5")
        let proxy = try XCTUnwrap(normal.arguments.first { $0.hasPrefix("ProxyCommand=") })
        XCTAssertTrue(proxy.contains("192.168.122.5:22"))
        XCTAssertTrue(proxy.contains("ProxyCommand=/usr/bin/false"))
        XCTAssertTrue(normal.arguments.contains("StrictHostKeyChecking=ask"))
        XCTAssertTrue(normal.arguments.contains("ForwardAgent=no"))
        XCTAssertFalse(normal.arguments.contains("-L"))
        controller.connect(offline, in: model)
        XCTAssertNil(controller.connecting)
        XCTAssertNil(controller.editor)
        controller.connect(guest, in: model)
        XCTAssertEqual(controller.editor?.guest.id, guest.id)
        XCTAssertTrue(controller.editor?.profile.user.isEmpty == true)
        XCTAssertNil(hostTab.shell.view)
        let profile = VMSSHProfile(user: NSUserName(), port: Int(port), address: "127.0.0.1", keyID: identity)
        // Verify a separate, SFTP-only master with the same proxy route.
        // Keep the terminal's first-use test independent.
        let filesTrust = URL(filePath: guestDir.path + "/file keys")
        let filesSSH = VMSSHController(preferences: prefs, trustFile: filesTrust) { _ in privateKey }
        do {
            let unexpected = try await filesSSH.openSFTP(guest, profile: profile, host: session, phrase: nil) { prompt, _ in
                XCTAssertEqual(prompt, .trust(String(target[2])))
                return nil
            }
            unexpected.close()
            XCTFail("An untrusted guest connected")
        } catch is CancellationError {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: filesTrust.path))
        let files = try await filesSSH.openSFTP(guest, profile: profile, host: session, phrase: nil) { prompt, endpoint in
            XCTAssertEqual(prompt, .trust(String(target[2])))
            XCTAssertEqual(endpoint, profile.endpoint("127.0.0.1"))
            return "yes"
        }
        let home = try await FileStore.perform(files) { try $0.list(".") }
        XCTAssertEqual(home.path, target[0] + "/files")
        XCTAssertNotEqual(home.path, jump[0] + "/files")
        files.close()
        try controller.save(profile, for: guest, host: server.id)
        controller.editor = nil
        controller.connect(guest, in: model)
        controller.connect(guest, in: model)
        try await waitUntil("SSH via host") { controller.connecting == nil }
        XCTAssertNil(controller.editor?.message)
        XCTAssertEqual(model.terminal.tabs.count, 2)
        XCTAssertTrue(model.terminalDocked)
        let tab = model.terminal.active
        XCTAssertEqual(tab.shell.guest?.id, guest.id)
        XCTAssertEqual(tab.shell.endpoint, "\(NSUserName())@127.0.0.1:\(port)")
        let view = try XCTUnwrap(tab.shell.view, controller.editor?.message ?? "")
        func buffer() -> String { String(decoding: view.getBufferAsData(), as: UTF8.self) }
        try await waitUntil("SSH fingerprint prompt") { buffer().contains("yes/no") || tab.shell.finished }
        let compact = buffer().filter { !$0.isWhitespace }
        XCTAssertTrue(compact.contains(target[2]), buffer())
        guard compact.contains(target[2]) else { return }
        view.send(txt: "yes\r")
        try await waitUntil("Guest login") { buffer().contains("PTY attached") || tab.shell.finished }
        XCTAssertTrue(buffer().contains("PTY attached"), buffer())
        let trusted = try String(contentsOf: trust, encoding: .utf8)
        let alias = VMSSHLaunch.alias(host: server.id, guest: try XCTUnwrap(UUID(uuidString: guest.id)), port: Int(port))
        XCTAssertTrue(trusted.contains(alias))
        XCTAssertFalse(trusted.contains("127.0.0.1"))
        view.send(txt: "ping\r")
        try await waitUntil("Guest shell exit") { tab.shell.finished }
        XCTAssertTrue(buffer().contains("pong from fixture"))
        XCTAssertNil(hostTab.shell.view)
        tab.shell.start(on: session)
        XCTAssertTrue(tab.shell.view === view, "A guest tab cannot start a host shell")

        let launch = try await controller.prepare(guest, profile: profile, session: session, phrase: nil, service: .diagnose)
        let job = ShellController(guest: guest)
        job.startGuest(launch)
        try await waitUntil("SSH diagnostic command in guest only") { job.finished }
        let receipt = String(decoding: try XCTUnwrap(job.view).getBufferAsData(), as: UTF8.self)
        XCTAssertTrue(receipt.contains("Guest Agent diagnostics received"), receipt)
        XCTAssertEqual(job.exitCode, 0)
        XCTAssertNil(hostTab.shell.view)
        job.stop()

        controller.connect(guest, in: model, tab: tab.id)
        try await waitUntil("Restart guest terminal") { controller.connecting == nil }
        let again = try XCTUnwrap(tab.shell.view)
        XCTAssertFalse(again === view)
        XCTAssertEqual(model.terminal.tabs.count, 2)
        func againBuffer() -> String { String(decoding: again.getBufferAsData(), as: UTF8.self) }
        try await waitUntil("Guest automatic login") { againBuffer().contains("PTY attached") || tab.shell.finished }
        XCTAssertTrue(againBuffer().contains("PTY attached"), againBuffer())
        XCTAssertFalse(againBuffer().contains("yes/no"))
        model.closeTab(tab.id)
        XCTAssertNil(tab.shell.view)
        XCTAssertEqual(model.terminal.active.id, hostTab.id)
        var protected = profile
        protected.keyID = encrypted
        protected.encrypted = true
        try controller.save(protected, for: guest, host: server.id)
        controller.connect(guest, in: model)
        XCTAssertNil(controller.connecting)
        XCTAssertEqual(controller.editor?.profile.keyID, encrypted)
        controller.editor = nil
        controller.connect(guest, in: model, phrase: "test-passphrase")
        try await waitUntil("Encrypted guest key") { controller.connecting == nil }
        let protectedTab = model.terminal.active
        let protectedView = try XCTUnwrap(protectedTab.shell.view)
        try await waitUntil("Encrypted guest login") {
            String(decoding: protectedView.getBufferAsData(), as: UTF8.self).contains("PTY attached")
        }
        model.closeTab(protectedTab.id)
        try controller.save(profile, for: guest, host: server.id)
        // Simulate a replaced VM at the same endpoint. Key changes must stop login.
        let differentKey = try String(contentsOf: URL(filePath: jump[0] + "/host.pub"), encoding: .utf8)
        try (alias + " " + differentKey).write(to: trust, atomically: true, encoding: .utf8)
        controller.connect(guest, in: model)
        try await waitUntil("Changed guest key") { controller.connecting == nil }
        let refused = model.terminal.active
        try await waitUntil("Guest key rejected") { refused.shell.finished }
        let blocked = String(decoding: try XCTUnwrap(refused.shell.view).getBufferAsData(), as: UTF8.self)
        XCTAssertTrue(blocked.contains("HOST IDENTIFICATION HAS CHANGED"), blocked)
        do {
            let unexpected = try await controller.openSFTP(guest, profile: profile, host: session, phrase: nil) { _, _ in
                XCTFail("A changed host key cannot be accepted")
                return nil
            }
            unexpected.close()
            XCTFail("SFTP accepted a replaced guest")
        } catch let error as Failure {
            XCTAssertTrue(error.message.contains("SSH"), error.message)
        }
        XCTAssertFalse(blocked.contains("PTY attached"))
        model.closeTab(refused.id)
        controller.connect(guest, in: model)
        controller.cancel()
        await Task.yield()
        XCTAssertEqual(model.terminal.tabs.count, 1)
        XCTAssertTrue(session.connected)
        model.shutdown()
        try await finishFixture(hostFixture)
        try await finishFixture(guestFixture)
    }
}
