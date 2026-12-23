import SwiftUI

struct AppearanceSettings: View {
    @AppStorage("appearance") private var theme: Appearance = .system
    @AppStorage(Preferences.glassKey) private var glass = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        SettingsGroup(title: tr("Theme")) {
            HStack(spacing: Spacing.control) {
                ForEach(Appearance.allCases) { mode in
                    Button { theme = mode } label: {
                        VStack(spacing: Spacing.compact) {
                            ZStack {
                                ThemeSample(dark: mode == .dark)
                                if mode == .system {
                                    ThemeSample(dark: true).mask(HStack(spacing: 0) { Color.clear; Color.black })
                                }
                            }.frame(height: 64).clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(mode == theme ? Palette.accent : Palette.border, lineWidth: mode == theme ? 2 : 1))
                            Label(mode.title, systemImage: mode.icon).font(.controlLabel)
                                .foregroundStyle(mode == theme ? Palette.accent : Palette.text)
                        }
                    }.buttonStyle(.plain).accessibilityAddTraits(mode == theme ? .isSelected : [])
                        .help(tr("Choose the look of VaultMonitor or follow your Mac’s appearance."))
                }
            }.padding(.vertical, Spacing.row)
            let info = tr("In the toolbar and search fields")
            let note = glass && reduceTransparency ? "\n" + tr("Reduce Transparency is on in macOS.") : ""
            SettingsToggle(title: "Liquid Glass", detail: info + note, isOn: $glass)
        }
    }
}
