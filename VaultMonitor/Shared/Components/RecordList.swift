import SwiftUI

enum RecordListState: Equatable {
    case loading, failure(String), empty, noMatches, rows

    init(hasRows: Bool, error: String?, loading: Bool, filtered: Bool) {
        if let error { self = .failure(error) }
        else if hasRows { self = .rows }
        else if loading { self = .loading }
        else { self = filtered ? .noMatches : .empty }
    }
}

struct RecordGroup<Row: Identifiable>: Identifiable {
    let id: Row.ID
    var title: String?
    var rows: [Row] = []
}

struct RecordList<Row: Identifiable, Header: View, Content: View>: View {
    private let state: RecordListState
    private let emptyMessage: String?
    private let header: Header
    private let table: RecordTable<Row, Content>

    /// For uniform grids, supply the style here and let the table apply the
    /// insets. Custom or expandable rows keep their own insets and identity.
    init(rows: [Row], error: String?, loading: Bool, filtered: Bool = false,
         emptyMessage: String? = nil, selected: Row.ID? = nil,
         rowStyle: RecordRowStyle? = nil, position: RecordListPosition<Row.ID>? = nil,
         sectionTitle: ((Row) -> String?)? = nil,
         @ViewBuilder header: () -> Header = { EmptyView() },
         @ViewBuilder content: @escaping (Row) -> Content) {
        state = RecordListState(hasRows: !rows.isEmpty, error: error, loading: loading, filtered: filtered)
        self.emptyMessage = emptyMessage
        self.header = header()
        var headings: [Int: String] = [:]
        if let sectionTitle {
            for (index, row) in rows.enumerated() { headings[index] = sectionTitle(row) }
        }
        table = RecordTable(rows: rows, selected: selected, rowStyle: rowStyle,
                            headings: headings, groupStarts: nil, position: position, content: content)
    }

    init(groups: [RecordGroup<Row>], error: String?, loading: Bool, filtered: Bool = false,
         selected: Row.ID? = nil, rowStyle: RecordRowStyle? = nil, @ViewBuilder header: () -> Header,
         @ViewBuilder content: @escaping (Row) -> Content) {
        // Give every partition a recyclable cell, even on disks with many partitions.
        var rows: [Row] = []
        var starts = IndexSet()
        var headings: [Int: String] = [:]
        for group in groups where !group.rows.isEmpty {
            starts.insert(rows.count)
            headings[rows.count] = group.title
            rows.append(contentsOf: group.rows)
        }
        state = RecordListState(hasRows: !rows.isEmpty, error: error, loading: loading, filtered: filtered)
        emptyMessage = nil
        self.header = header()
        table = RecordTable(rows: rows, selected: selected, rowStyle: rowStyle,
                            headings: headings, groupStarts: starts, content: content)
    }

    var body: some View {
        if table.groupStarts != nil && state == .rows {
            VStack(spacing: Spacing.compact) {
                header.recordListHeading(last: true).recordPanel()
                table
            }
        } else {
            VStack(spacing: 0) {
                if Header.self != EmptyView.self {
                    header.recordListHeading()
                }
                switch state {
                case .failure(let message): PanelMessage(message: message, failed: true)
                case .loading:
                    ProgressView(tr("Loading…")).controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .empty: PanelMessage(message: emptyMessage ?? tr("No entries"))
                case .noMatches: PanelMessage(message: tr("No matches"))
                case .rows: table
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .recordPanel()
        }
    }
}

extension View {
    fileprivate func recordPanel() -> some View {
        panel().clipShape(RoundedRectangle(cornerRadius: LayoutMetrics.panelRadius))
    }

    func recordListHeading(last: Bool = false) -> some View {
        font(.detailLabel).foregroundStyle(Palette.muted)
            .padding(.horizontal, Spacing.row)
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowSurface(header: true, height: LayoutMetrics.tableHeaderHeight, last: last)
            .accessibilityAddTraits(.isHeader)
    }
}
