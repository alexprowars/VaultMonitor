import XCTest
import SwiftUI
import SwiftData
@testable import VaultMonitor

extension ConnectionTests {
    @MainActor func testClosedWindowPollsOnlyForMenuAndConfiguredWidgets() async throws {
        let dir = try SocketDirectory()
        let (fixture, fields) = try await startFixture(in: dir)
        defer { fixture.stop() }
        let server = Server(name: "Vault", host: "127.0.0.1", user: NSUserName(),
                            port: try XCTUnwrap(Int(fields[1])), keyID: UUID())
        let connection = try await SSHSession.open(server, privateKey: Data(contentsOf: URL(filePath: fields[0] + "/plain")),
                                                   trustFile: URL(filePath: dir.path + "/known_hosts")) {
            $0.fingerprint == fields[2]
        }
        let suite = "BackgroundMetrics-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let counter = URL(filePath: fields[0] + "/files/.dashboard-requests")
        let file = URL(filePath: dir.path + "/widgets/ServerSnapshot.json")
        var checks = 0
        let widgets = WidgetPublisher(file: { file }, reload: {}, hasWidgets: {
            checks += 1
            return defaults.bool(forKey: "testWidgetInstalled")
        })
        let owner = TestOwner()
        owner.allow = true
        let access = AppLock(defaults: defaults) { owner }
        let model = Workspace(session: connection, access: access, preferences: defaults, widgets: widgets)
        defer { model.shutdown() }
        defaults.set(1, forKey: Preferences.refreshKey)
        defaults.set(false, forKey: Preferences.menuKey)
        defaults.set(false, forKey: WidgetPublisher.key)
        let container = try ModelContainer(for: SavedServer.self, SSHKey.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let host = NSHostingView(rootView: AccessView().environment(model).modelContainer(container).defaultAppStorage(defaults))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 1280, height: 790), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await waitUntil("initial dashboard requests") { model.history.latest != nil && !model.sections.checkingSoftware }
        let foreground = try XCTUnwrap(model.history.latest)
        // Start counting after the SSH master and the foreground have finished their initial requests.
        try Data().write(to: counter)
        model.windowDidClose()
        window.orderOut(nil)
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertEqual(checks, 0)
        XCTAssertEqual(try Data(contentsOf: counter).count, 0, "Hidden views must stop foreground polling")
        XCTAssertTrue(connection.connected)

        model.windowDidOpen()
        host.layoutSubtreeIfNeeded()
        try await waitUntil("foreground monitoring to resume") { (model.history.latest?.date ?? .distantPast) > foreground.date }
        model.windowDidClose()
        window.contentView = nil
        let lastFullSample = try XCTUnwrap(model.history.latest)
        try Data().write(to: counter)
        model.windowDidOpen()
        defaults.set(true, forKey: WidgetPublisher.key)
        model.windowDidClose()
        try await waitUntil("WidgetKit check") { checks == 1 }
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(try Data(contentsOf: counter).count, 0)
        XCTAssertNil(ServerSnapshot.load(from: file))

        model.windowDidOpen()
        defaults.set(true, forKey: "testWidgetInstalled")
        model.windowDidClose()
        try await waitUntil("widget only") { ServerSnapshot.load(from: file) != nil }
        let snapshot = try XCTUnwrap(ServerSnapshot.load(from: file))
        XCTAssertEqual(snapshot.name, server.name)
        XCTAssertEqual(snapshot.cpu, 75)
        XCTAssertEqual(snapshot.speed, 300)
        XCTAssertEqual(try Data(contentsOf: counter).count, 1)
        XCTAssertEqual(model.history.latest?.date, lastFullSample.date, "A partial reading must not replace the full dashboard")

        model.windowDidOpen()
        widgets.clear()
        defaults.set(true, forKey: Preferences.menuKey)
        model.windowDidClose()
        try await waitUntil("shared sample") { model.backgroundMetrics.latest != nil && ServerSnapshot.load(from: file) != nil }
        XCTAssertEqual(model.backgroundMetrics.latest?.cpu, 75)
        XCTAssertEqual(model.backgroundMetrics.latest?.memoryPercent, 62.5)
        XCTAssertEqual(try Data(contentsOf: counter).count, 2, "Menu and widgets must share one request")
        try await waitUntil("next menu sample") { (try? Data(contentsOf: counter).count) == 3 }
        XCTAssertEqual(checks, 3, "WidgetKit must not be queried on every menu update")
        model.windowDidOpen()
        XCTAssertNil(model.backgroundMetrics.latest)
        try await Task.sleep(for: .milliseconds(1150))
        XCTAssertEqual(try Data(contentsOf: counter).count, 3, "No background loop may survive reopening")

        await access.authenticate(setting: true)
        model.windowDidClose()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(access.locked)
        XCTAssertNil(ServerSnapshot.load(from: file))
        XCTAssertNil(model.backgroundMetrics.latest)
        XCTAssertEqual(try Data(contentsOf: counter).count, 3, "Locking must suppress both consumers")
        XCTAssertTrue(model.session === connection && connection.connected)
        model.shutdown()
        try await finishFixture(fixture)
    }

    @MainActor func checkServerTools(_ connection: SSHSession) async throws {
        let pg = try await Postgres.parse(connection.execute(Postgres.client(), input: Data(Postgres.databases.utf8)), roles: false)
        XCTAssertEqual(pg.first?.name, "projects")
        let counts = try await Redis.counts(connection.execute(Redis.info))
        XCTAssertEqual(counts[0], 3)
        let scan = try await RedisPage(connection.execute(Redis.scan(0, cursor: 0, pattern: "")))
        XCTAssertEqual(scan.keys.count, 3)
        let interfaces = try await NetInterface.parse(connection.execute(NetInterface.command))
        XCTAssertEqual(interfaces.first?.received, 15000)
        let sockets = try await SocketRow.parse(connection.execute(SocketRow.command))
        for (port, expected) in [(5201, SpeedTestPort.iperf), (5202, .free), (5203, .hidden)] {
            let state = await SpeedTestPort.check(port, on: connection)
            XCTAssertEqual(state, expected)
        }
        XCTAssertEqual(sockets.first?.owners, ["sshd · 44"])
        let databases = try await Database.parse(connection.execute(Database.client, input: Data(Database.databases.utf8)), users: false)
        XCTAssertEqual(databases.first?.size, 1048576)
        let users = try await Database.parse(connection.execute(Database.client, input: Data(Database.users.utf8)), users: true)
        XCTAssertEqual(users.first?.protected, true)
        let logins = try await SSHLogin.parse(connection.execute(SSHLogin.command))
        XCTAssertEqual(logins.map(\.accepted), [false, true])
        let bans = try await Fail2Ban(connection.execute(Fail2Ban.status("sshd")))
        XCTAssertEqual(bans.blocked.first?.id, "192.0.2.3")
        let update = try await ImageUpdate.parse(connection.execute(ImageUpdate.command("mysql:8.4")))
        XCTAssertEqual(update, .available)
    }

    @MainActor func checkMonitoring(_ connection: SSHSession) async throws {
        let diskText = try await connection.execute(DiskRecord.command)
        let disk = try XCTUnwrap(try DiskRecord.parse(diskText).first)
        let report = try await SMARTReport(connection.execute(disk.smartCommand()))
        XCTAssertEqual(report.passed, true)
        let mounts = try await MountRecord.parse(connection.execute(MountRecord.command))
        XCTAssertEqual(mounts.first?.target, "/")
        let accounts = try await Accounts(connection.execute(Accounts.command))
        XCTAssertEqual(accounts.users.count, 3)
        let timers = try await TimerRecord.parse(connection.execute(TimerRecord.command))
        XCTAssertEqual(timers.first?.id, "backup.timer")
        let schedule = try await Crontab.read(on: connection)
        let change = try schedule.change(CronJob(id: -1, schedule: "@hourly", command: "echo 'one two'", enabled: true))
        let echo = try await connection.execute(change.command, input: change.input)
        XCTAssertEqual(echo, "# weekly\n@weekly /opt/backup\n@hourly echo 'one two'\n")
        let stats = try await DockerSample.parse(connection.execute(Debian.dockerStats))
        XCTAssertEqual(stats.first?.cpu, 13.12)
        for section in [DockerSection.images, .volumes, .networks] {
            let objects = try await DockerResource.parse(connection.execute(section.list), section: section)
            XCTAssertEqual(objects.count, 1)
        }
        let log = LiveLog()
        let stream = Task { await log.follow(.journal("mysql.service"), errors: false, on: connection) }
        do {
            defer { stream.cancel() }
            try await waitUntil("initial journal entries", timeout: .seconds(3)) {
                log.rows.count >= 2 || log.error != nil
            }
            XCTAssertEqual(log.rows.count, 2, log.error ?? "first records not streamed")
            XCTAssertTrue(log.running, "The log must arrive while journalctl is still running")
        }
        await stream.value
        XCTAssertFalse(log.running)
        XCTAssertNil(log.error)
        await log.follow(.journal(nil), errors: true, on: connection)
        XCTAssertEqual(log.rows.map(\.priority), [3])
        await log.follow(.container(id: "0123456789ab", name: "mysql"), errors: false, on: connection)
        XCTAssertEqual(log.rows.first?.message, "Service started")
        XCTAssertNotNil(log.rows.first?.date)
    }

    @MainActor func checkDashboardRequests(_ connection: SSHSession, baseline: String, work: String) async throws {
        let name = "DashboardRequests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let counter = URL(filePath: work).appending(path: "files/.dashboard-requests")
        try Data().write(to: counter)
        defer { try? FileManager.default.removeItem(at: counter) }
        let workspace = Workspace(session: connection, preferences: defaults)
        workspace.sections.software.value = try ServerSoftware("ID=debian\ntool=docker\nVM_SOFTWARE_END")
        let vm = workspace.sections.dashboard
        vm.history.value = [try Reading(baseline)]
        let dashboard = DashboardView(connection: connection, vm: vm).environment(workspace)
        let host = NSHostingView(rootView: dashboard)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 680),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        await Task.yield()
        vm.layouts.begin(.server)
        vm.layouts.update {
            $0.widgets = DashboardKind.allCases.map(DashboardWidget.init)
            $0.widgets += [.services, .docker, .machines, .power].map(DashboardWidget.init)
        }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(try Data(contentsOf: counter).count, 0)
        try vm.layouts.save()
        host.layoutSubtreeIfNeeded()
        try await waitUntil("one feed for each summary") {
            workspace.sections.serviceSummary.records.updated != nil &&
                workspace.sections.docker.containers.updated != nil
        }
        XCTAssertEqual(try Data(contentsOf: counter).count, 2)
        XCTAssertNil(vm.machines.updated)
        XCTAssertNil(vm.agent.updated)
        workspace.sections.software.value = try ServerSoftware(
            "ID=debian\ntool=docker\ntool=python3\ntool=libvirt-socket\npkg=python3-libvirt\nVM_SOFTWARE_END")
        host.layoutSubtreeIfNeeded()
        try await waitUntil("one inventory for both VM widgets") { vm.machines.updated != nil }
        XCTAssertEqual(vm.machines.value?.guests.count, 2)
        XCTAssertEqual(vm.machines.value?.usage.count, 1)
        XCTAssertEqual(try Data(contentsOf: counter).count, 3)
        vm.layouts.begin(.server)
        vm.layouts.update { $0.widgets.removeAll { $0.kind.isTable } }
        try vm.layouts.save()
        workspace.refreshID = UUID()
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(try Data(contentsOf: counter).count, 3)

        // All five charts and both power widgets use a single host report.
        vm.history.value = [try Reading(baseline + "\nagentHistory 1\nuptime 9000")]
        host.layoutSubtreeIfNeeded()
        try await waitUntil("shared agent history") { !vm.recent.isEmpty }
        XCTAssertEqual(vm.agent.value?.response.history?.powerSensors.map(\.label), ["package-0"])
        XCTAssertEqual(try Data(contentsOf: counter).count, 4)
        vm.layouts.begin(.server)
        vm.layouts.update { $0.widgets.removeAll { $0.kind.chart != nil || $0.kind == .power } }
        try vm.layouts.save()
        host.layoutSubtreeIfNeeded()
        await Task.yield()
        vm.layouts.begin(.server)
        vm.layouts.update {
            var extra = DashboardWidget(.memoryChart)
            extra.period = .minute
            $0.widgets += [extra, DashboardWidget(.memoryChart), DashboardWidget(.iops)]
        }
        try vm.layouts.save()
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(vm.recent.isEmpty)
        XCTAssertEqual(try Data(contentsOf: counter).count, 4)
    }

    @MainActor func checkDashboard(connection: SSHSession, baseline: String) async throws {
        let feed = Feed<[Reading]>()
        let latest = try Reading(baseline)
        feed.value = [latest]
        let container = try ModelContainer(for: SavedServer.self, SSHKey.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        for (scheme, size) in [(ColorScheme.dark, CGSize(width: 1280, height: 790)),
                               (ColorScheme.light, LayoutMetrics.minimumWindowSize)] {
            let workspace = Workspace(session: connection)
            let previousLanguage = Localization.shared.selection.language
            Localization.shared.select(scheme == .dark ? .en : .ru)
            defer { workspace.terminal.active.shell.stop(); Localization.shared.select(previousLanguage) }
            let dashboard = WindowLayout {
                TerminalSplit(connection: connection, latest: latest) {
                    DashboardView(connection: connection, vm: DashboardViewModel(history: feed))
                }
            }
                .environment(workspace).modelContainer(container).frame(width: size.width, height: size.height)
                .environment(\.colorScheme, scheme)
                .environment(\.useLiquidGlass, size.width > LayoutMetrics.minimumWindowSize.width)
            let host = NSHostingView(rootView: dashboard)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                                  backing: .buffered, defer: false)
            window.contentView = host
            defer { window.contentView = nil }
            host.wantsLayer = true
            host.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
            host.frame = NSRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            workspace.setTerminalDocked(true)
            try await waitUntil("docked terminal") { workspace.terminal.active.shell.view != nil }
            let terminal = try XCTUnwrap(workspace.terminal.active.shell.view)
            try await waitUntil("terminal prompt") {
                String(decoding: terminal.getBufferAsData(), as: UTF8.self).contains("PTY attached")
            }
            // A hidden test window receives no display ticks. Run the normal layout pass
            // after the SSH reply so SwiftTerm updates its drawing snapshot.
            terminal.setFrameSize(terminal.frame.size)
            let viewport = try XCTUnwrap(terminal.terminalContentSnapshot(region: .viewport))
            XCTAssertTrue(viewport.rows.contains { $0.text.contains("PTY attached") })
            let background = try XCTUnwrap(terminal.layer?.backgroundColor)
            XCTAssertTrue(background == terminal.nativeBackgroundColor.cgColor)
            XCTAssertEqual(terminal.nativeBackgroundColor.brightnessComponent > 0.5, scheme == .light)
            workspace.inspect(.service(ServiceRow(id: "mysql.service", activeState: "active", substate: "running",
                                                  changedAt: 5000, canStart: true, canStop: true)))
            await Task.yield()
            host.layoutSubtreeIfNeeded()
            XCTAssertTrue(workspace.terminal.active.shell.view === terminal)
            XCTAssertTrue(terminal.isDescendant(of: host))
        }
    }
}
