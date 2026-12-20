import SwiftUI

struct AppearanceSettings: View {
    @AppStorage("appearance") private var theme: Appearance = .system
    @AppStorage(Preferences.glassKey) private var glass = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        SettingsGroup(title: tr("Theme"), detail: tr("Choose the look of VaultMonitor or follow your Mac’s appearance.")) {
            HStack(spacing: 11) {
                ForEach(Appearance.allCases) { mode in
                    Button { theme = mode } label: {
                        VStack(spacing: Spacing.control) {
                            ZStack {
                                ThemeSample(dark: mode == .dark)
                                if mode == .system {
                                    ThemeSample(dark: true).mask(HStack(spacing: 0) { Color.clear; Color.black })
                                }
                            }.frame(height: 78).clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(mode == theme ? Palette.accent : Palette.border, lineWidth: mode == theme ? 2 : 1))
                            Label(mode.title, systemImage: mode.icon)
                                .foregroundStyle(mode == theme ? Palette.accent : Palette.text)
                        }
                    }.buttonStyle(.plain).accessibilityAddTraits(mode == theme ? .isSelected : [])
                }
            }
            Divider()
            Toggle(tr("Use Liquid Glass in the toolbar and search fields"), isOn: $glass)
                .toggleStyle(.switch).controlSize(.small)
            if glass && reduceTransparency {
                Text(tr("Reduce Transparency is on in macOS."))
                    .font(.detailText).foregroundStyle(Palette.muted)
            }
        }
    }
}
