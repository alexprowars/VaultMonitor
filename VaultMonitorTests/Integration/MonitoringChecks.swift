import XCTest
import SwiftUI
import SwiftData
@testable import VaultMonitor

extension ConnectionTests {
    @MainActor func checkServerTools(_ connection: SSHSession) async throws {
        let php = try await PHPInstallation.parse(connection.execute(PHPInstallation.command))
        XCTAssertEqual(php.first?.modules.count, 4)
        let pg = try await Postgres.parse(connection.execute(Postgres.client(), input: Data(Postgres.databases.utf8)), roles: false)
        XCTAssertEqual(pg.first?.name, "projects")
        let counts = try await Redis.counts(connection.execute(Redis.info))
        XCTAssertEqual(counts[0], 3)
        let scan = try await RedisPage(connection.execute(Redis.scan(0, cursor: 0, pattern: "")))
        XCTAssertEqual(scan.keys.count, 3)
        let compose = try await ComposeProject.parse(connection.execute(ComposeProject.list))
        XCTAssertEqual(compose.first?.name, "vault")
        let env = try await EnvironmentField.parse(connection.execute(ContainerDeployment.environment("0123456789ab")))
        XCTAssertEqual(env.first?.key, "LANG")
        let interfaces = try await NetInterface.parse(connection.execute(NetInterface.command))
        XCTAssertEqual(interfaces.first?.received, 15000)
        let sockets = try await SocketRow.parse(connection.execute(SocketRow.command))
        for (port, expected) in [(5201, SpeedTestPort.iperf), (5202, .free), (5203, .hidden)] {
            let state = await SpeedTestPort.check(port, on: connection)
            XCTAssertEqual(state, expected)
        }
        XCTAssertEqual(sockets.first?.owners, ["sshd · 44"])
        let ufw = try await UFW(connection.execute(UFW.command))
        XCTAssertEqual(ufw.rules.count, 2)
        let databases = try await Database.parse(connection.execute(Database.client, input: Data(Database.databases.utf8)), users: false)
        XCTAssertEqual(databases.first?.size, 1048576)
        let users = try await Database.parse(connection.execute(Database.client, input: Data(Database.users.utf8)), users: true)
        XCTAssertEqual(users.first?.protected, true)
        let nginx = try await NginxInventory(connection.execute(NginxInventory.command))
        XCTAssertEqual(nginx.sites.first?.enabled, true)
        XCTAssertEqual(nginx.folders, ["dev", "dev/shop", "empty", "prod"])
        XCTAssertEqual(nginx.sites.first { $0.id == "prod/site.conf" }?.link, "production/web.conf")
        XCTAssertEqual(nginx.sites.first { $0.id == "dev/shop/api.conf" }?.link, "dev-shop-api.conf")
        let certificates = try await Certificate.parse(connection.execute(Certificate.command))
        XCTAssertNotNil(certificates.first?.expires)
        let logins = try await SSHLogin.parse(connection.execute(SSHLogin.command))
        XCTAssertEqual(logins.map(\.accepted), [false, true])
        let jails = try await Fail2Ban.jails(connection.execute(Fail2Ban.command))
        XCTAssertEqual(jails, ["sshd"])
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
        for _ in 0..<60 {
            if log.rows.count >= 2 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(log.rows.count, 2, log.error ?? "first records not streamed")
        XCTAssertTrue(log.running, "The log must arrive while journalctl is still running")
        stream.cancel()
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
        var readings = [Reading]()
        var idle = 0, rx = 0, tx = 0
        let now = Date()
        for i in 0...100 {
            let wave = sin(Double(i) * 0.41) * 3 + cos(Double(i) * 0.92) * 2
            let spike = (i % 39 == 9 ? 15 : i % 17 == 4 ? 6 : 0)
            idle += 83 - Int(wave) - spike
            rx += (90 + Int(wave * 3) + spike * 5) * 3072
            tx += (29 + Int(wave) + spike) * 3072
            let sample = baseline + """

            cpu \(1000+i*100) \(500+idle)
            cpu0 \(500+i*100) \(300+idle)
            cpu1 \(500+i*100) \(340+i*45)
            cpu2 \(500+i*100) \(330+i*65)
            cpu3 \(500+i*100) \(310+i*26)
            io-sda \(4000+i*6291456) \(3000+i*1572864)
            uptime \(153245+i*3)
            net \(1000000+rx) \(2000000+tx)
            """
            readings.append(try Reading(sample, previous: readings.last, date: now.addingTimeInterval(Double(i-100) * 3)))
        }
        feed.value = readings
        let container = try ModelContainer(for: SavedServer.self, SSHKey.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        for (scheme, size) in [(ColorScheme.light, CGSize(width: 1280, height: 790)),
                               (ColorScheme.dark, CGSize(width: 1280, height: 790)),
                               (ColorScheme.light, LayoutMetrics.minimumWindowSize)] {
            let workspace = Workspace(session: connection)
            let previousLanguage = Localization.shared.selection.language
            Localization.shared.select(scheme == .dark ? .en : .ru)
            defer { workspace.terminal.active.shell.stop(); Localization.shared.select(previousLanguage) }
            let dashboard = WindowLayout {
                TerminalSplit(connection: connection, latest: readings.last) {
                    if workspace.page == .storage {
                        StorageView(connection: connection, vm: workspace.sections.storage)
                    } else {
                        DashboardView(connection: connection, vm: DashboardViewModel(history: feed))
                    }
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
            try await Task.sleep(for: .milliseconds(500))
            try capture(host, name: "Overview-\(scheme)-\(Int(size.width))")
            workspace.page = .storage
            let storage = workspace.sections.storage
            for _ in 0..<60 {
                if storage.disks.value != nil && storage.units.value != nil { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(storage.visibleDiskGroups.count, 3)
            XCTAssertNotNil(storage.units.value, storage.units.error ?? "")
            try capture(host, name: "Storage-\(scheme)-\(Int(size.width))")
            workspace.page = .dashboard
            workspace.setTerminalDocked(true)
            try await Task.sleep(for: .milliseconds(500))
            host.layoutSubtreeIfNeeded()
            let terminal = try XCTUnwrap(workspace.terminal.active.shell.view)
            for _ in 0..<80 {
                if String(decoding: terminal.getBufferAsData(), as: UTF8.self).contains("PTY attached") { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            // A hidden test window receives no display ticks. Run the normal layout pass
            // after the SSH reply so SwiftTerm updates its drawing snapshot.
            terminal.setFrameSize(terminal.frame.size)
            let viewport = try XCTUnwrap(terminal.terminalContentSnapshot(region: .viewport))
            XCTAssertTrue(viewport.rows.contains { $0.text.contains("PTY attached") })
            let background = try XCTUnwrap(terminal.layer?.backgroundColor)
            XCTAssertTrue(background == terminal.nativeBackgroundColor.cgColor)
            XCTAssertEqual(terminal.nativeBackgroundColor.brightnessComponent > 0.5, scheme == .light)
            try capture(host, terminal: terminal, name: "Dock-\(scheme)-\(Int(size.width))")
            workspace.inspect(.service(ServiceRow(id: "mysql.service", activeState: "active", substate: "running",
                                                  changedAt: 5000, canStart: true, canStop: true)))
            try await Task.sleep(for: .milliseconds(550))
            host.layoutSubtreeIfNeeded()
            XCTAssertTrue(workspace.terminal.active.shell.view === terminal)
            try capture(host, terminal: terminal, name: "Inspector-\(scheme)-\(Int(size.width))")
        }
    }
}
