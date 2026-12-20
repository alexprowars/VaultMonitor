import SwiftUI

extension View {
    func panel(_ color: Color? = nil, radius: CGFloat = LayoutMetrics.panelRadius) -> some View {
        modifier(PanelSurface(color: color, radius: radius))
    }

    func formField() -> some View {
        textFieldStyle(.plain).padding(.horizontal, Spacing.row).frame(height: LayoutMetrics.fieldHeight)
            .panel(Palette.field, radius: LayoutMetrics.fieldRadius)
    }

    func sheetBody(width: CGFloat = 480) -> some View {
        font(.panelText).padding(Spacing.sheet).frame(width: width).background(Palette.canvas)
            .foregroundStyle(Palette.text).modifier(AppTheme())
    }
}

private struct PanelSurface: ViewModifier {
    let color: Color?
    let radius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.pixelLength) private var pixel

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.background(color ?? Palette.panel, in: shape)
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(Palette.muted, lineWidth: 1)
                } else if color != nil {
                    shape.strokeBorder(Palette.border, lineWidth: pixel)
                }
            }
    }
}
