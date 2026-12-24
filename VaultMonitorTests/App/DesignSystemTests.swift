import SwiftUI
import XCTest
@testable import VaultMonitor

@MainActor
final class DesignSystemTests: XCTestCase {
    func testDiskUsageColorsAndWarningThreshold() throws {
        let cases: [(Double, Color, Bool)] = [
            (0, Palette.green, false), (36.5, Palette.green, false), (69.9, Palette.green, false),
            (70, Palette.yellow, false), (90, Palette.yellow, false),
            (90.1, Palette.red, true), (100, Palette.red, true), (105, Palette.red, true)
        ]
        for (used, tint, critical) in cases {
            let usage = try XCTUnwrap(DiskUsage(used: used, capacity: 100))
            XCTAssertEqual(usage.tint, tint, "\(used)%")
            XCTAssertEqual(usage.isCritical, critical, "\(used)%")
            XCTAssertEqual(usage.ratio, min(used / 100, 1))
        }
        XCTAssertNil(DiskUsage(used: nil, capacity: 100))
        XCTAssertNil(DiskUsage(used: 0, capacity: 0))
        XCTAssertNil(DiskUsage(used: 20, capacity: nil))
    }

    func testSensorSelectorFitsInsideTheChartHeader() {
        let previous = Localization.shared.selection.language
        defer { Localization.shared.select(previous) }
        let point = MonitorSample(date: .now, values: [])
        let cpu = SensorTrace(name: "CPU", values: [49])
        let power = SensorTrace(name: "W GPU", values: [35])
        let disk = SensorTrace(name: "Disk " + String(repeating: "nvme0n1", count: 10), values: [37])
        let chart = MonitorChart(symbol: "cpu", fields: [.cpu], samples: [point], step: 60000,
                                 period: .hour, end: point.date, highlighted: .constant(nil), iops: .constant(false)) {
            Text("CPU")
        }
        let size = NSHostingView(rootView: chart.frame(width: 360)).fittingSize
        for language in [AppLanguage.ru, .en] {
            Localization.shared.select(language)
            for traces in [[cpu], [cpu, power], [disk, cpu, power]] {
                let history = MonitorHistory(sensors: traces, now: point.time, step: 60000, points: [point])
                let sensor = SensorCharts(data: history, period: .hour, highlighted: .constant(nil))
                let host = NSHostingView(rootView: sensor.frame(width: size.width))
                XCTAssertEqual(host.fittingSize, size, "\(language) · \(traces.count)")
            }
        }
        let empty = MonitorHistory(now: point.time, step: 60000, points: [point])
        let sensor = SensorCharts(data: empty, period: .hour, highlighted: .constant(nil))
        XCTAssertEqual(NSHostingView(rootView: sensor).fittingSize.height, 0)
    }

    func testControlsFitTheStandardFieldAndRowHeights() {
        let controls = VStack(spacing: 0) {
            Text("Header").listRowSurface(header: true, height: LayoutMetrics.rowHeight)
            TextField("Field", text: .constant("")).formField()
            Button("Action") {}.buttonStyle(ActionStyle())
        }.frame(width: 240)
        let height = LayoutMetrics.tableHeaderHeight + LayoutMetrics.fieldHeight + LayoutMetrics.buttonHeight
        XCTAssertEqual(NSHostingView(rootView: controls).fittingSize.height, height, accuracy: 0.5)

        let row = NSHostingView(rootView: HStack(spacing: Spacing.tight) {
            IconButton("play.fill", tr("Start"), subject: "nginx") {}
            MoreMenu(subject: "nginx") { Text(tr("Logs")) }
        }.listRowSurface(header: false, height: LayoutMetrics.rowHeight))
        XCTAssertEqual(row.fittingSize.width, LayoutMetrics.rowActionsWidth(2), accuracy: 0.5)
        XCTAssertEqual(row.fittingSize.height, LayoutMetrics.rowHeight, accuracy: 0.5)
    }

    func testOverviewAndMonitoringUseTheSameSeriesColors() {
        for scheme in [ColorScheme.light, .dark] {
            var environment = EnvironmentValues()
            environment.colorScheme = scheme
            let pairs: [(Color, Color)] = [
                (DashboardKind.cpu.tint, MonitorField.cpu.tint), (DashboardKind.memory.tint, MonitorField.ram.tint),
                (DashboardKind.disk.tint, MonitorField.read.tint), (DashboardKind.network.tint, Color(nsColor: .systemTeal)),
                (MonitorField.cpu.tint, Color(nsColor: .systemBlue)),
                (MonitorField.ram.tint, Color(nsColor: .systemPurple)),
                (MonitorField.received.tint, Palette.green),
                (MonitorField.sent.tint, Palette.cyan)
            ]
            for (actual, expected) in pairs {
                XCTAssertEqual(actual.resolve(in: environment), expected.resolve(in: environment))
                XCTAssertNotEqual(actual, Palette.accent)
            }
        }
    }

    func testTrafficValuesHaveContrastAgainstTheTableInBothThemes() {
        for scheme in [ColorScheme.light, .dark] {
            var environment = EnvironmentValues()
            environment.colorScheme = scheme
            func luminance(_ color: Color) -> Float {
                let c = color.resolve(in: environment)
                return 0.2126 * c.linearRed + 0.7152 * c.linearGreen + 0.0722 * c.linearBlue
            }
            let surface = luminance(Palette.panel)
            for (series, system) in [(Palette.Chart.received, NSColor.systemGreen), (Palette.Chart.sent, NSColor.systemCyan)] {
                let text = luminance(series)
                let ratio = (max(text, surface) + 0.05) / (min(text, surface) + 0.05)
                XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(scheme) · \(system)")
                if scheme == .dark {
                    XCTAssertEqual(series.resolve(in: environment), Color(nsColor: system).resolve(in: environment))
                }
            }
        }
    }

    func testFailureTakesPrecedenceOverServiceSubstate() {
        let failed = ServiceRow(id: "backup.service", activeState: "failed", substate: "running",
                                changedAt: nil, canStart: true, canStop: false)
        let supervisor = SupervisorProcess(id: "backup", state: "FATAL", detail: "", pid: nil)
        let agent = AgentStatus(arch: "arm64", state: "failed", stamp: "", version: "", digest: "",
                                installed: true, enabled: true, healthy: false, root: false, canSudo: false, now: 0,
                                config: .init(format: "", sampleSeconds: 5, flushSeconds: 300, retentionDays: 30),
                                health: nil)
        XCTAssertEqual(failed.displayStatus.kind, .failure)
        XCTAssertEqual(failed.displayStatus, supervisor.displayStatus)
        XCTAssertEqual(failed.displayStatus, agent.displayStatus)
        XCTAssertTrue(failed.supports(.start))
        XCTAssertFalse(failed.supports(.stop))
        let kinds: [StatusPresentation.Kind] = [.active, .inactive, .paused, .failure, .warning, .unknown]
        XCTAssertEqual(Set(kinds.map(\.symbol)).count, kinds.count)
        for kind in kinds {
            XCTAssertNotNil(NSImage(systemSymbolName: kind.symbol, accessibilityDescription: nil))
        }
    }

    func testContainerHealthIsIndependentOfRuntime() {
        func container(_ suffix: String) -> ContainerRow {
            ContainerRow(id: "web", name: "web", image: "nginx", state: "running",
                         status: "Up 2 hours" + suffix, ports: "")
        }
        let failed = container(" (unhealthy)")
        XCTAssertEqual(failed.displayStatus.kind, .active)
        XCTAssertEqual(failed.healthStatus?.kind, .failure)
        XCTAssertEqual(container(" (healthy)").healthStatus?.kind, .healthy)
        XCTAssertEqual(container(" (health: starting)").healthStatus?.kind, .pending)
        XCTAssertNil(container("").healthStatus)
        XCTAssertEqual(StatusPresentation.containerHealth("").kind, .unknown)
        XCTAssertEqual(StatusPresentation.containerHealth("unexpected").text, tr("Unknown"))
        XCTAssertEqual(failed.uptimeTitle, container("").uptimeTitle)
    }

    func testGuestPowerStateIsDistinctFromAvailability() throws {
        func guest(_ state: String) throws -> VMGuest {
            let input = """
            {"id":"vm","stamp":"token","name":"lab","state":"\(state)","boot":1,
             "active":\(state != "off"),"persistent":true,"auto":false,"serial":true,
             "cpu":2,"memory":2048,"networks":[],"disks":[]}
            """
            return try JSONDecoder().decode(VMGuest.self, from: Data(input.utf8))
        }
        XCTAssertEqual(try guest("running").displayStatus.kind, .active)
        XCTAssertEqual(try guest("paused").displayStatus.kind, .paused)
        XCTAssertEqual(try guest("off").displayStatus.kind, .inactive)
        XCTAssertEqual(try guest("crashed").displayStatus.kind, .failure)
        XCTAssertEqual(try guest("unexpected").displayStatus.kind, .unknown)
    }

    func testCertificateExpirationBoundaries() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let day: TimeInterval = 86_400
        let cases: [(TimeInterval, StatusPresentation.Kind)] = [
            (-1, .failure), (1, .warning), (30 * day, .warning), (31 * day - 1, .warning), (31 * day, .healthy)
        ]
        for (interval, expected) in cases {
            let days = Certificate.daysRemaining(until: now.addingTimeInterval(interval), now: now)
            XCTAssertEqual(StatusPresentation.certificate(days: days).kind, expected)
        }
        XCTAssertEqual(StatusPresentation.certificate(days: nil).kind, .unknown)
        func site(tls: Bool) throws -> SiteIdentity {
            let data = Data(#"{"domains":[],"runtime":"static","tls":\#(tls)}"#.utf8)
            return try JSONDecoder().decode(SiteIdentity.self, from: data)
        }
        XCTAssertNil(try site(tls: false).certificateStatus)
        XCTAssertEqual(try site(tls: true).certificateStatus?.kind, .unknown)
    }

    func testOpenCertificateInspectorTracksRefreshedList() {
        let feed = Feed<[Certificate]>()
        func certificate(_ domain: String, expiresIn days: Int) -> Certificate {
            Certificate(id: "site", domains: domain, path: "", key: "", keyType: "",
                        expires: Date.now.addingTimeInterval(Double(days) * 86_400), serial: "")
        }
        let previous = certificate("old.example", expiresIn: -1)
        feed.value = [previous]
        guard case .details(_, _, _, let status?, let fields) = Inspection.certificate(previous.id, in: feed) else {
            return XCTFail("Expected certificate details")
        }
        XCTAssertEqual(status()?.kind, .failure)
        let renewed = certificate("new.example", expiresIn: 90)
        feed.value = [renewed]
        XCTAssertEqual(status(), renewed.displayStatus)
        XCTAssertTrue(fields().contains { $0.1 == renewed.domains })
        feed.value = []
        XCTAssertEqual(status()?.kind, .unknown)
        XCTAssertTrue(fields().isEmpty)
    }

    func testStatusTranslationsAndSearchFollowLanguageChanges() {
        let previous = Localization.shared.selection.language
        defer { Localization.shared.select(previous) }
        let services = ServicesViewModel()
        services.records.value = [ServiceRow(id: "test.service", activeState: "failed", substate: "failed",
                                            changedAt: nil, canStart: true, canStop: false)]
        let docker = DockerViewModel()
        docker.containers.value = [ContainerRow(id: "web", name: "web", image: "nginx", state: "running",
                                               status: "Up 2 hours (unhealthy)", ports: "")]
        Localization.shared.select(.ru)
        for text in ["Сбой", "Ошибка"] {
            services.query = text
            XCTAssertEqual(services.visible.first?.status, "Сбой")
        }
        for text in ["Сбой проверки", "Неполадки"] {
            docker.query = text
            XCTAssertEqual(docker.visibleContainers.first?.healthStatus?.text, "Сбой проверки")
        }
        Localization.shared.select(.en)
        services.query = "Failed"
        docker.query = "Unhealthy"
        XCTAssertEqual(services.visible.first?.status, "Failed")
        XCTAssertEqual(docker.visibleContainers.first?.healthStatus?.text, "Health check failed")
        XCTAssertEqual(StatusPresentation.certificate(days: 1).text, "1 day")
    }
}
