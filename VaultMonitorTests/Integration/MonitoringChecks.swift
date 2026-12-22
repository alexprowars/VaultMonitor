import XCTest
import SwiftUI
import SwiftData
@testable import VaultMonitor

extension ConnectionTests {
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
