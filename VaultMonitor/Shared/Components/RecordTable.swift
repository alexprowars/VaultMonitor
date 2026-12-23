import SwiftUI

/// Optional state owned by the page that opens a detail view and later returns.
@MainActor
final class RecordListPosition<ID: Hashable> {
    fileprivate var anchor: (id: ID, offset: CGFloat)?
}

/// AppKit owns scrolling and recycling. A single column keeps the header and
/// cell on the same RecordGrid and leaves each control its own hit target.
struct RecordTable<Row: Identifiable, Content: View>: NSViewRepresentable {
    let rows: [Row]
    let selected: Row.ID?
    let rowStyle: RecordRowStyle?
    let headings: [Int: String]
    let groupStarts: IndexSet?
    var position: RecordListPosition<Row.ID>?
    let content: (Row) -> Content

    private var automatic: Bool {
        rowStyle == nil || rowStyle == .multiline
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = RecordTableView()
        table.headerView = nil
        table.selectionHighlightStyle = .none
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier: Coordinator.cellID)
        column.minWidth = 0
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.autoresizingMask = [.width]
        table.delegate = context.coordinator
        table.dataSource = context.coordinator
        return table.makeScrollView()
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? RecordTableView else { return }
        context.coordinator.update(table, list: self, environment: context.environment)
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        guard let table = scroll.documentView as? RecordTableView else { return }
        coordinator.savePosition(table)
        table.delegate = nil
        table.dataSource = nil
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        static var cellID: NSUserInterfaceItemIdentifier { .init("record") }
        private typealias Host = RecordHost<RecordCell<Row, Content>>
        private var list: RecordTable?
        private var environment = EnvironmentValues()
        private var firstView: Host?

        func numberOfRows(in tableView: NSTableView) -> Int { list?.rows.count ?? 0 }
        func selectionShouldChange(in tableView: NSTableView) -> Bool { false }

        func savePosition(_ table: NSTableView) {
            guard let list, let position = list.position else { return }
            let top = table.rows(in: table.visibleRect).location
            guard list.rows.indices.contains(top) else { return }
            position.anchor = (list.rows[top].id, table.visibleRect.minY - table.rect(ofRow: top).minY)
        }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            guard let list, !list.automatic, list.groupStarts != nil || !list.headings.isEmpty else { return -1 }
            var height = tableView.rowHeight
            if list.headings[row] != nil { height += LayoutMetrics.tableHeaderHeight }
            if row > 0 && list.groupStarts?.contains(row) == true { height += Spacing.row }
            return height
        }

        func update(_ table: NSTableView, list: RecordTable, environment: EnvironmentValues) {
            let previous = self.list?.rows ?? []
            let sizingChanged = self.list == nil || self.list?.rowStyle != list.rowStyle
            let sectionsChanged = self.list?.groupStarts != list.groupStarts || self.list?.headings != list.headings
            let top = table.rows(in: table.visibleRect).location
            let saved = self.list == nil ? list.position?.anchor : nil
            let anchor = top > 0 && previous.indices.contains(top) ? previous[top].id : saved?.id
            let offset = saved?.offset ?? (anchor == nil ? 0 : table.visibleRect.minY - table.rect(ofRow: top).minY)
            self.list = list
            self.environment = environment
            firstView = nil

            if sizingChanged { configureHeight(table, list: list) }
            // AppKit caches measured heights by index. Uniform lists can skip
            // comparing the entire data set whenever the live metrics change.
            let resetHeights = list.automatic && !previous.elementsEqual(list.rows, by: { $0.id == $1.id })
            if sizingChanged || sectionsChanged || resetHeights {
                table.reloadData()
            } else {
                if previous.count != list.rows.count { table.noteNumberOfRowsChanged() }
                // A poll can update every value and action without changing IDs.
                // Keep the existing views, including their focus and menus.
                table.enumerateAvailableRowViews { row, index in
                    guard let view = row.view(atColumn: 0) as? Host,
                          let root = self.cell(at: index) else { return }
                    view.rootView = root
                }
            }

            if let anchor, saved != nil || !list.rows.indices.contains(top) || list.rows[top].id != anchor {
                let index = list.rows.firstIndex { $0.id == anchor }
                let y = index.map { table.rect(ofRow: $0).minY + offset } ?? 0
                table.scroll(NSPoint(x: 0, y: y))
            }
        }

        private func configureHeight(_ table: NSTableView, list: RecordTable) {
            table.usesAutomaticRowHeights = list.automatic
            switch list.rowStyle {
            case .singleLine: table.rowHeight = LayoutMetrics.rowHeight
            case .detail: table.rowHeight = LayoutMetrics.detailRowHeight
            case .multiline, nil:
                // AppKit estimates the offset of unvisited rows from rowHeight.
                // Measure one record and reuse that same view in the table.
                guard let first = cell(at: 0) else { return }
                let view = makeHost(first, automatic: true)
                firstView = view
                let headerHeight = first.heading == nil ? 0 : LayoutMetrics.tableHeaderHeight
                table.rowHeight = max(LayoutMetrics.rowHeight, view.fittingSize.height - headerHeight)
            }
        }

        private func cell(at index: Int) -> RecordCell<Row, Content>? {
            guard let list, list.rows.indices.contains(index) else { return nil }
            let row = list.rows[index]
            return RecordCell(row: row, selected: row.id == list.selected, heading: list.headings[index],
                              groupStart: list.groupStarts?.contains(index), first: index == 0,
                              last: index + 1 == list.rows.count || list.groupStarts?.contains(index + 1) == true,
                              environment: environment, rowStyle: list.rowStyle, content: list.content)
        }

        private func makeHost(_ root: RecordCell<Row, Content>, automatic: Bool) -> Host {
            let view = Host(rootView: root)
            view.sizingOptions = automatic ? [.intrinsicContentSize] : []
            view.identifier = Self.cellID
            return view
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            if row == 0, let firstView {
                self.firstView = nil
                return firstView
            }
            guard let root = cell(at: row) else { return nil }
            if let view = tableView.makeView(withIdentifier: Self.cellID, owner: nil) as? Host {
                view.sizingOptions = tableView.usesAutomaticRowHeights ? [.intrinsicContentSize] : []
                view.rootView = root
                return view
            }
            return makeHost(root, automatic: tableView.usesAutomaticRowHeights)
        }
    }
}

/// A view can expand independently of the table's data, for example when
/// revealing the members of a PCI group. AppKit caches automatic row heights.
private final class RecordHost<Root: View>: NSHostingView<Root> {
    private var pendingResize = false

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        guard !pendingResize, let table = enclosingScrollView?.documentView as? RecordTableView,
              table.usesAutomaticRowHeights else { return }
        pendingResize = true
        Task { @MainActor [weak self, weak table] in
            guard let self else { return }
            pendingResize = false
            guard let table, abs(fittingSize.height - frame.height) >= 1 else { return }
            let index = table.row(for: self)
            guard index >= 0 else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                table.noteHeightOfRows(withIndexesChanged: IndexSet(integer: index))
            }
        }
    }
}

private struct RecordCell<Row: Identifiable, Content: View>: View {
    let row: Row
    let selected: Bool
    let heading: String?
    let groupStart: Bool?
    let first: Bool
    let last: Bool
    let environment: EnvironmentValues
    let rowStyle: RecordRowStyle?
    let content: (Row) -> Content

    var body: some View {
        surface
            .fixedSize(horizontal: false, vertical: true)
            // Uniform grids reuse their controls. Isolate local state (such as
            // disclosure and measurement tasks) in custom rows by record ID.
            .id(rowStyle == nil || rowStyle == .multiline ? row.id : nil)
            .environment(\.self, environment)
    }

    @ViewBuilder private var surface: some View {
        if let groupStart {
            let top = groupStart ? LayoutMetrics.panelRadius : 0
            let bottom = last ? LayoutMetrics.panelRadius : 0
            let shape = UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom,
                                               bottomTrailingRadius: bottom, topTrailingRadius: top)
            record.background(Palette.panel)
                .overlay {
                    if environment.colorSchemeContrast == .increased {
                        shape.strokeBorder(Palette.muted, lineWidth: 1)
                            .padding(.top, groupStart ? 0 : -1)
                            .padding(.bottom, last ? 0 : -1)
                            .allowsHitTesting(false)
                    }
                }
                .clipShape(shape)
                .padding(.top, groupStart && !first ? Spacing.row : 0)
        } else {
            record
        }
    }

    private var record: some View {
        VStack(spacing: 0) {
            if let heading {
                Text(heading).lineLimit(1).help(heading).recordListHeading()
            }
            Group {
                if let rowStyle { content(row).recordInsets(rowStyle) }
                else { content(row) }
            }
            .font(.panelText)
            .frame(maxWidth: .infinity, minHeight: LayoutMetrics.rowHeight, alignment: .leading)
            .recordSurface(selected: selected, last: last)
        }
    }
}
