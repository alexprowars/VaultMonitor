import SwiftUI

/// The text columns share the available width after reserving the command
/// column. Both the header and the row use exactly the same layout.
struct RecordGrid {
    struct Column {
        let title: String
        let weight: CGFloat
        let minimum: CGFloat
        let numeric: Bool

        init(_ title: String, weight: CGFloat, minimum: CGFloat = 0, numeric: Bool = false) {
            precondition(weight >= 0 && minimum >= 0 && weight + minimum > 0)
            self.title = title
            self.weight = weight
            self.minimum = minimum
            self.numeric = numeric
        }
    }

    let columns: [Column]
    var actionsWidth: CGFloat = 0
    var spacing = Spacing.compact

    static func nameAndStatus(_ name: String, actionsWidth: CGFloat) -> RecordGrid {
        RecordGrid(columns: [
            .init(name, weight: 72, minimum: 146),
            .init(tr("Status"), weight: 28, minimum: 116)
        ], actionsWidth: actionsWidth)
    }

    static func fileHistory(actionsWidth: CGFloat = 0) -> RecordGrid {
        RecordGrid(columns: [
            .init(tr("Name"), weight: 72, minimum: 128),
            .init(tr("Size"), weight: 12, minimum: 84, numeric: true),
            .init(tr("Modified"), weight: 16, minimum: 148, numeric: true)
        ], actionsWidth: actionsWidth)
    }

    var header: some View {
        header { _, column in Text(column.title) }
    }

    func header<Label: View>(@ViewBuilder label: @escaping (Int, Column) -> Label) -> some View {
        HStack(spacing: Spacing.row) {
            Fields(grid: self) {
                ForEach(columns.indices, id: \.self) { label($0, columns[$0]) }
            }
            if actionsWidth > 0 {
                if actionsWidth <= LayoutMetrics.rowActionSize {
                    Color.clear.frame(width: actionsWidth, height: 1)
                } else {
                    Text(tr("Actions")).frame(width: actionsWidth)
                }
            }
        }.lineLimit(1)
    }

    @MainActor
    func row<Cells: View, Commands: View>(open: (() -> Void)? = nil,
                                        @ViewBuilder cells: () -> Cells,
                                        @ViewBuilder commands: () -> Commands = { EmptyView() }) -> some View {
        let fields = Fields(grid: self) { cells() }
            .monospacedDigit().frame(minHeight: LayoutMetrics.rowActionSize)
        return HStack(spacing: Spacing.row) {
            if let open {
                Button(action: open) { fields.contentShape(Rectangle()) }.buttonStyle(.plain)
            } else {
                fields
            }
            if actionsWidth > 0 { commands().frame(width: actionsWidth) }
        }
        .lineLimit(1).font(.panelText)
    }

    // Reserve room for the longest values first. A zero weight keeps a
    // column fixed, while flexible columns share the remaining width.
    func widths(in width: CGFloat) -> [CGFloat] {
        let available = max(0, width - CGFloat(columns.count - 1) * spacing)
        let minimum = columns.reduce(CGFloat.zero) { $0 + $1.minimum }
        let weight = columns.reduce(CGFloat.zero) { $0 + $1.weight }
        if available < minimum { return columns.map { available * $0.minimum / minimum } }
        let extra = weight > 0 ? (available - minimum) / weight : 0
        return columns.map { $0.minimum + extra * $0.weight }
    }

    private struct Fields: Layout {
        let grid: RecordGrid

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let width: CGFloat
            if let offered = proposal.width, offered.isFinite {
                width = offered
            } else {
                width = subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width + grid.spacing }
            }
            let heights = zip(subviews, grid.widths(in: width)).map { cell, w in
                cell.sizeThatFits(.init(width: w, height: proposal.height)).height
            }
            return CGSize(width: width, height: heights.max() ?? 0)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            var x = bounds.minX
            for (index, width) in grid.widths(in: bounds.width).enumerated() where index < subviews.count {
                let trailing = grid.columns[index].numeric
                subviews[index].place(at: CGPoint(x: trailing ? x + width : x, y: bounds.midY),
                                      anchor: trailing ? .trailing : .leading,
                                      proposal: .init(width: width, height: bounds.height))
                x += width + grid.spacing
            }
        }
    }
}

extension View {
    /// A link fills its own cell. Adjacent checkboxes, disclosure buttons and
    /// update actions can then be activated without opening the inspector.
    func recordLink(_ alignment: Alignment = .leading, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            frame(maxWidth: .infinity, minHeight: LayoutMetrics.rowActionSize, alignment: alignment)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
