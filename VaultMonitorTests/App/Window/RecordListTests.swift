import SwiftUI
import XCTest
@testable import VaultMonitor

@MainActor
final class RecordListTests: XCTestCase {
    private struct Entry: Identifiable {
        let id: Int
    }

    private struct Marker: NSViewRepresentable {
        final class Cell: NSView { var record = 0 }
        let id: Int
        func makeNSView(context: Context) -> Cell { Cell() }
        func updateNSView(_ view: Cell, context: Context) { view.record = id }
    }

    private func descendants<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        view.subviews.flatMap { child in
            if let match = child as? T { return [match] }
            return descendants(type, in: child)
        }
    }

    private func window<Content: View>(_ root: Content, size: CGSize, store: UserDefaults) -> NSWindow {
        let host = NSHostingView(rootView: root.defaultAppStorage(store))
        host.sizingOptions = []
        let window = NSWindow(contentRect: .init(origin: .zero, size: size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return window
    }

    func testListStatesDistinguishPollingAndFiltering() {
        func state(rows: Bool = false, loading: Bool = false, filtered: Bool = false, error: String? = nil) -> RecordListState {
            RecordListState(hasRows: rows, error: error, loading: loading, filtered: filtered)
        }
        XCTAssertEqual(state(), .empty)
        XCTAssertEqual(state(filtered: true), .noMatches)
        XCTAssertEqual(state(loading: true, filtered: true), .loading)
        XCTAssertEqual(state(rows: true, loading: true), .rows)
        XCTAssertEqual(state(rows: true, error: "lost"), .failure("lost"))
    }

    func testAppearanceSearchFindsThemeAndGlassInBothLanguages() {
        let previous = Localization.shared.selection.language
        defer { Localization.shared.select(previous) }
        let vm = SettingsViewModel()
        for language in [AppLanguage.ru, .en] {
            Localization.shared.select(language)
            for query in [tr("Theme"), "Liquid Glass"] {
                vm.query = query
                XCTAssertEqual(vm.current, .appearance, query)
            }
        }
    }

    func testRowInsetsKeepTallContentAndControlsIntact() {
        let view = VStack(spacing: 0) {
            Text("Service").recordInsets()
            Text("Name\nPath").recordInsets(.detail)
            Color.clear.frame(width: 160, height: 56).recordInsets(.multiline)
        }
        let measured = NSHostingView(rootView: view).fittingSize
        XCTAssertEqual(measured.height, LayoutMetrics.rowHeight + LayoutMetrics.detailRowHeight + 56 + 2 * Spacing.compact, accuracy: 0.5)
        XCTAssertEqual(measured.width, 160 + 2 * Spacing.row, accuracy: 0.5)
    }

    func testGridKeepsNumbersAndCommandsInTheirColumns() throws {
        let grid = RecordGrid(columns: [
            .init("Name", weight: 40), .init("Status", weight: 30), .init("Elapsed", weight: 30, numeric: true)
        ], actionsWidth: 140)
        for width: CGFloat in [590, 940] {
            let records = RecordList(rows: [Entry(id: 1)], error: nil, loading: false, header: { grid.header }) { _ in
                grid.row(open: {}) {
                    Text(String(repeating: "long-name-", count: 40)).background(Marker(id: 0))
                    Text("Active").background(Marker(id: 1))
                    Text("12 h").background(Marker(id: 2))
                } commands: {
                    Color.clear.frame(width: 28, height: 28).background(Marker(id: 3))
                }.recordInsets()
            }
            let panel = window(records,
                               size: CGSize(width: width, height: 180), store: .standard)
            defer { panel.contentView = nil }
            let host = try XCTUnwrap(panel.contentView)
            let markers = descendants(Marker.Cell.self, in: host)
            func rect(_ id: Int) throws -> CGRect {
                let cell = try XCTUnwrap(markers.first { $0.record == id })
                return cell.convert(cell.bounds, to: host)
            }
            XCTAssertEqual(try rect(0).minX, Spacing.row, accuracy: 1)
            XCTAssertLessThan(try rect(0).maxX, try rect(1).minX)
            XCTAssertEqual(try rect(2).maxX, width - grid.actionsWidth - 2 * Spacing.row, accuracy: 1)
            XCTAssertEqual(try rect(3).midX, width - Spacing.row - grid.actionsWidth / 2, accuracy: 1)
            XCTAssertEqual(try rect(3).midY, LayoutMetrics.tableHeaderHeight + LayoutMetrics.rowHeight / 2, accuracy: 1)
        }
    }

    func testDashboardFitsFourOrMoreWholeRowsInBothSummaries() throws {
        for (height, stacked, expected) in [(569.0, false, 4), (685, false, 4),
                                             (846, false, 8), (570, true, 4)] {
            let gap = 11.5
            let layout = stacked ? AnyLayout(VStackLayout(spacing: gap)) : AnyLayout(HStackLayout(spacing: gap))
            let dashboard = DashboardLayout(viewport: height, gap: gap, stacked: stacked) {
                Color.clear.frame(height: 449)
                layout {
                    ForEach(0..<2, id: \.self) { panel in
                        VStack(spacing: 0) {
                            Color.clear.frame(height: LayoutMetrics.summaryHeadingHeight)
                            Color.clear.frame(height: LayoutMetrics.tableHeaderHeight)
                            SummaryRows(rows: (0..<12).map(Entry.init), selected: nil) { item in
                                Marker(id: panel * 100 + item.id)
                            }
                        }.padding(Spacing.compact)
                    }
                }
            }.frame(width: 940).fixedSize(horizontal: false, vertical: true)
            let panel = window(dashboard, size: CGSize(width: 940, height: height), store: .standard)
            defer { panel.contentView = nil }
            let host = try XCTUnwrap(panel.contentView)
            let cells = descendants(Marker.Cell.self, in: host)
            for summary in 0..<2 {
                let shown = cells.filter { $0.record / 100 == summary }.map { $0.record % 100 }.sorted()
                XCTAssertEqual(shown, Array(0..<expected), "height \(height), stacked \(stacked)")
            }
        }
    }

    func testSummariesFitWholeRowsWithoutLimitingTheFeed() throws {
        let services = ServicesViewModel(summary: true)
        services.records.value = (0..<12).map {
            ServiceRow(id: "worker-\($0).service", activeState: "active", substate: "running",
                       changedAt: nil, canStart: true, canStop: true)
        }
        XCTAssertEqual(services.visible.count, 12)
        for (height, count) in [(27, 0), (36, 1), (143, 3), (144, 4), (252, 7), (500, 12)] {
            let rows = SummaryRows(rows: services.visible, selected: nil) { item in
                Marker(id: services.visible.firstIndex(of: item) ?? -1)
            }
            let panel = window(rows, size: CGSize(width: 440, height: height), store: .standard)
            defer { panel.contentView = nil }
            let host = try XCTUnwrap(panel.contentView)
            let cells = descendants(Marker.Cell.self, in: host)
            XCTAssertEqual(cells.map(\.record).sorted(), Array(0..<count))
            for cell in cells {
                XCTAssertEqual(cell.bounds.height, LayoutMetrics.rowHeight)
                XCTAssertLessThanOrEqual(cell.convert(cell.bounds, to: host).maxY, CGFloat(height))
            }
        }
        XCTAssertEqual(services.visible.count, 12)
    }

    func testResourceHeadersFitAtMinimumPageWidths() {
        let previous = Localization.shared.selection.language
        defer { Localization.shared.select(previous) }
        for language in [AppLanguage.ru, .en] {
            Localization.shared.select(language)
            for (page, grid) in [(Page.docker, DockerView.containerGrid), (.samba, SambaSharesView.shareGrid), (.vm, VMView.imageGrid),
                                 (.servers, ServerList.grid(managing: true)), (.servers, ServerList.grid(managing: false)),
                                 (.storage, DiskList.grid),
                                 (.processes, ProcessesView.grid), (.packages, PackagesView.grid),
                                 (.web, SitesView.grid(statistics: false)), (.web, SitesView.grid(statistics: true))] {
                let width = page.minimumContentWidth - 3 * Spacing.row - grid.actionsWidth
                let sizes = grid.widths(in: width)
                let total = sizes.reduce(0, +) + CGFloat(sizes.count - 1) * grid.spacing
                XCTAssertEqual(total, width, accuracy: 0.1)
                for (column, size) in zip(grid.columns, sizes) {
                    let label = NSHostingView(rootView: Text(column.title).font(.detailLabel))
                    XCTAssertGreaterThanOrEqual(size, label.fittingSize.width, column.title)
                    XCTAssertGreaterThanOrEqual(size, column.minimum)
                }
                if page == .vm {
                    XCTAssertEqual(sizes.dropFirst(), grid.widths(in: width + 300).dropFirst())
                }
            }
        }
    }

    func testKeyLibraryHasRoomForFullFingerprintAndDeleteButton() throws {
        let grid = KeyLibrary.grid
        let width = LayoutMetrics.editorWidth - 2 * Spacing.sheet - 3 * Spacing.row - grid.actionsWidth
        let first = try XCTUnwrap(grid.widths(in: width).first)
        let fingerprint = "SHA256:" + String(repeating: "W", count: 43)
        let text = NSHostingView(rootView: Text(fingerprint).font(.codeDetail))
        XCTAssertGreaterThanOrEqual(first, text.fittingSize.width + LayoutMetrics.rowIconWidth + Spacing.small)
        XCTAssertEqual(grid.actionsWidth, LayoutMetrics.rowActionSize)
    }

    func testGroupedRecordsKeepOneHeaderAndLeaveGapsOnlyBetweenDevices() throws {
        let groups = [
            RecordGroup(id: 1, rows: [Entry(id: 1), Entry(id: 2), Entry(id: 3)]),
            RecordGroup(id: 4, rows: [Entry(id: 4)]),
            RecordGroup(id: 5, title: "/dev/sdc", rows: [Entry(id: 6)])
        ]
        let list = RecordList(groups: groups, error: nil, loading: false, selected: 2,
                              header: { Text("Name").background(Marker(id: 0)) }) { row in
            Text("Item \(row.id)").recordInsets(.detail).background(Marker(id: row.id))
        }
        let panel = window(list, size: CGSize(width: 600, height: 380), store: .standard)
        defer { panel.contentView = nil }
        let host = try XCTUnwrap(panel.contentView)
        XCTAssertEqual(descendants(NSScrollView.self, in: host).count, 1)
        let cells = descendants(Marker.Cell.self, in: host)
        XCTAssertEqual(cells.filter { $0.record == 0 }.count, 1)
        func frame(_ id: Int) throws -> CGRect {
            let cell = try XCTUnwrap(cells.first { $0.record == id })
            return cell.convert(cell.bounds, to: host)
        }
        XCTAssertEqual(try frame(1).minY, LayoutMetrics.tableHeaderHeight + Spacing.compact, accuracy: 1)
        XCTAssertEqual(try frame(2).minY, try frame(1).maxY, accuracy: 1)
        XCTAssertEqual(try frame(3).minY, try frame(2).maxY, accuracy: 1)
        XCTAssertEqual(try frame(4).minY - frame(3).maxY, Spacing.row, accuracy: 1)
        XCTAssertEqual(try frame(6).minY - frame(4).maxY, Spacing.row + LayoutMetrics.tableHeaderHeight, accuracy: 1)
    }

    func testScrollingToDistantGroupsKeepsHeadingsGapsAndRowsAligned() throws {
        let groups = (0..<200).map { id in
            RecordGroup(id: id, title: id.isMultiple(of: 2) ? "Disk" : nil,
                        rows: [Entry(id: 2 * id), Entry(id: 2 * id + 1)])
        }
        let records = RecordList(groups: groups, error: nil, loading: false, rowStyle: .detail,
                                 header: { Text("Name") }) { item in
            Text(String(item.id)).background(Marker(id: item.id))
        }
        let panel = window(records, size: CGSize(width: 440, height: 240), store: .standard)
        defer { panel.contentView = nil }
        let host = try XCTUnwrap(panel.contentView)
        let table = try XCTUnwrap(descendants(RecordTableView.self, in: host).first)
        XCTAssertFalse(table.usesAutomaticRowHeights)
        // AppKit estimates distant offsets until the rows enter the viewport.
        for index in [399, 203, 7] {
            table.scrollRowToVisible(index)
            host.layoutSubtreeIfNeeded()
            let cells = descendants(Marker.Cell.self, in: host)
            XCTAssertLessThan(cells.count, 30)
            let cell = try XCTUnwrap(cells.first { $0.record == index })
            XCTAssertTrue(table.visibleRect.intersects(cell.convert(cell.bounds, to: table)))
            let detail = LayoutMetrics.detailRowHeight
            XCTAssertEqual(table.rect(ofRow: index).height, detail, accuracy: 0.5)
            XCTAssertEqual(table.rect(ofRow: index - 1).height, detail + Spacing.row, accuracy: 0.5)
            XCTAssertEqual(table.rect(ofRow: index - 3).height,
                           detail + Spacing.row + LayoutMetrics.tableHeaderHeight, accuracy: 0.5)
        }
    }

    func testListSectionsReserveRoomAndKeepOneScrollView() throws {
        let rows = [Entry(id: 1), Entry(id: 2), Entry(id: 3)]
        let list = RecordList(rows: rows, error: nil, loading: false, selected: 3,
                              sectionTitle: { $0.id == 2 ? nil : "Section \($0.id)" },
                              header: { Text("Name") }) { row in
            Text("Item \(row.id)").recordInsets(.detail).background(Marker(id: row.id))
        }
        let panel = window(list, size: CGSize(width: 600, height: 290), store: .standard)
        defer { panel.contentView = nil }
        let host = try XCTUnwrap(panel.contentView)
        XCTAssertEqual(descendants(NSScrollView.self, in: host).count, 1)
        let cells = descendants(Marker.Cell.self, in: host)
        for id in 1...3 {
            let cell = try XCTUnwrap(cells.first { $0.record == id })
            let headers = CGFloat(id == 3 ? 3 : 2)
            let y = headers * LayoutMetrics.tableHeaderHeight + CGFloat(id - 1) * LayoutMetrics.detailRowHeight
            XCTAssertEqual(cell.convert(cell.bounds, to: host).minY, y, accuracy: 1)
        }
    }

    func testImageMenuAndSizeStayAlignedWithAndWithoutAttachment() throws {
        let grid = VMView.imageGrid
        let list = RecordList(rows: [Entry(id: 1), Entry(id: 2)], error: nil, loading: false, header: { grid.header }) { row in
            grid.row {
                Text(row.id == 1 ? String(repeating: "very-long-name-", count: 40) : "disk.iso")
                    .truncationMode(.middle).background(Marker(id: 10 + row.id))
                VStack(alignment: .trailing, spacing: 2) {
                    Text(row.id == 1 ? "128 GB" : "758 MB")
                    if row.id == 1 { Text("On disk 22.5 GB").font(.detailText) }
                }.background(Marker(id: 20 + row.id))
                Group {
                    if row.id == 1 { StateLabel(.init(tr("Attached"), .neutral)) }
                    else { Text("—") }
                }.background(Marker(id: 30 + row.id))
            } commands: {
                MoreMenu(subject: "image") { Text(tr("Disk tools")) }.background(Marker(id: 40 + row.id))
            }.recordInsets(row.id == 1 ? .detail : .singleLine)
        }
        let size = CGSize(width: Page.vm.minimumContentWidth, height: 190)
        let panel = window(list, size: size, store: .standard)
        defer { panel.contentView = nil }
        let host = try XCTUnwrap(panel.contentView)
        let cells = descendants(Marker.Cell.self, in: host)
        func frame(_ id: Int) throws -> CGRect {
            let cell = try XCTUnwrap(cells.first { $0.record == id })
            return cell.convert(cell.bounds, to: host)
        }
        XCTAssertLessThan(try frame(11).maxX, try frame(21).minX)
        XCTAssertEqual(try frame(21).maxX, try frame(22).maxX, accuracy: 1)
        XCTAssertEqual(try frame(31).minX, try frame(32).minX, accuracy: 1)
        XCTAssertEqual(try frame(41).maxX, size.width - Spacing.row, accuracy: 1)
        XCTAssertEqual(try frame(41).midX, try frame(42).midX, accuracy: 1)
        XCTAssertEqual(try frame(42).midY - frame(41).midY, (LayoutMetrics.detailRowHeight + LayoutMetrics.rowHeight) / 2, accuracy: 1)
    }

    func testReturningToListRestoresTopRecordAndOffsetAfterReordering() async throws {
        let position = RecordListPosition<Int>()
        let size = CGSize(width: 468, height: 304)
        func records(_ start: Int) -> some View {
            RecordList(rows: (start..<180).map(Entry.init), error: nil, loading: false,
                       rowStyle: .detail, position: position) { row in
                Text("Item \(row.id)")
            }
        }
        let host = NSHostingView(rootView: AnyView(records(0)).frame(width: size.width, height: size.height))
        host.sizingOptions = []
        let window = NSWindow(contentRect: .init(origin: .zero, size: size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(descendants(NSScrollView.self, in: host).first)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: LayoutMetrics.detailRowHeight * 42 + 5))
        scroll.reflectScrolledClipView(scroll.contentView)
        host.rootView = AnyView(Text("Details")).frame(width: size.width, height: size.height)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        host.rootView = AnyView(records(2)).frame(width: size.width, height: size.height)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        let restored = try XCTUnwrap(descendants(NSScrollView.self, in: host).first)
        XCTAssertEqual(restored.contentView.bounds.minY, LayoutMetrics.detailRowHeight * 40 + 5, accuracy: 1)
    }

    func testResizingKeepsTopRecordInEachWindow() async throws {
        let suite = "RecordListTests." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let rows = (0..<180).map(Entry.init)
        func list(detail: Bool, store: UserDefaults) -> NSWindow {
            let records = RecordList(rows: rows, error: nil, loading: false, selected: 55, header: {
                Text("Name").frame(maxWidth: .infinity).background(Marker(id: -1))
            }) { row in
                Text("Item \(row.id)").frame(maxWidth: .infinity).recordInsets(detail ? .detail : .singleLine)
                    .background(Marker(id: row.id))
            }
            return window(records.modifier(AppTheme()), size: CGSize(width: 468, height: 304), store: store)
        }
        let first = list(detail: false, store: store)
        let second = list(detail: true, store: store)
        defer { first.contentView = nil; second.contentView = nil }
        func top(_ window: NSWindow, height: CGFloat) throws -> Int {
            let host = try XCTUnwrap(window.contentView)
            host.layoutSubtreeIfNeeded()
            let markers = descendants(Marker.Cell.self, in: host)
            let header = try XCTUnwrap(markers.first { $0.record == -1 })
            let headerFrame = header.convert(header.bounds, to: host)
            XCTAssertEqual(headerFrame.midY, LayoutMetrics.tableHeaderHeight / 2, accuracy: 1)
            let visible = markers.filter {
                guard $0.record >= 0 else { return false }
                let rect = $0.convert($0.bounds, to: host)
                return rect.maxY > LayoutMetrics.tableHeaderHeight + 0.5 && rect.minY < host.bounds.maxY
            }
            let cell = try XCTUnwrap(visible.min { $0.record < $1.record })
            XCTAssertEqual(cell.bounds.height, height, accuracy: 0.5)
            return cell.record
        }
        for (window, height, offset) in [(first, 36, 41), (second, 48, 69)] {
            XCTAssertEqual(try top(window, height: CGFloat(height)), 0)
            let scroll = try XCTUnwrap(descendants(NSScrollView.self, in: XCTUnwrap(window.contentView)).first)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: height * offset + 5))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        for window in [first, second] {
            window.setContentSize(NSSize(width: 530, height: 304))
        }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(try top(first, height: LayoutMetrics.rowHeight), 41)
        XCTAssertEqual(try top(second, height: LayoutMetrics.detailRowHeight), 69)
    }

    func testNativeRowsRecycleAndKeepActionsOnTheCurrentRecord() async throws {
        let grid = RecordGrid(columns: [.init("Name", weight: 1)], actionsWidth: LayoutMetrics.rowActionSize)
        var opened: [Int] = []
        var commands: [Int] = []
        let rows = (0..<3_200).map(Entry.init)
        func list(_ entries: [Entry], blocked: Bool = false, revision: Int = 0) -> some View {
            RecordList(rows: entries, error: nil, loading: false, rowStyle: .singleLine, header: { grid.header }) { item in
                grid.row(open: { opened.append(item.id) }) {
                    Text("Item \(item.id)").background(Marker(id: item.id))
                } commands: {
                    IconButton("info.circle", "Info") { commands.append(item.id + revision) }
                }
            }.disabled(blocked)
        }
        let host = NSHostingView(rootView: list(rows))
        host.sizingOptions = []
        let panel = NSWindow(contentRect: NSRect(x: -3000, y: -3000, width: 460, height: 245),
                             styleMask: .borderless, backing: .buffered, defer: false)
        panel.contentView = host
        panel.orderFront(nil)
        defer { panel.orderOut(nil); panel.contentView = nil }
        host.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendants(RecordTableView.self, in: host).first)
        let scroll = try XCTUnwrap(table.enclosingScrollView)
        XCTAssertEqual(table.numberOfRows, rows.count)
        XCTAssertNil(table.headerView)
        XCTAssertFalse(table.usesAutomaticRowHeights)

        func move(_ index: Int) -> Set<ObjectIdentifier> {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: CGFloat(index) * LayoutMetrics.rowHeight + 5))
            scroll.reflectScrolledClipView(scroll.contentView)
            host.layoutSubtreeIfNeeded()
            var cells = Set<ObjectIdentifier>()
            table.enumerateAvailableRowViews { row, _ in
                if let cell = row.view(atColumn: 0) as? NSView { cells.insert(ObjectIdentifier(cell)) }
            }
            XCTAssertLessThan(cells.count, 30)
            return cells
        }
        let initial = move(0)
        let second = move(120)
        let third = move(260)
        XCTAssertFalse(initial.isDisjoint(with: second.union(third)))

        func click(_ index: Int, command: Bool) async throws {
            let frame = table.rect(ofRow: index)
            let x = command ? frame.maxX - Spacing.row - LayoutMetrics.rowActionSize / 2 : frame.midX
            let point = table.convert(NSPoint(x: x, y: frame.midY), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                NSApp.postEvent(event, atStart: false)
            }
            try await Task.sleep(for: .milliseconds(70))
        }

        try await click(261, command: true)
        XCTAssertEqual(commands, [261])
        XCTAssertTrue(opened.isEmpty)
        let changed = [Entry(id: -1)] + rows
        host.rootView = list(changed)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(table.numberOfRows, changed.count)
        XCTAssertEqual(table.visibleRect.minY, 261 * LayoutMetrics.rowHeight + 5, accuracy: 1)
        try await click(262, command: false)
        XCTAssertEqual(opened, [261])
        XCTAssertEqual(commands, [261])
        host.rootView = list(Array(rows.suffix(4)), blocked: true)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(table.visibleRect.minY, 0)
        try await click(1, command: true)
        XCTAssertEqual(commands, [261])
        host.rootView = list(Array(rows.suffix(4).reversed()))
        host.layoutSubtreeIfNeeded()
        try await click(1, command: true)
        XCTAssertEqual(commands, [261, 3198])
        // Refresh the command without changing any record IDs.
        host.rootView = list(Array(rows.suffix(4).reversed()), revision: 10_000)
        host.layoutSubtreeIfNeeded()
        try await click(1, command: true)
        XCTAssertEqual(commands, [261, 3198, 13198])
        XCTAssertEqual(opened, [261])
    }

    @Observable final class Expansion { var expanded = false }

    func testVariableHeightChangesMoveOnlyFollowingRows() async throws {
        let state = Expansion()
        let records = RecordList(rows: [Entry(id: 1), Entry(id: 2)], error: nil, loading: false) { item in
            VStack(spacing: 0) {
                Text("Item \(item.id)").frame(height: LayoutMetrics.rowActionSize)
                if item.id == 1, state.expanded { Color.clear.frame(height: 50) }
            }.recordInsets()
        }
        let panel = window(records, size: CGSize(width: 440, height: 240), store: .standard)
        panel.setFrameOrigin(NSPoint(x: -3000, y: -3000))
        panel.orderFront(nil)
        defer { panel.orderOut(nil); panel.contentView = nil }
        let host = try XCTUnwrap(panel.contentView)
        let table = try XCTUnwrap(descendants(RecordTableView.self, in: host).first)
        XCTAssertTrue(table.usesAutomaticRowHeights)
        for expanded in [false, true, false] {
            state.expanded = expanded
            try await Task.sleep(for: .milliseconds(90))
            host.layoutSubtreeIfNeeded()
            let height = LayoutMetrics.rowHeight + (expanded ? 50 : 0)
            XCTAssertEqual(table.rect(ofRow: 0).height, height, accuracy: 0.5)
            XCTAssertEqual(table.rect(ofRow: 1).minY, height, accuracy: 0.5)
            XCTAssertEqual(table.rect(ofRow: 1).height, LayoutMetrics.rowHeight, accuracy: 0.5)
        }
    }

    func testFileTablePreservesScrolledRowAndMultipleSelection() throws {
        final class Source: NSObject, NSTableViewDataSource {
            func numberOfRows(in tableView: NSTableView) -> Int { 140 }
        }
        let source = Source()
        defer { withExtendedLifetime(source) {} }
        let table = RecordTableView()
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name")))
        table.dataSource = source
        table.allowsMultipleSelection = true
        let scroll = table.makeScrollView()
        let panel = NSWindow(contentRect: .init(x: 0, y: 0, width: 402, height: 314),
                             styleMask: .borderless, backing: .buffered, defer: false)
        panel.contentView = scroll
        defer { panel.contentView = nil }
        table.reloadData()
        scroll.layoutSubtreeIfNeeded()
        let selected: IndexSet = [52, 53, 56]
        table.selectRowIndexes(selected, byExtendingSelection: false)
        table.scrollRowToVisible(57)
        let first = table.rows(in: table.visibleRect).location
        XCTAssertGreaterThan(first, 0)
        panel.setContentSize(NSSize(width: 442, height: 314))
        scroll.layoutSubtreeIfNeeded()
        XCTAssertEqual(table.rows(in: table.visibleRect).location, first)
        XCTAssertEqual(table.selectedRowIndexes, selected)
        XCTAssertEqual(table.rect(ofRow: first).height, LayoutMetrics.rowHeight)
    }

    func testGlassSettingInAppearance() async throws {
        let suite = "AppearanceTests." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        let previous = Localization.shared.selection.language
        defer {
            Localization.shared.select(previous)
            store.removePersistentDomain(forName: suite)
        }
        let workspace = Workspace(access: AppLock(defaults: store), preferences: store)
        workspace.settings.section = .appearance
        for language in [AppLanguage.ru, .en] {
            Localization.shared.select(language)
            let settings = SettingsView(vm: workspace.settings).environment(workspace)
            let size = CGSize(width: 718, height: 440)
            let panel = window(settings, size: size, store: store)
            panel.appearance = NSAppearance(named: language == .ru ? .aqua : .darkAqua)
            defer { panel.contentView = nil }
            let host = try XCTUnwrap(panel.contentView)
            for enabled in [false, true] {
                try await Task.sleep(for: .milliseconds(80))
                host.layoutSubtreeIfNeeded()
                let controls = descendants(NSSwitch.self, in: host)
                XCTAssertEqual(controls.count, 1)
                let toggle = try XCTUnwrap(controls.first)
                if toggle.state != (enabled ? .on : .off) { toggle.performClick(nil) }
                try await Task.sleep(for: .milliseconds(100))
                host.layoutSubtreeIfNeeded()
                XCTAssertEqual(host.bounds.size, size)
                XCTAssertEqual(workspace.settings.current, .appearance)
                XCTAssertEqual(toggle.state, enabled ? .on : .off)
                XCTAssertEqual(store.bool(forKey: Preferences.glassKey), enabled)
                let rect = toggle.convert(toggle.bounds, to: host)
                XCTAssertLessThanOrEqual(rect.maxY, size.height - 58)
            }
        }
    }
}
