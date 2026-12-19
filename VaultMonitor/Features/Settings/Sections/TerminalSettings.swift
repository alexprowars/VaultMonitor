import SwiftUI

struct TerminalSettings: View {
    @AppStorage(Preferences.fontKey) private var size = Preferences.defaultSize
    var body: some View {
        let points = Preferences.fontSize(size)
        SettingsGroup(title: tr("Default font size"),
                      detail: tr("Applies to new SSH and container tabs. Use the font controls in an open tab to change it separately.")) {
            HStack(spacing: 9) {
                IconButton("minus", tr("Decrease font size")) { size = points - 1 }
                    .barControl().disabled(points == Preferences.sizes.lowerBound)
                Text(tr("\(String(points)) pt")).monospacedDigit().frame(minWidth: 42)
                IconButton("plus", tr("Increase font size")) { size = points + 1 }
                    .barControl().disabled(points == Preferences.sizes.upperBound)
                Spacer()
                Button(tr("Default")) { size = Preferences.defaultSize }.buttonStyle(ActionStyle())
                    .disabled(points == Preferences.defaultSize)
            }
            HStack(spacing: 0) {
                Text("$ ").foregroundStyle(Palette.green)
                Text("uname -a")
            }.font(.system(size: CGFloat(points), design: .monospaced))
                .frame(maxWidth: .infinity, minHeight: 65, alignment: .leading).padding(.horizontal, Spacing.panel)
                .panel(Palette.field, radius: 8)
        }
    }
}
