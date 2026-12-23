import SwiftUI

struct StateLabel: View {
    private let text: String
    private let color: Color
    private let kind: StatusPresentation.Kind

    init(_ status: StatusPresentation) {
        text = status.text
        color = status.kind.color
        kind = status.kind
    }

    var body: some View {
        HStack(spacing: Spacing.small) {
            if kind != .active && kind != .neutral {
                Image(systemName: kind.symbol)
                    .font(.detailLabel)
                    .foregroundStyle(color).accessibilityHidden(true)
            } else {
                StatusDot(color: color).accessibilityHidden(true)
            }
            if kind == .failure {
                Text(text).foregroundStyle(color)
            } else {
                Text(text)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct PanelHeading: View {
    let title: String
    let action: () -> Void

    var body: some View {
        HStack {
            Button(title, action: action).font(.groupHeading).buttonStyle(.plain)
            Spacer()
            Button(action: action) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.symbol)
                    .frame(width: 30, height: 22).panel(Palette.chrome, radius: 6)
            }.buttonStyle(.plain).help(tr("Open \(title)")).accessibilityLabel(tr("Open \(title)"))
        }
        .padding(.horizontal, Spacing.small).padding(.bottom, Spacing.compact).frame(height: LayoutMetrics.summaryHeadingHeight)
    }
}

struct PanelMessage: View {
    let message: String
    var failed = false
    var body: some View {
        Text(message).font(.panelText).foregroundStyle(failed ? StatusPresentation.Kind.failure.color : Palette.muted)
            .lineLimit(4).textSelection(.enabled).multilineTextAlignment(.center).help(message)
            .padding(Spacing.row).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The panel heading, column header and padding are already outside the
/// measured area. A partial row must never expose a clipped command.
struct SummaryRows<Row: Identifiable, Content: View>: View {
    let rows: [Row]
    let selected: Row.ID?
    @ViewBuilder let content: (Row) -> Content
    var body: some View {
        GeometryReader { area in
            let height = area.size.height
            let count = height.isFinite && height > 0 ? Int(height / LayoutMetrics.rowHeight) : 0
            let visible = rows.prefix(count)
            VStack(spacing: 0) {
                ForEach(visible) { row in
                    content(row)
                        .padding(.horizontal, Spacing.compact)
                        .listRowSurface(header: false, height: LayoutMetrics.rowHeight,
                                        selected: row.id == selected, last: row.id == visible.last?.id)
                }
            }
        }
    }
}

enum RecordRowStyle {
    case singleLine
    case detail
    case multiline
}

/// Keep padding inside the label of a whole-row button, so its margins
/// participate in hit testing just like the cells in a multi-action row.
private struct RecordInsets: ViewModifier {
    let style: RecordRowStyle

    func body(content: Content) -> some View {
        content
            .frame(minHeight: style == .singleLine ? LayoutMetrics.rowActionSize : LayoutMetrics.detailRowHeight - 2 * Spacing.tight)
            .padding(.horizontal, Spacing.row)
            .padding(.vertical, style == .multiline ? Spacing.compact : Spacing.tight)
    }
}

/// A table owns its header and separators. Mouse and keyboard actions remain
/// on the individual cells so a row command cannot also select its neighbour.
private struct RecordSurface: ViewModifier {
    let header: Bool
    let selected: Bool
    let last: Bool
    @State private var hovered = false

    func body(content: Content) -> some View {
        content
            .environment(\.commandPlacement, .row)
            .background {
                if header {
                    Color(nsColor: .tertiarySystemFill)
                } else if selected {
                    Palette.accent.opacity(0.14)
                } else if hovered {
                    Color(nsColor: .tertiarySystemFill)
                }
            }
            .overlay(alignment: .leading) {
                if selected {
                    Capsule().fill(Palette.accent)
                        .frame(width: 3).padding(.leading, 2).padding(.vertical, Spacing.tight)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottom) {
                if !last { Hairline() }
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
            .onHover { hovered = !header && $0 }
    }
}

extension View {
    func recordInsets(_ style: RecordRowStyle = .singleLine) -> some View {
        modifier(RecordInsets(style: style))
    }

    func recordSurface(selected: Bool = false, last: Bool) -> some View {
        modifier(RecordSurface(header: false, selected: selected, last: last))
    }

    /// The fixed-height variant is for bounded summaries and headers.
    func listRowSurface(header: Bool, height: CGFloat, selected: Bool = false, last: Bool = false) -> some View {
        frame(height: header ? LayoutMetrics.tableHeaderHeight : height)
            .modifier(RecordSurface(header: header, selected: selected, last: last))
    }
}
