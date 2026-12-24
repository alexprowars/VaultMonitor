import SwiftUI
import XCTest
@testable import VaultMonitor

extension ConnectionTests {
    @MainActor func checkAgentPanel(_ workspace: Workspace, connection: SSHSession) async throws {
        let agent = workspace.sections.agent
        XCTAssertNil(agent.status, "Monitoring should not contact the agent before opening settings")
        let host = NSHostingView(rootView: AgentSettings().font(.panelText).frame(width: 462).environment(workspace).modifier(AppTheme()))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 462, height: 480),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        let previous = Localization.shared.selection.language
        defer { Localization.shared.select(previous) }
        host.layoutSubtreeIfNeeded()
        try await waitUntil("agent status") { agent.status != nil || agent.readError != nil }
        let current = try XCTUnwrap(agent.status, agent.readError ?? "")
        XCTAssertFalse(current.installed)
        XCTAssertTrue(current.canManage)
        agent.apply(AgentRequest(.install, current: current), on: connection, in: workspace)
        try await waitUntil("agent upload", timeout: .seconds(15)) { agent.changing == nil }
        let status = try XCTUnwrap(agent.status)
        XCTAssertTrue(status.healthy, agent.changeError ?? "")
        XCTAssertTrue(status.enabled)
        XCTAssertEqual(status.health?.buffered, 19)
        XCTAssertEqual(status.config.flushSeconds, 300)
        XCTAssertFalse(try XCTUnwrap(agent.release).canUpdate(status))
        XCTAssertFalse(workspace.changing)
        for language in [AppLanguage.ru, .en] {
            Localization.shared.select(language)
            try await Task.sleep(for: .milliseconds(50))
            host.layoutSubtreeIfNeeded()
            XCTAssertLessThanOrEqual(host.fittingSize.height, 308)
        }
        let vm = try await VMRequest(.inventory).send(connection, as: VMInventory.self)
        let guest = try XCTUnwrap(vm.machines.first)
        for series in ["host", guest.id] {
            for period in MonitorPeriod.allCases where period != .live {
                let result = try await MonitorRequest(series: series, period: period).send(connection)
                let chart = try XCTUnwrap(result.history)
                XCTAssertEqual(chart.points.count, Int(period.duration * 1000) / Int(chart.step))
                XCTAssertNotNil(chart.points.first?[.readOps])
                XCTAssertNotNil(chart.points.last?[.received])
                XCTAssertNil(result.message)
                XCTAssertEqual(chart.sensors?.first?.name, series == "host" ? "CPU" : nil)
                XCTAssertEqual(chart.traffic?.rx, series == "host" ? 12345678 : nil)
            }
        }
        let info = try await VMRequest(.guestInfo, guest).send(connection, as: GuestDetails.self)
        XCTAssertEqual(info.os, "Debian GNU/Linux 13")
        try await checkMetricsUI(workspace, connection, guest)
    }

    @MainActor private func checkMetricsUI(_ model: Workspace, _ connection: SSHSession, _ guest: VMGuest) async throws {
        Localization.shared.select(.ru)
        model.sections.dashboard.monitoring = true
        defer { model.sections.dashboard.monitoring = false }
        func check<V: View>(_ view: V, _ name: String, _ width: CGFloat, _ height: CGFloat) async throws {
            let frame = NSRect(x: 0, y: 0, width: width, height: height)
            let content = view.padding(Spacing.panel).background(Palette.canvas).font(.panelText)
                .frame(width: width, height: height).environment(model).modifier(AppTheme())
            let host = NSHostingView(rootView: content)
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: Localization.shared.selection.language == .ru ? .aqua : .darkAqua)
            window.contentView = host
            defer { window.contentView = nil }
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(200))
            host.layoutSubtreeIfNeeded()
            if V.self == HardwareView.self {
                func table(in view: NSView) -> RecordTableView? {
                    if let table = view as? RecordTableView { return table }
                    return view.subviews.lazy.compactMap { table(in: $0) }.first
                }
                try await waitUntil("hardware readings") {
                    host.layoutSubtreeIfNeeded()
                    return table(in: host)?.numberOfRows == 3
                }
                let records = try XCTUnwrap(table(in: host))
                XCTAssertEqual(records.rect(ofRow: 0).height, LayoutMetrics.detailRowHeight, accuracy: 1)
                XCTAssertEqual(records.rect(ofRow: 1).height, LayoutMetrics.rowHeight, accuracy: 1)
            }
            XCTAssertEqual(host.fittingSize.width, width, accuracy: 1, name)
            XCTAssertEqual(host.fittingSize.height, height, accuracy: 1, name)
        }
        try await check(DashboardView(connection: connection, vm: model.sections.dashboard), "host", 760, 580)
        try await check(TrafficHistory(connection: connection), "traffic", 610, 490)
        try await check(HardwareView(connection: connection), "hardware", 610, 490)
        try await check(GuestMonitoring(connection: connection, guest: guest, points: []), "guest", 705, 680)
        Localization.shared.select(.en)
        try await check(HardwareView(connection: connection), "hardware-en", 1010, 360)
        try await check(DashboardView(connection: connection, vm: model.sections.dashboard), "host-en", 820, 1020)
    }
}
