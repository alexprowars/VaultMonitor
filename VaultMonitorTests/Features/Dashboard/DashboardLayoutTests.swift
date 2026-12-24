import SwiftUI
import XCTest
@testable import VaultMonitor

@MainActor
final class DashboardLayoutTests: XCTestCase {
    func testLibraryCoversEveryKindOnceAndDefaultsUseHostMetricsOnly() {
        let catalog = WidgetLibrary.Category.allCases.flatMap(\.kinds)
        XCTAssertEqual(catalog.count, DashboardKind.allCases.count)
        XCTAssertEqual(Set(catalog), Set(DashboardKind.allCases))
        let config = DashboardConfiguration.standard
        XCTAssertTrue(config.valid)
        XCTAssertTrue([DashboardKind.cpu, .memory, .disk, .network].allSatisfy(config.contains))
        XCTAssertTrue(config.hasCharts)
        XCTAssertFalse(config.widgets.contains { $0.kind.isTable })
        for kind in catalog {
            XCTAssertNotNil(NSImage(systemSymbolName: kind.symbol, accessibilityDescription: nil), kind.symbol)
            XCTAssertTrue(kind.sizes.contains(DashboardWidget(kind).size))
        }
    }

    func testEditsAreIsolatedUntilSavedAndResetRestoresInheritance() throws {
        let name = "DashboardTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let a = UUID(), b = UUID()
        func load(_ server: UUID) -> DashboardLayouts { DashboardLayouts(server: server, defaults: defaults) }
        var layouts = load(a)
        layouts.begin(.shared)
        layouts.update { $0.widgets = [DashboardWidget(.memoryChart)] }
        XCTAssertEqual(layouts.current, .standard)
        XCTAssertEqual(load(b).current, .standard)
        try layouts.save()
        let shared = layouts.current
        XCTAssertEqual(load(b).current, shared)
        layouts.begin(.server)
        var first = DashboardWidget(.services)
        first.filter = DashboardFilter(mode: .favorites, favorites: ["ssh.service"])
        let second = DashboardWidget(.services)
        layouts.update {
            $0.widgets[0].period = .fifteenMinutes
            $0.widgets[0].size = .extraLarge
            $0.widgets += [first, second]
            $0.move(second.id, to: first.id)
        }
        XCTAssertTrue(layouts.preview.contains(.services))
        XCTAssertFalse(layouts.current.contains(.services))
        XCTAssertEqual(load(a).current, shared)
        try layouts.save()
        layouts = load(a)
        XCTAssertEqual(layouts.current.widgets.map(\.id), [shared.widgets[0].id, second.id, first.id])
        XCTAssertEqual(layouts.current.widgets.last?.filter.favorites, ["ssh.service"])
        XCTAssertEqual(layouts.current.widgets.first?.size, .extraLarge)
        XCTAssertEqual(layouts.current.widgets.first?.period, .fifteenMinutes)
        XCTAssertEqual(load(b).current, shared)
        layouts.begin(.shared)
        layouts.update { $0.widgets.removeAll() }
        try layouts.save()
        XCTAssertTrue(load(b).current.widgets.isEmpty)
        XCTAssertEqual(load(a).current.widgets.count, 3)
        layouts.begin(.server)
        layouts.reset()
        XCTAssertTrue(layouts.preview.widgets.isEmpty)
        layouts.cancel()
        XCTAssertEqual(layouts.current.widgets.count, 3)
        layouts.begin(.server)
        layouts.reset()
        try layouts.save()
        XCTAssertTrue(load(a).usesShared)
        layouts.begin(.shared)
        layouts.reset()
        try layouts.save()
        XCTAssertEqual(load(a).current, .standard)
        XCTAssertEqual(load(b).current, .standard)
    }

    func testWidgetOptionsAndExistingLayoutsRoundTrip() throws {
        // A saved layout from before powerSensor was added must still load.
        let data = """
        {"version":1,"widgets":[{"id":"F0943FA7-138E-42D6-91BD-1E5670F00938","kind":"cpuChart",
         "size":"M","period":5,"filter":{"mode":"all","favorites":[]},"showCores":false,
         "showPercent":false,"showSwap":false}]}
        """
        let previous = try JSONDecoder().decode(DashboardConfiguration.self, from: Data(data.utf8))
        XCTAssertTrue(previous.valid)
        let chart = try XCTUnwrap(previous.widgets.first)
        XCTAssertEqual(chart.period, .fiveMinutes)
        XCTAssertNil(chart.powerSensor)
        var widgets = [DashboardKind.traffic, .power, .machines].map(DashboardWidget.init)
        widgets[0].period = .minute
        widgets[1].powerSensor = "W package-0"
        widgets[2].filter = DashboardFilter(mode: .favorites, favorites: ["build"])
        let current = DashboardConfiguration(widgets: widgets)
        XCTAssertTrue(current.valid)
        XCTAssertEqual(try JSONDecoder().decode(DashboardConfiguration.self, from: JSONEncoder().encode(current)), current)
    }

    func testMovingAnInstanceInEitherDirectionKeepsItsSettings() {
        let first = DashboardWidget(.cpuChart)
        var second = DashboardWidget(.cpuChart)
        second.period = .minute
        let third = DashboardWidget(.temperature)
        var layout = DashboardConfiguration(widgets: [first, second, third])
        layout.move(first.id, to: third.id)
        XCTAssertEqual(layout.widgets, [second, third, first])
        layout.move(third.id, to: second.id)
        XCTAssertEqual(layout.widgets, [third, second, first])
        layout.move(UUID(), to: second.id)
        layout.move(first.id, to: first.id)
        XCTAssertEqual(layout.widgets, [third, second, first])
    }

    func testCorruptLayoutsAndInvalidIdentitiesFallBack() throws {
        let name = "DashboardCorrupt-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let server = UUID(), widget = DashboardWidget(.iops)
        let key = "dashboard.layout." + server.uuidString
        var invalid = DashboardConfiguration(widgets: [widget, widget])
        XCTAssertFalse(invalid.valid)
        defaults.set(try JSONEncoder().encode(invalid), forKey: key)
        XCTAssertEqual(DashboardLayouts(server: server, defaults: defaults).current, .standard)
        var editor = DashboardLayouts(server: server, defaults: defaults)
        editor.begin(.server)
        editor.update { $0 = invalid }
        XCTAssertThrowsError(try editor.save())
        XCTAssertTrue(editor.editing)
        XCTAssertEqual(editor.current, .standard)
        invalid.widgets.removeLast()
        invalid.widgets[0].size = .small
        XCTAssertFalse(invalid.valid)
        defaults.set(Data("broken".utf8), forKey: key)
        XCTAssertEqual(DashboardLayouts(server: server, defaults: defaults).current, .standard)
    }

    func testGridFitsAcrossInspectorAndTerminalSizesWithoutChangingOrder() {
        let widgets = DashboardKind.allCases.map(DashboardWidget.init)
        for width: CGFloat in [560, 589.5, 714, 715, 759.5, 1015.5] {
            for editing in [false, true] {
                let grid = DashboardLayout(widgets: widgets, viewport: 328, gap: 8, editing: editing)
                let frames = grid.frames(width: width)
                XCTAssertEqual(frames.count, widgets.count)
                XCTAssertEqual(frames[0].width, (width + 8) / (width < 715 ? 2 : 4) - 8)
                for (i, frame) in frames.enumerated() {
                    XCTAssertGreaterThan(frame.width, 0)
                    XCTAssertGreaterThan(frame.height, 0)
                    XCTAssertLessThanOrEqual(frame.maxX, width + 0.01)
                    XCTAssertTrue(frames[..<i].allSatisfy { !$0.intersects(frame) && $0.minY <= frame.minY })
                    if widgets[i].kind.isTable {
                        XCTAssertGreaterThanOrEqual(frame.height, DashboardLayout.minimumTable)
                    }
                }
            }
        }
        let empty = DashboardLayout(widgets: [], viewport: 340, gap: 8)
        XCTAssertEqual(empty.frames(width: 560), [])
    }

    func testFiltersDoNotChangeUnderlyingLists() {
        let service = ServiceRow(id: "ssh.service", activeState: "failed", substate: "failed",
                                 changedAt: nil, canStart: true, canStop: false)
        let container = ContainerRow(id: "123", name: "web", image: "nginx",
                                     state: "running", status: "Up 3 hours (unhealthy)", ports: "")
        var filter = DashboardFilter(mode: .problems)
        XCTAssertTrue(filter.matches(service))
        XCTAssertTrue(filter.matches(container))
        filter.mode = .running
        XCTAssertFalse(filter.matches(service))
        XCTAssertTrue(filter.matches(container))
        filter.mode = .favorites
        filter.favorites = ["ssh.service", "web"]
        XCTAssertTrue(filter.matches(service))
        XCTAssertTrue(filter.matches(container))
        filter.favorites = []
        XCTAssertFalse(filter.matches(service))
        XCTAssertFalse(filter.matches(container))
    }
}
