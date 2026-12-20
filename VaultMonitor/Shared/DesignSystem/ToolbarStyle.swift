import SwiftUI

extension View {
    func barControl(selected: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: LayoutMetrics.fieldRadius)
        return background(Palette.chrome, in: shape)
            .overlay {
                if selected { shape.fill(Palette.accent.opacity(0.12)) }
                shape.strokeBorder(selected ? Palette.accent.opacity(0.42) : Palette.border)
            }
            .contentShape(shape)
    }

    func barMenu() -> some View {
        menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).foregroundStyle(Palette.text)
    }
}

struct BarButtonStyle: ButtonStyle {
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.controlLabel).lineLimit(1).fixedSize()
            .padding(.horizontal, 13).frame(minWidth: LayoutMetrics.toolbarButtonWidth, minHeight: LayoutMetrics.iconButtonSize).barControl()
            .overlay {
                RoundedRectangle(cornerRadius: LayoutMetrics.fieldRadius)
                    .fill(Palette.text.opacity(configuration.isPressed ? 0.12 : hovered ? 0.05 : 0))
            }
            .onHover { hovered = $0 }
    }
}
