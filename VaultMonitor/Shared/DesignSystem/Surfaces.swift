import SwiftUI

extension View {
    func panel(_ color: Color? = nil, radius: CGFloat = LayoutMetrics.panelRadius) -> some View {
        modifier(PanelSurface(color: color, radius: radius))
    }

    func formField() -> some View {
        textFieldStyle(.plain).font(.fieldText).padding(.horizontal, Spacing.row).frame(height: LayoutMetrics.fieldHeight)
            .panel(Palette.field, radius: LayoutMetrics.fieldRadius)
    }

    func sheetBody(width: CGFloat = LayoutMetrics.promptWidth) -> some View {
        font(.panelText).padding(Spacing.sheet).frame(width: width).background(Palette.canvas)
            .foregroundStyle(Palette.text).modifier(AppTheme())
    }

    func fieldControl() -> some View {
        environment(\.commandPlacement, .field)
            .controlSize(.large).font(.fieldText)
            .frame(height: LayoutMetrics.fieldHeight)
    }

    func formPicker() -> some View {
        labelsHidden().lineLimit(1).fieldControl()
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Cap long menus without reserving the unused width on either side of a short one.
    func fittedPicker(maxWidth: CGFloat, minHeight: CGFloat? = nil) -> some View {
        frame(maxWidth: maxWidth, minHeight: minHeight, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
    }
}

struct Hairline: View {
    @Environment(\.pixelLength) private var pixel

    var body: some View {
        Palette.grid.frame(height: pixel).allowsHitTesting(false).accessibilityHidden(true)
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
