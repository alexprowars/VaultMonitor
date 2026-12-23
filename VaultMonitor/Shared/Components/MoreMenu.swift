import SwiftUI

struct MoreMenu<Content: View>: View {
    var subject: String? = nil
    var hint: String? = nil
    var toolbar = false
    @ViewBuilder let content: () -> Content
    @State private var hovered = false
    @Environment(\.commandPlacement) private var placement
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let title = subject.map { tr("Actions") + " · " + $0 } ?? tr("More")
        Menu(content: content) {
            let dots = Image(systemName: "ellipsis")
                .font(.smallSymbol.weight(.semibold))
                .rotationEffect(.degrees(90))
                .fixedSize()
            if toolbar {
                dots.frame(width: LayoutMetrics.toolbarControlHeight, height: LayoutMetrics.toolbarItemHeight)
                    .contentShape(Rectangle())
                    .background(hovered && enabled ? Palette.chrome : .clear, in: Capsule())
            } else if placement == .row {
                dots.commandIcon(size: placement.size, hovered: hovered && enabled)
            } else {
                dots.frame(width: placement.size, height: placement.size).barControl()
            }
        }
        .barMenu().fixedSize()
        .onHover { hovered = $0 }.opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(title)
        .help(hint.map { title + "\n" + $0 } ?? title)
    }
}
