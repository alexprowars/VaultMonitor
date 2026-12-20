import SwiftUI

extension View {
    func toolbarSurface(interactive: Bool = false) -> some View {
        modifier(ToolbarSurface(interactive: interactive))
    }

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

private struct ToolbarSurface: ViewModifier {
    let interactive: Bool
    @Environment(\.useLiquidGlass) private var glass
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        // SwiftUI adjusts the native material for the Mac's Reduce Transparency setting.
        content
            .contentShape(Capsule())
            .background(glass ? Color.clear : Palette.chrome, in: Capsule())
            .glassEffect(glass ? .regular.interactive(interactive) : .identity, in: .capsule)
            .overlay {
                if contrast == .increased { Capsule().strokeBorder(Palette.muted) }
            }
    }
}
