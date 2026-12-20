import SwiftUI

struct MoreMenu<Content: View>: View {
    var subject: String? = nil
    var hint: String? = nil
    var toolbar = false
    @ViewBuilder let content: () -> Content
    @State private var hovered = false

    var body: some View {
        let title = subject.map { tr("Actions") + " · " + $0 } ?? tr("More")
        Menu(content: content) {
            let dots = Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .rotationEffect(.degrees(90))
                .fixedSize()
                .frame(width: toolbar ? LayoutMetrics.toolbarControlHeight : LayoutMetrics.iconButtonSize,
                       height: toolbar ? LayoutMetrics.toolbarItemHeight : LayoutMetrics.iconButtonSize)
                .contentShape(Rectangle())
            if toolbar {
                dots.background(hovered ? Palette.chrome : .clear, in: Capsule())
            } else {
                dots.barControl().overlay {
                    RoundedRectangle(cornerRadius: LayoutMetrics.fieldRadius)
                        .fill(Palette.text.opacity(hovered ? 0.05 : 0))
                }
            }
        }
        .barMenu().fixedSize()
        .onHover { hovered = $0 }
        .accessibilityLabel(title)
        .help(hint ?? title)
    }
}
