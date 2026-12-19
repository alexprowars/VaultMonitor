import SwiftUI

struct ActionStyle: ButtonStyle {
    var primary = false
    var destructive = false
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.controlLabel).lineLimit(1)
            .padding(.horizontal, 13).frame(height: LayoutMetrics.buttonHeight)
            .foregroundStyle(primary ? Color.white : destructive ? Palette.red : Palette.text)
            .background(primary ? Palette.primaryButton : hovered ? Palette.track : Palette.chrome,
                        in: RoundedRectangle(cornerRadius: LayoutMetrics.buttonRadius))
            .overlay(RoundedRectangle(cornerRadius: LayoutMetrics.buttonRadius).strokeBorder(primary ? .clear : Palette.border))
            .brightness(primary && hovered ? 0.06 : 0)
            .opacity(enabled ? configuration.isPressed ? 0.6 : 1 : 0.4)
            .onHover { hovered = $0 }
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    init(_ symbol: String, _ label: String, action: @escaping () -> Void) {
        self.symbol = symbol; self.label = label; self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.itemLabel)
                .frame(width: LayoutMetrics.iconButtonSize, height: LayoutMetrics.iconButtonSize).contentShape(Rectangle())
                .background(Palette.text.opacity(hovered ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain).foregroundStyle(hovered ? Palette.text : Palette.muted)
        .onHover { hovered = $0 }.help(label).accessibilityLabel(label).opacity(enabled ? 1 : 0.35)
    }
}
