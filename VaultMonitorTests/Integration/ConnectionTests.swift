import XCTest
import SwiftUI
import SwiftData
@testable import VaultMonitor

final class ConnectionTests: XCTestCase {
    /// Real OpenSSH transport, private test identities and a localhost-only fixture.
    /// The server's forced command returns fixed Debian data and cannot run arbitrary commands.
    @MainActor
    private func startFixture(in dir: SocketDirectory) async throws -> (Command, [Substring]) {
        let root = URL(filePath: dir.path)
        let fixtures = root.appending(path: "Integration")
        try FileManager.default.copyItem(at: TestProject.root.appending(path: "Integration"), to: fixtures)
        let script = fixtures.appending(path: "loopback.sh")
        let fixture = try Command("/bin/bash", [script.path, dir.path], keepInput: true)
        let info = URL(filePath: dir.path + "/ready")
        let clock = SuspendingClock()
        let deadline = clock.now.advanced(by: .seconds(60))
        while !FileManager.default.fileExists(atPath: info.path) {
            guard clock.now < deadline else {
                fixture.stop()
                throw Failure("Local SSH fixture did not start in 60 seconds")
            }
            if !fixture.process.isRunning {
                let failure = try await fixture.result()
                throw Failure(failure.error + failure.output)
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        let fields = try String(contentsOf: info, encoding: .utf8).split(separator: "\n")
        guard fields.count == 3 else { throw Failure("Invalid SSH fixture") }
        return (fixture, fields)
    }

    @MainActor
    private func finishFixture(_ fixture: Command) async throws {
        // EOF asks the fixture to stop sshd and remove its temporary keys.
        // Wait for that cleanup before XCTest tears down the host process.
        let input = try XCTUnwrap(fixture.process.standardInput as? Pipe)
        try input.fileHandleForWriting.close()
        let result = try await fixture.result(timeout: 10)
        XCTAssertEqual(result.code, 0, result.error)
    }

    @MainActor
    func testSystemSSHWorkspaceLoginFromAliasAlone() async throws {
        let dir = try SocketDirectory()
        let (fixture, fields) = try await startFixture(in: dir)
        defer { fixture.stop() }
        let config = URL(filePath: dir.path + "/config")
        let trust = URL(filePath: dir.path + "/known_hosts")
        let text = """
        Host debian-test
          HostName 127.0.0.1
          User \(NSUserName())
          Port \(fields[1])
          IdentityFile "\(fields[0])/client"
          IdentitiesOnly yes
          IdentityAgent none
        """
        try text.write(to: config, atomically: true, encoding: .utf8)
        let suite = "ReconnectTests-\(UUID().uuidString)"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let model = Workspace(configFile: config, trustFile: trust, preferences: prefs)
        defer { model.shutdown() }
        model.page = .servers
        let server = try Server(host: "debian-test").prepared(portText: "", imported: false)
        XCTAssertTrue(server.user.isEmpty)
        XCTAssertNil(server.port)
        XCTAssertNil(server.keyID)
        model.request(server, encrypted: false)
        for _ in 0..<120 {
            if model.connector.verifyHost != nil || model.connector.connecting == nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let key = try XCTUnwrap(model.connector.verifyHost, model.error ?? "Expected host verification")
        XCTAssertEqual(key.fingerprint, String(fields[2]))
        XCTAssertEqual(key.server.host, "127.0.0.1")
        model.connector.answerTrust(key.fingerprint == fields[2])
        for _ in 0..<120 {
            if model.connector.unlock != nil || model.connector.connecting == nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(model.connector.unlock?.id, server.id, model.error ?? "")
        model.connector.answerPassphrase("test-passphrase")
        for _ in 0..<120 {
            if model.connector.connecting == nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNil(model.error)
        XCTAssertNil(model.connector.unlock)
        XCTAssertEqual(model.page, .dashboard)
        let session = try XCTUnwrap(model.session)
        XCTAssertEqual(session.server.name, "debian-test")
        XCTAssertEqual(session.server.host, "127.0.0.1")
        XCTAssertEqual(session.server.user, NSUserName())
        XCTAssertEqual(session.server.port, Int(fields[1]))
        XCTAssertEqual(session.server.id, server.id)
        let result = try await session.execute("printf connected")
        XCTAssertEqual(result, "connected")

        // The forced command appends one dot on every real round trip.
        let counter = "vault-test-read-counter"
        let initial = try await session.read(counter, cacheFor: 60)
        let repeated = try await session.read(counter, cacheFor: 60)
        let independent = try await session.execute(counter)
        XCTAssertEqual(initial, ".")
        XCTAssertEqual(repeated, initial)
        XCTAssertEqual(independent, "..")
        model.refreshID = UUID()
        let refreshed = try await session.read(counter, cacheFor: 60)
        XCTAssertEqual(refreshed, "...")

        let originalModels = model.sections
        originalModels.packages.query = "nginx"
        originalModels.network.section = .firewall
        originalModels.network.firewall.port = "8080"
        originalModels.web.section = .ssl
        originalModels.web.certificates.domains = "draft.invalid"
        originalModels.web.nginx.domain = "draft.invalid"
        originalModels.files.remote.add("/tmp/test")
        // Losing the transport must preserve the alias and request an encrypted key again.
        session.close()
        await model.watch(session)
        XCTAssertNotNil(model.connector.recovery)
        for _ in 0..<160 where model.connector.unlock == nil && model.connector.connecting != nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(model.connector.unlock?.id, server.id, model.error ?? "")
        model.connector.answerPassphrase("test-passphrase")
        for _ in 0..<120 where model.connector.connecting != nil { try await Task.sleep(for: .milliseconds(50)) }
        let restored = try XCTUnwrap(model.session, model.error ?? "")
        XCTAssertFalse(restored === session)
        XCTAssertFalse(model.sections === originalModels)
        XCTAssertTrue(model.sections.packages.query.isEmpty)
        XCTAssertEqual(model.sections.network.section, .interfaces)
        XCTAssertTrue(model.sections.network.firewall.port.isEmpty)
        XCTAssertEqual(model.sections.web.section, .nginx)
        XCTAssertTrue(model.sections.web.certificates.domains.isEmpty)
        XCTAssertTrue(model.sections.web.nginx.domain.isEmpty)
        XCTAssertEqual(model.files.remote.tabs.count, 1)
        XCTAssertEqual(restored.profile.host, "debian-test")
        XCTAssertNil(model.connector.verifyHost)
        XCTAssertNil(model.connector.recovery)
        let answer = try await restored.execute("printf connected")
        XCTAssertEqual(answer, "connected")
        let newSessionRead = try await restored.read(counter, cacheFor: 60)
        XCTAssertEqual(newSessionRead, "....")
        // The loopback server uses a fixed ForceCommand. It only creates a
        // marker in its temporary directory, never invokes a power utility.
        guard restored.server.host == "127.0.0.1", restored.server.port == Int(fields[1]) else {
            return XCTFail("Expected the local test fixture")
        }
        prefs.set(false, forKey: "autoReconnect")
        try await model.power(.reboot, on: restored)
        restored.close()
        await model.watch(restored)
        XCTAssertEqual(model.connector.recovery?.reboot, true)
        for _ in 0..<160 where model.connector.unlock == nil && model.connector.connecting != nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        model.connector.answerPassphrase("test-passphrase")
        for _ in 0..<120 where model.connector.connecting != nil { try await Task.sleep(for: .milliseconds(50)) }
        let booted = try XCTUnwrap(model.session, model.error ?? "")
        XCTAssertNotNil(model.operationResult)
        booted.close()
        await model.watch(booted)
        XCTAssertNil(model.session)
        XCTAssertNil(model.connector.connecting)
        XCTAssertNotNil(model.error)
        model.shutdown()
        try await finishFixture(fixture)
    }

    @MainActor
    func testPanelsAndInteractiveTerminal() async throws {
        let dir = try SocketDirectory()
        let (fixture, fields) = try await startFixture(in: dir)
        defer { fixture.stop() }
        let data = try Data(contentsOf: URL(filePath: fields[0] + "/client"))
        let expected = fields[2]
        let server = Server(name: "Vault", host: "127.0.0.1", user: NSUserName(),
                            port: try XCTUnwrap(Int(fields[1])), keyID: UUID())

        let connection = try await SSHSession.open(server, privateKey: data, passphrase: "test-passphrase",
                                                   trustFile: URL(filePath: dir.path + "/known_hosts")) {
            $0.fingerprint == expected
        }
        defer { connection.close() }
        async let snapshot = connection.execute(Debian.snapshot)
        async let processes = connection.execute(Debian.processes)
        async let packages = connection.execute(Debian.packages)
        async let containers = connection.execute(Debian.containers)
        let output = try await (snapshot, processes, packages, containers)
        XCTAssertEqual(try Reading(output.0).host, "test-host")
        XCTAssertEqual(ProcessRow.parse(output.1).first?.name, "nginx")
        XCTAssertEqual(try PackageRow.parse(output.2).first?.update, "3.2")
        XCTAssertEqual(try ContainerRow.parse(output.3).first?.state, "running")
        let services = try await connection.execute(Debian.services)
        XCTAssertEqual(ServiceRow.parse(services).count, 4)

        let work = String(fields[0])
        try await checkFiles(connection, work: work)
        try await checkTransfers(connection, work: work)
        try await checkExternalFiles(connection, work: work)
        try await checkServerTools(connection)
        try await checkMonitoring(connection)
        try await checkDashboard(connection: connection, baseline: output.0)

        let suite = "VaultMonitorTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let auth = TestOwner()
        auth.allow = true
        let access = AppLock(defaults: defaults) { auth }
        await access.authenticate(setting: true)
        let workspace = Workspace(session: connection, access: access)
        try await checkDocumentEditor(workspace, connection: connection)
        try await checkNewPanels(workspace, connection: connection)
        workspace.files.local.current.navigate(work + "/local")
        let shell = workspace.terminal.active.shell
        defer { workspace.shutdown() }
        let container = try ModelContainer(for: SavedServer.self, SSHKey.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let app = AccessView().environment(workspace).modelContainer(container).frame(width: 1280, height: 790)
        let host = NSHostingView(rootView: app)
        host.frame = NSRect(x: 0, y: 0, width: 1280, height: 790)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        func layout() async throws {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(130))
            host.layoutSubtreeIfNeeded()
        }
        try await layout()
        XCTAssertNil(shell.view, "Connecting should not automatically open an interactive session")
        workspace.setTerminalDocked(true)
        try await layout()
        let view = try XCTUnwrap(shell.view)
        func buffer() -> String { String(decoding: view.getBufferAsData(), as: UTF8.self) }
        for _ in 0..<80 {
            if buffer().contains("PTY attached") || shell.finished { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(buffer().contains("PTY attached"), buffer())
        let pinnedHeight = view.frame.height
        XCTAssertGreaterThan(pinnedHeight, 80)
        XCTAssertLessThan(pinnedHeight, 300)
        XCTAssertEqual(view.font.pointSize, CGFloat(Preferences.fontSize(UserDefaults.standard.integer(forKey: Preferences.fontKey))))
        let original = workspace.terminal.active
        workspace.newTab()
        try await layout()
        let second = workspace.terminal.active
        XCTAssertNotNil(second.shell.view)
        XCTAssertFalse(second.shell.view === view)
        workspace.openShell(in: try XCTUnwrap(try ContainerRow.parse(output.3).first))
        try await layout()
        let containerTab = workspace.terminal.active
        let containerView = try XCTUnwrap(containerTab.shell.view)
        func containerBuffer() -> String { String(decoding: containerView.getBufferAsData(), as: UTF8.self) }
        for _ in 0..<60 {
            if containerBuffer().contains("container PTY") || containerTab.shell.finished { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(containerBuffer().contains("container PTY"), containerBuffer())
        XCTAssertEqual(workspace.terminal.tabs.count, 3)
        let previousLanguage = Localization.shared.selection.language
        defer { Localization.shared.select(previousLanguage) }
        for choice in [AppLanguage.en, .ru] {
            Localization.shared.select(choice)
            try await layout()
            XCTAssertTrue(workspace.session === connection)
            XCTAssertTrue(workspace.terminal.active.shell.view === containerView)
            XCTAssertTrue(containerView.isDescendant(of: host))
            XCTAssertEqual(workspace.terminal.tabs.map(\.id), [original.id, second.id, containerTab.id])
            XCTAssertTrue(containerBuffer().contains("container PTY"))
            XCTAssertTrue(buffer().contains("PTY attached"))
            XCTAssertFalse(shell.finished)
        }
        Localization.shared.select(previousLanguage)
        workspace.closeTab(second.id)
        XCTAssertNil(second.shell.view)
        XCTAssertTrue(workspace.terminal.active.shell.view === containerView)
        workspace.terminal.select(original.id)
        try await layout()
        XCTAssertTrue(workspace.terminal.active.shell.view === view)
        XCTAssertTrue(view.isDescendant(of: host))
        workspace.terminal.select(containerTab.id)
        try await layout()
        containerView.send(txt: "ping\r")
        for _ in 0..<60 {
            if containerTab.shell.finished { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(containerBuffer().contains("container pong"), containerBuffer())
        workspace.closeTab(containerTab.id)
        try await layout()
        XCTAssertTrue(workspace.terminal.active.shell.view === view)
        XCTAssertFalse(shell.finished)
        workspace.lock()
        try await layout()
        XCTAssertTrue(workspace.access.locked)
        XCTAssertFalse(view.isDescendant(of: host))
        XCTAssertTrue(connection.connected)
        XCTAssertFalse(shell.finished)
        await access.authenticate()
        try await layout()
        XCTAssertFalse(workspace.access.locked)
        XCTAssertTrue(view.isDescendant(of: host))
        XCTAssertTrue(workspace.terminal.active.shell.view === view)
        let stale = try Crontab(text: "# outdated\n").change(CronJob(id: -1, schedule: "@hourly", command: "true", enabled: true))
        workspace.apply(stale, on: connection)
        for _ in 0..<60 {
            if !workspace.changing { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(workspace.error, tr("The schedule changed on the server. Refresh the list and try editing again."))
        workspace.error = nil
        for page in [Page.processes, .services, .docker, .users, .cron, .storage, .samba, .logs, .packages, .servers, .files, .network, .databases, .web, .security, .dashboard] {
            workspace.page = page
            try await layout()
            if [.users, .cron, .storage, .samba, .logs, .docker, .files, .network, .databases, .web, .security].contains(page) {
                try await Task.sleep(for: .milliseconds(360))
                host.layoutSubtreeIfNeeded()
                if page == .files {
                    XCTAssertEqual(workspace.files.local.current.rows.count, 2)
                    XCTAssertEqual(workspace.files.remote.current.rows.count, 2)
                    XCTAssertEqual(workspace.files.remote.current.rows.last?.name, "site.conf")
                    func tables(_ node: NSView) -> [NSTableView] {
                        if let table = node as? NSTableView { return [table] }
                        return node.subviews.flatMap { tables($0) }
                    }
                    let panes = tables(host).filter { $0.numberOfColumns == 3 }
                    XCTAssertEqual(panes.count, 2)
                    for pane in panes {
                        XCTAssertEqual(pane.numberOfRows, 2)
                        let cell = pane.view(atColumn: 0, row: 0, makeIfNecessary: true)
                        XCTAssertNotNil(cell)
                    }
                    let delegates = panes.compactMap { $0.dataSource as? FileTable.Coordinator }
                    let local = try XCTUnwrap(delegates.first { !$0.owner.remote })
                    let remote = try XCTUnwrap(delegates.first { $0.owner.remote })
                    let board = NSPasteboard.withUniqueName()
                    defer { board.releaseGlobally() }
                    let finderFile = URL(filePath: work + "/finder name 2.conf")
                    XCTAssertTrue(board.writeObjects([finderFile as NSURL]))
                    XCTAssertTrue(remote.enqueue(from: nil, pasteboard: board, folder: work + "/files"))
                    let queue = local.owner.queue
                    let upload = try XCTUnwrap(queue.active)
                    queue.toggle(upload)
                    remote.dragged = remote.owner.rows.filter { $0.name == "site.conf" }
                    XCTAssertTrue(local.enqueue(from: remote, pasteboard: board, folder: work + "/local"))
                    XCTAssertFalse(remote.enqueue(from: remote, pasteboard: board, folder: work + "/files"))
                    XCTAssertEqual(queue.pending, 2)
                    try await layout()
                    try capture(host, terminal: view, name: "Transfers")
                    queue.toggle(upload)
                    for _ in 0..<200 {
                        if queue.pending == 0 { break }
                        try await Task.sleep(for: .milliseconds(30))
                    }
                    XCTAssertTrue(queue.jobs.allSatisfy { $0.status == .finished })
                    for path in ["/local/site.conf", "/files/finder name 2.conf"] {
                        XCTAssertEqual(try String(contentsOfFile: work + path, encoding: .utf8), "server { listen 443; }\n")
                    }
                    try await layout()
                }
                try capture(host, terminal: view, name: "Panel-\(page.rawValue)")
                if page == .network {
                    workspace.sections.network.section = .speed
                    try await layout()
                    try capture(host, terminal: view, name: "Panel-iperf3")
                    workspace.sections.network.section = .firewall
                    try await layout()
                    try capture(host, terminal: view, name: "Panel-Firewall")
                } else if page == .web {
                    workspace.sections.web.section = .ssl
                    try await layout()
                    try capture(host, terminal: view, name: "Panel-SSL")
                }
            }
            XCTAssertTrue(view.isDescendant(of: host), page.rawValue)
            XCTAssertTrue(workspace.terminal.active.shell.view === view)
            XCTAssertEqual(view.frame.height, pinnedHeight, accuracy: 1)
        }
        workspace.page = .processes
        try await layout()
        workspace.page = .terminal
        try await layout()
        XCTAssertGreaterThan(view.frame.height, pinnedHeight * 2)
        workspace.setTerminalDocked(true)
        try await layout()
        XCTAssertEqual(workspace.page, .processes)
        XCTAssertEqual(view.frame.height, pinnedHeight, accuracy: 1)
        workspace.setTerminalDocked(false)
        try await layout()
        XCTAssertFalse(view.isDescendant(of: host))
        XCTAssertFalse(shell.finished)
        workspace.page = .packages
        workspace.setTerminalDocked(true)
        try await layout()
        XCTAssertTrue(view.isDescendant(of: host))
        XCTAssertTrue(shell.view === view)
        XCTAssertTrue(buffer().contains("PTY attached"), buffer())
        view.send(txt: "ping\r")
        for _ in 0..<80 {
            if shell.finished { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(buffer().contains("pong from fixture"), buffer())
        XCTAssertEqual(shell.exitCode, 0)
        XCTAssertTrue(connection.connected)
        workspace.shutdown()
        XCTAssertNil(shell.view)
        XCTAssertFalse(workspace.terminalDocked)
        try await finishFixture(fixture)
    }
}
