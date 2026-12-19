import SwiftUI

extension View {
    func panel(_ color: Color = Palette.panel, radius: CGFloat = LayoutMetrics.panelRadius) -> some View {
        background(color, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Palette.border, lineWidth: 1))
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
