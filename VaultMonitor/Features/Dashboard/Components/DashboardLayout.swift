import SwiftUI

/// The order is independent of the window width. Keep one ForEach across breakpoints
/// so moving the inspector or terminal doesn't recreate a widget's controls.
struct DashboardLayout: Layout {
    let widgets: [DashboardWidget]
    let viewport: CGFloat
    let gap: CGFloat
    var latest: Reading?
    var editing = false

    static let editorHeight: CGFloat = 34
    static let minimumTable = LayoutMetrics.summaryHeadingHeight + LayoutMetrics.tableHeaderHeight
        + 2 * Spacing.compact + 4 * LayoutMetrics.rowHeight

    private struct Row {
        var columns = 0
        var count = 0
        var height: CGFloat = 0
        var chart = false
        var table = false
    }

    private func height(_ widget: DashboardWidget) -> CGFloat {
        switch widget.kind {
        case .processor: return 56
        case .gpu:
            let count = max(1, widget.graphics(in: latest).count)
            return CGFloat(count) * GPUCard.height + CGFloat(count - 1) * Spacing.compact
        case .services, .docker, .machines, .diskActivity:
            return Self.minimumTable + (widget.size == .extraLarge ? 4 * LayoutMetrics.rowHeight : 0)
        case .cores, .cpuHeatmap:
            return widget.size == .extraLarge ? 320 : 190
        case .serverInfo, .traffic, .summary: return 182
        case .power: return widget.size == .extraLarge ? 310 : 198
        case .cpuChart, .networkChart, .memoryChart, .diskChart, .iops:
            return widget.size == .extraLarge ? 310 : 182
        default:
            return min(146, max(116, viewport * 0.21))
        }
    }

    func frames(width: CGFloat) -> [CGRect] {
        let columns = width < 715 ? 2 : 4
        let step = (width + gap) / CGFloat(columns)
        var rows: [Row] = []
        var row = Row()
        for widget in widgets {
            let span = min(columns, widget.size.columns)
            if row.columns + span > columns {
                rows.append(row)
                row = Row()
            }
            row.columns += span
            row.count += 1
            row.height = max(row.height, height(widget) + (editing ? Self.editorHeight : 0))
            row.chart = row.chart || widget.kind.chart != nil || widget.kind == .power
            row.table = row.table || widget.kind.isTable || widget.kind == .diskActivity
        }
        if row.count > 0 { rows.append(row) }
        let remaining = max(0, viewport - rows.reduce(0) { $0 + $1.height } - CGFloat(max(0, rows.count - 1)) * gap)
        let flexible = rows.filter { $0.chart || $0.table }.count
        let extra = remaining / CGFloat(max(1, flexible))
        var result: [CGRect] = []
        var y: CGFloat = 0
        for row in rows {
            let h = row.height + (row.table ? extra : row.chart ? min(extra, 210) : 0)
            var x = 0
            for _ in 0..<row.count {
                let span = min(columns, widgets[result.count].size.columns)
                result.append(CGRect(x: CGFloat(x) * step, y: y, width: max(0, CGFloat(span) * step - gap), height: h))
                x += span
            }
            y += h + gap
        }
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        return CGSize(width: width, height: frames(width: width).last?.maxY ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, rect) in zip(subviews, frames(width: bounds.width)) {
            view.place(at: .init(x: bounds.minX + rect.minX, y: bounds.minY + rect.minY),
                       anchor: .topLeading, proposal: .init(rect.size))
        }
    }
}
