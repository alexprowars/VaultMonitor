import SwiftUI

struct StateLabel: View {
    let text: String
    let color: Color
    var body: some View {
        HStack(spacing: 5) { StatusDot(color: color); Text(text) }
    }
}

struct PanelHeading: View {
    let title: String
    var symbol = "chevron.right"
    let action: () -> Void

    var body: some View {
        HStack {
            Button(title, action: action).font(.dialogTitle).buttonStyle(.plain)
            Spacer()
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.symbol)
                    .frame(width: 30, height: 22).panel(Palette.chrome, radius: 6)
            }.buttonStyle(.plain).help(tr("Open \(title)")).accessibilityLabel(tr("Open \(title)"))
        }
        .padding(.horizontal, Spacing.small).padding(.bottom, Spacing.compact).frame(height: 34)
    }
}

struct PanelMessage: View {
    let message: String
    var failed = false
    var body: some View {
        Text(message).font(.callout).foregroundStyle(failed ? Palette.amber : Palette.muted)
            .lineLimit(4).textSelection(.enabled).multilineTextAlignment(.center).help(message)
            .padding(Spacing.row).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension EnvironmentValues {
    @Entry var summaryRowHeight: CGFloat = 35
}

extension View {
    func listRowSurface(header: Bool, height: CGFloat) -> some View {
        frame(height: header ? 26 : height)
            .background(header ? Palette.field : .clear, in: RoundedRectangle(cornerRadius: 4))
            .overlay(alignment: .bottom) {
                if !header { Palette.grid.frame(height: 0.7) }
            }
    }
}
