import SwiftUI

struct TerminalSettings: View {
    @AppStorage(Preferences.fontKey) private var size = Preferences.defaultSize

    var body: some View {
        let points = Preferences.fontSize(size)
        let value = tr("\(String(points)) pt")
        SettingsGroup(title: tr("Font"),
                      detail: tr("Applies to new SSH and container tabs. Use the font controls in an open tab to change it separately.")) {
            SettingsRow {
                Text(tr("Default font size"))
            } control: {
                IconButton("minus", tr("Decrease font size")) { size = points - 1 }
                    .barControl().disabled(points == Preferences.sizes.lowerBound)
                Text(value).monospacedDigit().frame(minWidth: 42)
                    .accessibilityLabel(tr("Default font size")).accessibilityValue(value)
                IconButton("plus", tr("Increase font size")) { size = points + 1 }
                    .barControl().disabled(points == Preferences.sizes.upperBound)
                Button(tr("Default")) { size = Preferences.defaultSize }.buttonStyle(ActionStyle())
                    .disabled(points == Preferences.defaultSize)
            }
            HStack(spacing: 0) {
                Text("$ ").foregroundStyle(Palette.green)
                Text("uname -a")
            }.font(.system(size: CGFloat(points), design: .monospaced))
                .frame(maxWidth: .infinity, minHeight: 65, alignment: .leading).padding(.horizontal, Spacing.panel)
                .panel(Palette.field, radius: LayoutMetrics.fieldRadius).padding(.vertical, Spacing.row)
                .accessibilityElement(children: .combine)
        }
    }
}
